// Writes what is said in a WAV file, with the speech recognition built into
// macOS 26 and later:
//
//   apple-speech speech.wav [name...]
//
// It hears the recording in each of the user's languages at once, and prints
// the words of the one it is surest of. The names are words likely to be said.
//
// build.sh builds it.
import AVFoundation
import Speech

struct Heard {
    var text = ""
    var sureness = 0.0

    private var weighed = 0

    mutating func add(_ words: AttributedString) {
        text += String(words.characters)
        for run in words.runs {
            guard let confidence = run.transcriptionConfidence else { continue }
            let length = words[run.range].characters.count
            sureness = (sureness * Double(weighed) + confidence * Double(length)) / Double(weighed + length)
            weighed += length
        }
    }
}

enum Failure: LocalizedError {
    case usage, noLanguage

    var errorDescription: String? {
        switch self {
        case .usage: "usage: apple-speech speech.wav [name...]"
        case .noLanguage: "macOS cannot transcribe any of the languages in System Settings > General > Language & Region"
        }
    }
}

/// What module hears in the recording, by reading its results.
func hear(
    _ url: URL, with module: any SpeechModule, names: [String],
    reading results: @escaping @Sendable () async throws -> Heard
) async throws -> Heard {
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
        try await request.downloadAndInstall()
    }
    let analyzer = SpeechAnalyzer(modules: [module])
    let context = AnalysisContext()
    context.contextualStrings[.general] = names
    try await analyzer.setContext(context)
    // A task of its own, not waited for when the analysis fails: the results
    // do not end then.
    let reader = Task(operation: results)
    guard let end = try await analyzer.analyzeSequence(from: AVAudioFile(forReading: url)) else { return Heard() }
    try await analyzer.finalizeAndFinish(through: end)
    return try await reader.value
}

/// nil when macOS does not know the language.
func hear(_ url: URL, in language: Locale, names: [String]) async throws -> Heard? {
    if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language) {
        let module = SpeechTranscriber(
            locale: locale, transcriptionOptions: [], reportingOptions: [],
            attributeOptions: [.transcriptionConfidence])
        return try await hear(url, with: module, names: names) {
            var heard = Heard()
            for try await result in module.results { heard.add(result.text) }
            return heard
        }
    }
    // The older recognizer knows languages the newer does not, Arabic among them.
    guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: language) else { return nil }
    let module = DictationTranscriber(
        locale: locale, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [],
        attributeOptions: [.transcriptionConfidence])
    return try await hear(url, with: module, names: names) {
        var heard = Heard()
        for try await result in module.results { heard.add(result.text) }
        return heard
    }
}

/// The user's languages, each once, the first few of them.
func languages() -> [Locale] {
    var seen = Set<String>()
    return Array(
        Locale.preferredLanguages.map(Locale.init(identifier:))
            .filter { seen.insert($0.language.languageCode?.identifier ?? $0.identifier).inserted }
            .prefix(3))
}

/// This sure of one language, the others are not waited for.
let sureEnough = 0.9

func transcribe(_ url: URL, names: [String]) async throws -> String {
    let languages = languages()
    let (results, found) = AsyncStream.makeStream(of: Result<Heard?, any Error>.self)
    for language in languages {
        Task {
            do { found.yield(.success(try await hear(url, in: language, names: names))) } catch { found.yield(.failure(error)) }
        }
    }
    var best: Heard?
    var failure: (any Error)?
    for await result in results.prefix(languages.count) {
        switch result {
        case .success(let heard?):
            if best == nil || heard.sureness > best!.sureness { best = heard }
        case .success(nil): break
        case .failure(let error): failure = error  // its model not downloaded yet, say, which leaves the others
        }
        if let best, best.sureness >= sureEnough { break }
    }
    guard let best else { throw failure ?? Failure.noLanguage }
    return best.text.filter { $0 != "\u{200F}" && $0 != "\u{200E}" }.trimmingCharacters(in: .whitespacesAndNewlines)
}

@main
struct AppleSpeech {
    static func main() async {
        do {
            guard CommandLine.arguments.count > 1 else { throw Failure.usage }
            print(try await transcribe(
                URL(filePath: CommandLine.arguments[1]), names: Array(CommandLine.arguments.dropFirst(2))))
            exit(0)
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }
}
