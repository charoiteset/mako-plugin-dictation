// Listens for a phrase of the user's, such as "hey mako", and then records
// what is said after it:
//
//   wake folder phrase [--plugged-in] [--file speech.wav [speed]]
//
// It keeps the last seconds of sound in memory only, and asks the speech
// recognition built into macOS 26 and later, on this Mac, while somebody
// speaks. Nothing is written before the phrase is heard.
//
// It prints a line for each thing that happens:
//
//   ready             it listens, or does again
//   resting           it does not, as the Mac runs on its battery
//   heard path        the phrase was said, and path is being recorded
//   level 0.4         how loud the recording is now, from 0 to 1
//   pause path        it is quiet, and path has what was said until now
//   more              it is not, so what the last path has is not all of it
//   quiet             it still is, long enough to be done but for a sentence
//                     that breaks off
//   end               the user has said no more, however it broke off
//   end unsure        it is over, but maybe not what they meant to say
//   saved             path is complete
//   error text        it cannot listen, and exits
//
// and reads: take (the recording is wanted, so sound a note), stop (complete
// it and listen again), pause and resume. It exits when its input ends.
//
// The app beside it starts it and answers it. make-app.sh builds it.
import AVFoundation
import CoreMedia
import IOKit.ps
import Speech

let rate = 16000

func say(_ line: String) { FileHandle.standardOutput.write(Data((line + "\n").utf8)) }

func fail(_ why: String) -> Never {
    say("error " + why.replacing("\n", with: " "))
    exit(1)
}

// MARK: The phrase

/// A phrase, compared by how it sounds: recognizers spell a name such as
/// Mako in many ways.
struct Phrase: Sendable {
    let text: String
    let sound: [Character]
    let words: Int

    /// How much of the phrase may sound different.
    static let tolerance = 0.15
    /// And how much when nothing else is said, as few say what is so near it
    /// to themselves, and voices differ.
    static let aloneTolerance = 0.25

    init(_ text: String) {
        self.text = text
        let parts = Phrase.parts(text)
        sound = parts.flatMap(Phrase.sound)
        words = parts.count
    }

    /// Shorter ones are in every other sentence.
    var isLongEnough: Bool { sound.count >= 4 }

    static func parts(_ s: String) -> [String] {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacing("'", with: "").replacing("\u{2019}", with: "")
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    static func sound(_ word: String) -> [Character] {
        var s = word
        for (from, to) in [("tch", "C"), ("ch", "k"), ("ck", "k"), ("ph", "f"), ("qu", "kw"), ("gh", "g"), ("wh", "w"), ("ce", "se"), ("ci", "si"), ("c", "k"), ("q", "k"), ("x", "ks"), ("z", "s")] {
            s = s.replacing(from, with: to)
        }
        var out: [Character] = []
        for c in s where out.last != c { out.append(c) }
        // Make ends in a k, and mako does not.
        if out.count > 3, out.last == "e", !vowels.contains(out[out.count - 2]) { out.removeLast() }
        return out
    }

    private static let vowels = Set("aeiouyاويىأإآ")
    private static let alike: [Set<Character>] = [["b", "p"], ["d", "t"], ["g", "k"], ["f", "v"], ["m", "n"], ["ه", "ة"], ["ت", "ط"], ["س", "ص"], ["ك", "ق"]]

    private static func change(_ a: Character, _ b: Character) -> Double {
        if a == b { return 0 }
        if vowels.contains(a), vowels.contains(b) { return 0.35 }
        return alike.contains { $0.contains(a) && $0.contains(b) } ? 0.6 : 1
    }

    private static func loss(_ c: Character) -> Double { vowels.contains(c) ? 0.4 : c == "h" ? 0.6 : 0.9 }

    /// How different heard sounds, 0 for the same.
    func difference(_ heard: [Character]) -> Double {
        var row = [0.0]
        for c in heard { row.append(row.last! + Phrase.loss(c)) }
        for (at, a) in sound.enumerated() {
            // Without its last sound it is another phrase: hey make, for hey mako.
            let lost = at == sound.count - 1 ? 0.27 * Double(sound.count) : Phrase.loss(a)
            var next = [row[0] + lost]
            for (i, b) in heard.enumerated() {
                next.append(min(row[i] + Phrase.change(a, b), row[i + 1] + lost, next[i] + Phrase.loss(b)))
            }
            row = next
        }
        return row.last! / Double(sound.count)
    }

    /// When the phrase ends in said, nil when it is not there.
    func end(in said: [Word], alone: Bool = false) -> Double? {
        let tolerance = alone && said.count == words ? Phrase.aloneTolerance : Phrase.tolerance
        var best: (off: Double, end: Double)?
        for from in said.indices {
            for count in max(1, words - 1)...(words + 1) where from + count <= said.count {
                let run = said[from..<(from + count)]
                // Words divided otherwise are mostly others: make a, for mako.
                let divided = count == words ? 0 : 0.8 / Double(sound.count)
                let off = difference(run.flatMap { Phrase.sound($0.text) }) + divided
                if off <= tolerance, best == nil || off < best!.off { best = (off, run.last!.end) }
            }
        }
        return best?.end
    }
}

/// A word, and when its sound ends, in seconds of what the recognizers got.
struct Word: Sendable {
    let text: String
    let end: Double
}

func words(_ text: AttributedString, until end: Double) -> [Word] {
    var out: [Word] = []
    for run in text.runs {
        let stop = run.audioTimeRange?.end.seconds ?? end
        for part in Phrase.parts(String(text[run.range].characters)) { out.append(Word(text: part, end: stop)) }
    }
    return out
}

// MARK: The recognizers

/// Whether the sound is all that was said, known only once it has begun.
final class Alone: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSo: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

/// Hears the phrase in the sound it is given, once.
final class Hearing: @unchecked Sendable {
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let alone = Alone()
    private let task: Task<Void, Never>

    /// found gets the time the phrase ended, on any thread.
    init(_ phrase: Phrase, _ language: Locale, found: @escaping @Sendable (Double) -> Void) {
        let (sound, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
        self.input = input
        task = Task { [alone] in
            do { try await Hearing.hear(phrase, language, sound, alone, found) } catch {
                if !Task.isCancelled { fail(error.localizedDescription) }
            }
        }
    }

    func add(_ samples: [Int16]) {
        if let sound = Hearing.input(samples) { input.yield(sound) }
    }

    static func input(_ samples: [Int16]) -> AnalyzerInput? {
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(rate), channels: 1, interleaved: true)!
        guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return nil }
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBufferPointer { buffer.int16ChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        return AnalyzerInput(buffer: buffer)
    }

    /// When the phrase ends in samples, in seconds. Words have times of their
    /// own only once they are settled, so this takes the whole of it.
    static func end(of phrase: Phrase, in samples: [Int16], _ language: Locale) async -> Double? {
        func settled(_ module: any SpeechModule, _ read: @escaping @Sendable () async throws -> [Word]) async -> Double? {
            guard let sound = input(samples) else { return nil }
            let analyzer = SpeechAnalyzer(modules: [module])
            let context = AnalysisContext()
            context.contextualStrings[.general] = [phrase.text]
            let reader = Task(operation: read)
            do {
                try await analyzer.setContext(context)
                let all = AsyncStream { $0.yield(sound); $0.finish() }
                guard let end = try await analyzer.analyzeSequence(all) else { return nil }
                try await analyzer.finalizeAndFinish(through: end)
                return phrase.end(in: try await reader.value)
            } catch { return nil }
        }
        if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language) {
            let module = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
            let end = await settled(module) {
                var out: [Word] = []
                for try await r in module.results { out += words(r.text, until: r.range.end.seconds) }
                return out
            }
            if let end { return end }
        }
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: language) else { return nil }
        let module = DictationTranscriber(
            locale: locale, contentHints: [.shortForm], transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
        return await settled(module) {
            var out: [Word] = []
            for try await r in module.results { out += words(r.text, until: r.range.end.seconds) }
            return out
        }
    }

    /// The sound to come is all that was said.
    func expectAlone() { alone.isSo = true }

    /// The sound is over: what it has of it is still heard to the end.
    func finish() { input.finish() }

    func stop() {
        input.finish()
        task.cancel()
    }

    private static func hear(
        _ phrase: Phrase, _ language: Locale, _ sound: AsyncStream<AnalyzerInput>, _ alone: Alone,
        _ found: @escaping @Sendable (Double) -> Void
    ) async throws {
        var modules: [any SpeechModule] = []
        // Two of them, as each knows words that the other does not.
        var newer: SpeechTranscriber?, older: DictationTranscriber?
        if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language) {
            newer = SpeechTranscriber(
                locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults],
                attributeOptions: [.audioTimeRange])
            modules.append(newer!)
        }
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: language) {
            older = DictationTranscriber(
                locale: locale, contentHints: [.shortForm], transcriptionOptions: [],
                reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: [.audioTimeRange])
            modules.append(older!)
        }
        if modules.isEmpty { fail("macOS cannot hear \(language.identifier)") }
        if let request = try await AssetInventory.assetInstallationRequest(supporting: modules) {
            try await request.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: modules)
        let context = AnalysisContext() // the older one listens for these
        context.contextualStrings[.general] = [phrase.text]
        try await analyzer.setContext(context)
        try await withThrowingTaskGroup(of: Void.self) { group in
            if let newer {
                group.addTask {
                    var ear = Ear(phrase: phrase, alone: alone)
                    for try await r in newer.results { if let end = ear.hear(r.text, r.range, r.isFinal) { found(end) } }
                }
            }
            if let older {
                group.addTask {
                    var ear = Ear(phrase: phrase, alone: alone)
                    for try await r in older.results { if let end = ear.hear(r.text, r.range, r.isFinal) { found(end) } }
                }
            }
            group.addTask {
                if let end = try await analyzer.analyzeSequence(sound) {
                    try await analyzer.finalizeAndFinish(through: end)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
            }
            try await group.waitForAll()
        }
    }

    /// Follows one recognizer's words, the last of which still change.
    private struct Ear {
        let phrase: Phrase
        let alone: Alone
        var settled: [Word] = []

        mutating func hear(_ text: AttributedString, _ range: CMTimeRange, _ final: Bool) -> Double? {
            let new = words(text, until: range.end.seconds)
            let near = settled.filter { $0.end > range.start.seconds - 1.5 }
            if final { settled = near + new }
            return phrase.end(in: near + new, alone: alone.isSo)
        }
    }
}

/// Follows whether words are still said, in any of the user's languages.
final class Talk: @unchecked Sendable {
    private var inputs: [AsyncStream<AnalyzerInput>.Continuation] = []
    private var tasks: [Task<Void, Never>] = []

    /// said gets when the last of the words ended, as there are new ones, and
    /// read how far the recognizer of a language has got, both in seconds.
    init(_ languages: [Locale], said: @escaping @Sendable (Double) -> Void, read: @escaping @Sendable (Int, Double) -> Void) {
        for (n, language) in languages.enumerated() {
            let (sound, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
            inputs.append(input)
            // One that fails is as one that has got nowhere.
            tasks.append(Task { try? await Talk.follow(language, sound, said) { read(n, $0) } })
        }
    }

    func add(_ samples: [Int16]) {
        for input in inputs { if let sound = Hearing.input(samples) { input.yield(sound) } }
    }

    func stop() {
        for input in inputs { input.finish() }
        for task in tasks { task.cancel() }
    }

    private static func follow(
        _ language: Locale, _ sound: AsyncStream<AnalyzerInput>, _ said: @escaping @Sendable (Double) -> Void,
        _ read: @escaping @Sendable (Double) -> Void
    ) async throws {
        if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language) {
            let module = SpeechTranscriber(
                locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults],
                attributeOptions: [.audioTimeRange])
            try await follow(module, sound, read) {
                var last = Last()
                for try await r in module.results { if let end = last.hear(r.text, r.range, r.isFinal) { said(end) } }
            }
        } else if let locale = await DictationTranscriber.supportedLocale(equivalentTo: language) {
            let module = DictationTranscriber(
                locale: locale, contentHints: [], transcriptionOptions: [],
                reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: [.audioTimeRange])
            try await follow(module, sound, read) {
                var last = Last()
                for try await r in module.results { if let end = last.hear(r.text, r.range, r.isFinal) { said(end) } }
            }
        }
    }

    private static func follow(
        _ module: any SpeechModule, _ sound: AsyncStream<AnalyzerInput>, _ read: @escaping @Sendable (Double) -> Void,
        _ results: @escaping @Sendable () async throws -> Void
    ) async throws {
        let analyzer = SpeechAnalyzer(modules: [module])
        await analyzer.setVolatileRangeChangedHandler { range, _, _ in
            if range.end.isNumeric { read(range.end.seconds) }
        }
        let reader = Task(operation: results)
        defer { reader.cancel() }
        _ = try await analyzer.analyzeSequence(sound)
        await analyzer.cancelAndFinishNow()
    }

    /// Tells new words from the same ones heard again.
    private struct Last {
        var settled: [String] = []
        var all: [String] = []

        mutating func hear(_ text: AttributedString, _ range: CMTimeRange, _ final: Bool) -> Double? {
            let new = words(text, until: range.end.seconds)
            let now = settled + new.map(\.text)
            if final { settled = now }
            defer { all = now }
            guard let end = new.last?.end, now.count > all.count || now.last != all.last else { return nil }
            return end
        }
    }
}

// MARK: Speech or not

/// Tells speech from the room's own noise by how loud it is.
struct Loudness {
    static let frame = rate / 50
    private var floors = [Double](repeating: 0.001, count: 1)
    private var lowest = 1.0
    private var frames = 0

    static func of(_ samples: ArraySlice<Int16>) -> Double {
        var sum = 0.0
        for s in samples { let v = Double(s) / 32768; sum += v * v }
        return (sum / Double(max(samples.count, 1))).squareRoot()
    }

    mutating func isSpeech(_ loud: Double) -> Bool {
        lowest = min(lowest, loud)
        frames += 1
        if frames == 100 { // two seconds, of which speech always has a gap in some
            floors.append(lowest)
            if floors.count > 5 { floors.removeFirst() }
            (lowest, frames) = (1, 0)
        }
        return loud > max(0.0025, min(floors.min()! * 3, 0.03))
    }
}

// MARK: The listener

/// One stretch of speech, from sample at on. Each has recognizers of its own:
/// those that heard other talk just before take the phrase for more of it.
final class Stretch {
    let hearing: Hearing
    let number: Int
    var at = 0
    var given = 0

    init(_ hearing: Hearing, _ number: Int) { (self.hearing, self.number) = (hearing, number) }

    func give(_ f: [Int16]) {
        hearing.add(f)
        given += f.count
    }
}

final class Listener: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private static let kept = rate * 12
    /// This long after the last sound of the user's, it may be over: what
    /// they said is written down by then, if all of it is there.
    private static let hush = 0.25
    /// This long, and it is, if they said a whole sentence. A breath is shorter.
    private static let rest = 0.8
    /// And this long, whatever they said.
    private static let pause = 1.5
    /// And this long after the last word, where it is never quiet: words are
    /// told up to a second late.
    private static let unquiet = 2.2
    /// And this long when how much was said is not known.
    private static let lost = 15.0
    /// With a song or a game playing before the phrase, words are the user's
    /// when they are louder than it was, or as loud as this much of the phrase.
    private static let clear = 0.5
    private static let patience = 6.0 // for the first word
    private static let longest = 600.0
    private static let chime = 0.9

    /// The sound that says it listens, in the app's resources. Tests, which play it a file, make none.
    private let note = CommandLine.arguments.contains("--file") ? nil : Bundle.main.executableURL
        .flatMap { try? AVAudioPlayer(contentsOf: $0.deletingLastPathComponent().appending(path: "../Resources/listening.m4a")) }

    let queue = DispatchQueue(label: "wake")
    private let phrase: Phrase
    private let folder: URL
    private let language: Locale
    private let pluggedIn: Bool

    // All of these are on queue.
    private var next: Stretch? // ready before it is needed, which takes a moment
    private var open: [Stretch] = [] // the last of them is of now, while somebody speaks
    private var over: [Stretch] = [] // their words are still coming
    private var made = 0
    private var resting = false
    private var pending: [Int16] = []
    private var recent: [Int16] = []
    private var now = 0 // samples heard
    private var loudness = Loudness()
    private var speechRun = 0
    private var lastSpeech = -rate * 10
    private var speaking = false
    private var checked = false // the short stretch of now, as it paused
    private var paused = false

    private var file: FileHandle?
    /// The recording's first seconds, the phrase in them, until it is known
    /// where that ends and what follows begins.
    private var opening: [Int16]?
    private var cut: Int?
    private var guess = 0
    private var stopping = false
    private var recorded = 0
    private var recordings = 0
    private var began = 0
    private var spoken = 0
    private var talk: Talk?
    private var talkFrom = 0 // the sample it begins at
    private var talkRead: [Int] = [] // the sample each language has got to
    private var lastWord: Int?
    private var least = 0.0 // how loud the user's words are at the least
    private var endedAt = 0
    private var deaf = 0 // until this sample the note is what is heard
    private var ended = false
    private var hushed = false // what was said until now is in a file of its own
    private var rested = false
    private var hushes = 0
    private var level = 0.0

    private var session: AVCaptureSession?
    private var watching: [any NSObjectProtocol] = []

    init(phrase: Phrase, folder: URL, language: Locale, pluggedIn: Bool) {
        (self.phrase, self.folder, self.language, self.pluggedIn) = (phrase, folder, language, pluggedIn)
        super.init()
        note?.prepareToPlay()
        renew()
    }

    // MARK: Sound in

    func take(_ samples: [Int16]) {
        if paused { return }
        pending += samples
        while pending.count >= Loudness.frame {
            frame(Array(pending.prefix(Loudness.frame)))
            pending.removeFirst(Loudness.frame)
        }
    }

    private func frame(_ f: [Int16]) {
        now += f.count
        recent += f
        if recent.count > Listener.kept + rate { recent.removeFirst(recent.count - Listener.kept) }
        let loud = Loudness.of(f[...])
        let speech = loudness.isSpeech(loud)
        speechRun = speech ? speechRun + 1 : 0
        if speechRun >= 3 { lastSpeech = now }
        if file == nil { listen(f) } else if !stopping { record(f, loud) }
    }

    /// Gives the recognizers what is said, with a little from before and after.
    private func listen(_ f: [Int16]) {
        for s in open { s.give(f) }
        let quiet = now - lastSpeech
        if quiet == 0 {
            checked = false
        } else if !checked, quiet > rate * 14 / 100, let s = open.last, s.given < rate * 5 / 2 {
            checked = true
            check(s)
        }
        let speech = quiet < rate * 35 / 100
        if speech, !speaking {
            start(before: rate * 4 / 10)
        } else if speech, let s = open.last, s.given > rate * 20 {
            start(before: rate * 2) // no pause in all that: the phrase may be under way
        }
        speaking = speech
        let current = speech ? open.last : nil
        open.removeAll { s in
            guard s !== current else { return false }
            guard now - max(lastSpeech, s.at) > rate * 13 / 10 || s.given > rate * 25 else { return false }
            s.hearing.finish()
            over.append(s)
            return true
        }
        if over.count > 6 { over.removeFirst(over.count - 6) }
    }

    private func start(before: Int) {
        let s = next ?? ready()
        next = ready()
        let sound = Array(recent.suffix(before))
        s.at = now - sound.count
        s.give(sound)
        open.append(s)
    }

    /// Asks for all there is of s at once. While sound still comes, the
    /// recognizers wait for more of it before they tell the last word.
    private func check(_ s: Stretch) {
        let whole = next ?? ready()
        next = ready()
        let sound = Array(recent.suffix(now - s.at))
        whole.at = now - sound.count
        whole.hearing.expectAlone()
        whole.give(sound)
        whole.hearing.add([Int16](repeating: 0, count: rate / 2))
        whole.hearing.finish()
        over.append(whole)
    }

    private func ready() -> Stretch {
        made += 1
        let mine = made
        return Stretch(Hearing(phrase, language) { [weak self] end in
            self?.queue.async { self?.found(mine, end) }
        }, mine)
    }

    /// Forgets all that was said.
    private func renew() {
        for s in open + over { s.hearing.stop() }
        (open, over, speaking) = ([], [], false)
        if next == nil { next = ready() }
    }

    private func found(_ number: Int, _ end: Double) {
        guard file == nil, !paused, let s = (open + over).first(where: { $0.number == number }) else { return }
        // end is no earlier than the phrase's, and up to a word later.
        let ended = min(s.at + Int(end * Double(rate)), now)
        let from = max(s.at, ended - rate * 4, now - recent.count)
        guard from < ended else { return } // told too late to have the sound
        begin(Array(recent.suffix(now - from)), guess: max(ended - from - rate * 3 / 10, 0))
    }

    // MARK: Recording

    private var path: URL { folder.appending(path: "\(recordings)/speech.wav") }

    private func begin(_ already: [Int16], guess: Int) {
        recordings += 1
        do {
            try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try header(0).write(to: path)
            file = try FileHandle(forWritingTo: path)
            try file!.seekToEnd()
        } catch { fail(error.localizedDescription) }
        (recorded, began, spoken, deaf, ended) = (0, now, 0, now, false)
        (lastWord, talkRead, hushed, rested, hushes) = (nil, [], false, false, 0)
        let phraseEnd = recent.count - already.count + guess, part = rate * 2
        // The phrase is said somewhere in the two seconds before.
        let before = recent[..<max(phraseEnd - rate * 5 / 2, 0)], word = rate / 2
        let voice = stride(from: phraseEnd - word, through: max(phraseEnd - rate * 2, 0), by: -word / 2)
            .map { Listener.loudest(recent[$0..<($0 + word)]) }.max() ?? 0
        let parts = stride(from: before.endIndex - part, through: before.startIndex, by: -part)
            .map { Listener.loudest(before[$0..<($0 + part)]) }
        // What plays on has no quiet seconds, as the user's own talk does.
        let playing = parts.max() ?? 0, playsOn = parts.count > 1 && parts.min()! > playing / 5
        (opening, cut, stopping, self.guess) = ([], nil, false, guess)
        least = playsOn ? min(playing * 1.3, voice * Listener.clear) : 0
        renew()
        save(already)
        say("heard " + path.path(percentEncoded: false))
    }

    private func save(_ samples: [Int16]) {
        samples.withUnsafeBytes { try? file?.write(contentsOf: $0) }
        recorded += samples.count
        opening? += samples
    }

    /// Finds where the phrase ends in the opening.
    private func seek() {
        guard let sound = opening else { return }
        opening = nil
        let mine = recordings
        Task { [phrase, language] in
            let end = await Hearing.end(of: phrase, in: sound, language)
            queue.async { [self] in
                guard mine == recordings, file != nil else { return }
                cut = min(end.map { Int($0 * Double(rate)) } ?? guess, recorded)
                if stopping { finish() } else { follow(from: cut!) }
            }
        }
    }

    /// Listens for the words that follow the phrase.
    private func follow(from cut: Int) {
        let sound = Array(recent.suffix(recorded - cut)), mine = recordings
        talkFrom = now - sound.count
        var seen = Set<String>()
        let languages = ([language] + Locale.preferredLanguages.map(Locale.init(identifier:)))
            .filter { seen.insert($0.language.languageCode?.identifier ?? $0.identifier).inserted }.prefix(3)
        talkRead = languages.map { _ in talkFrom }
        talk = Talk(
            Array(languages), said: { [weak self] in self?.at($0, mine) { $0.said($1) } },
            read: { [weak self] n, end in self?.at(end, mine) { $0.talkRead[n] = max($0.talkRead[n], $1) } })
        talk!.add(sound)
    }

    /// Does act with the sample that is end seconds into what talk hears, while
    /// recording mine lasts.
    private func at(_ end: Double, _ mine: Int, _ act: @escaping @Sendable (Listener, Int) -> Void) {
        queue.async { [self] in
            guard mine == recordings, talk != nil else { return }
            act(self, min(now, talkFrom + Int(end * Double(rate))))
        }
    }

    private func said(_ at: Int) {
        let from = max(lastWord ?? 0, at - rate)
        let back = min(now - from, recent.count), front = min(now - at, back)
        guard back > front, Listener.loudest(recent[(recent.count - back)..<(recent.count - front)]) > least else { return }
        lastWord = max(lastWord ?? 0, at)
    }

    /// How loud the loudest of it is, but for a click.
    private static func loudest(_ sound: ArraySlice<Int16>) -> Double {
        let all = stride(from: sound.startIndex, to: sound.endIndex, by: Loudness.frame)
            .map { Loudness.of(sound[$0..<min($0 + Loudness.frame, sound.endIndex)]) }.sorted()
        return all.isEmpty ? 0 : all[(all.count - 1) * 9 / 10]
    }

    /// Whether the user is done, nil while they may not be. It is not sure
    /// when no word of theirs was heard, or when macOS lags behind them.
    private var isOver: Bool? {
        func seconds(_ samples: Int) -> Double { Double(samples) / Double(rate) }
        if seconds(now - began) > Listener.longest { return false }
        let silence = seconds(now - max(lastSpeech, deaf)), read = talkRead.min() ?? 0
        // The recognizers tell the last word late, as if it were said then, so
        // where it is quiet the quiet counts.
        if lastWord != nil || spoken > rate / 5, silence > Listener.pause { return true }
        if let lastWord {
            let since = seconds(now - lastWord)
            if since > Listener.lost { return false }
            return since > Listener.unquiet && seconds(read - lastWord) > Listener.unquiet - 0.2 ? true : nil
        }
        let since = seconds(now - max(began, deaf))
        if since > Listener.lost { return false }
        return since > Listener.patience && (silence > Listener.patience || seconds(read - deaf) > Listener.pause) ? false : nil
    }

    /// Completes the recording, of what follows the phrase.
    private func finish() {
        guard let cut else { return }
        talk?.stop()
        talk = nil
        do {
            try file?.close()
            let sound = try Data(contentsOf: path).dropFirst(44 + cut * 2)
            try (header(sound.count) + sound).write(to: path)
        } catch { fail(error.localizedDescription) }
        file = nil
        say("saved")
    }

    private func record(_ f: [Int16], _ loud: Double) {
        save(f)
        talk?.add(f)
        // The phrase is settled once something, or nothing, is after it.
        if now - began > rate * 12 / 10 || Double(now - lastSpeech) >= Listener.hush * Double(rate) { seek() }
        level = max(level, loud)
        if now % (Loudness.frame * 2) == 0 {
            let db = 20 * log10(max(level, 1e-6))
            say(String(format: "level %.2f", min(max((db + 50) / 26, 0), 1)))
            level = 0
        }
        if now > deaf, speechRun >= 3 { spoken += f.count }
        if !ended { hush() }
        if !ended, let sure = isOver {
            (ended, endedAt) = (true, now)
            say(sure ? "end" : "end unsure")
        }
        // Mako stops it at once, unless it is not there to.
        if ended, now - endedAt > rate * 5 { obey("stop") }
    }

    /// Tells of the quiet after what the user said, and of its end.
    private func hush() {
        let quiet = Double(now - max(lastSpeech, deaf)) / Double(rate)
        if hushed, quiet < Listener.hush {
            (hushed, rested) = (false, false)
            say("more")
        } else if !hushed, quiet >= Listener.hush, let cut, lastWord != nil || spoken > rate / 5 {
            hushes += 1
            let part = folder.appending(path: "\(recordings)/pause-\(hushes).wav")
            guard let sound = try? Data(contentsOf: path).dropFirst(44 + cut * 2), (try? (header(sound.count) + sound).write(to: part)) != nil else { return }
            hushed = true
            say("pause " + part.path(percentEncoded: false))
        }
        if hushed, !rested, quiet >= Listener.rest {
            rested = true
            say("quiet")
        }
    }

    private func header(_ bytes: Int) -> Data {
        var d = Data()
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d += Data("RIFF".utf8); put(UInt32(36 + bytes)); d += Data("WAVEfmt ".utf8)
        put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
        d += Data("data".utf8); put(UInt32(bytes))
        return d
    }

    func obey(_ command: String) {
        switch command {
        case "take":
            deaf = now + Int(Listener.chime * Double(rate))
            note?.currentTime = 0
            note?.play()
        case "stop":
            guard file != nil, !stopping else { return }
            stopping = true
            seek()
            finish()
        case "pause":
            paused = true
        case "resume" where paused:
            paused = false
            (pending, recent, lastSpeech) = ([], [], now - rate * 10)
            renew()
        default: break
        }
    }

    // MARK: The microphone

    /// The Mac's own, as a headset's lowers its sound while it is used.
    private static func microphone() -> AVCaptureDevice? {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices
            .first { $0.transportType == Int32(bitPattern: kAudioDeviceTransportTypeBuiltIn) } ?? .default(for: .audio)
    }

    private static func onBattery() -> Bool {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        return IOPSGetProvidingPowerSourceType(info).takeUnretainedValue() as String == kIOPMBatteryPowerKey
    }

    /// Opens the microphone or closes it, as things are now.
    func follow() {
        let rests = pluggedIn && Listener.onBattery() && file == nil
        if rests, !resting {
            close()
            say("resting")
        } else if !rests, session?.isRunning != true {
            close()
            openMicrophone()
        }
        resting = rests
        queue.asyncAfter(deadline: .now() + 10) { self.follow() }
    }

    private func close() {
        session?.stopRunning()
        session = nil
    }

    private func openMicrophone() {
        guard let device = Listener.microphone(), let input = try? AVCaptureDeviceInput(device: device) else {
            return // none for now, as with the lid closed: looked for again
        }
        let session = AVCaptureSession(), output = AVCaptureAudioDataOutput()
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddInput(input), session.canAddOutput(output) else { fail("the microphone cannot be used") }
        session.addInput(input)
        session.addOutput(output)
        session.startRunning()
        self.session = session
        renew()
        say("ready")
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let block = buffer.dataBuffer else { return }
        var samples = [Int16](repeating: 0, count: block.dataLength / 2)
        let copied = samples.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
        if copied == noErr { take(samples) }
    }
}

/// The user's first language that is written as the phrase is.
func language(of phrase: String) -> Locale {
    let arabic = phrase.unicodeScalars.contains { (0x600...0x6FF).contains($0.value) }
    let mine = Locale.preferredLanguages.map(Locale.init(identifier:))
    return mine.first { ($0.language.languageCode?.identifier == "ar") == arabic } ?? Locale(identifier: arabic ? "ar-SA" : "en-US")
}

/// Plays a recording to the listener, for tests, and stops each recording it
/// makes as Mako would. Times are in the file.
func rehearse(_ listener: Listener, _ path: String, _ speed: Double) throws {
    let file = try AVAudioFile(forReading: URL(filePath: path), commonFormat: .pcmFormatInt16, interleaved: true)
    guard file.processingFormat.sampleRate == Double(rate), file.processingFormat.channelCount == 1 else { fail("not 16 kHz mono") }
    let step = rate / 10
    let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(step))!
    var next = Date()
    while file.framePosition < file.length {
        try file.read(into: buffer, frameCount: AVAudioFrameCount(step))
        let samples = Array(UnsafeBufferPointer(start: buffer.int16ChannelData![0], count: Int(buffer.frameLength)))
        listener.queue.sync { listener.take(samples) }
        next += 0.1 / speed
        Thread.sleep(until: next)
    }
    exit(0)
}

@main
struct Wake {
    static func main() {
        var args = Array(CommandLine.arguments.dropFirst())
        setvbuf(stdout, nil, _IOLBF, 0)
        var pluggedIn = false
        if let i = args.firstIndex(of: "--plugged-in") { pluggedIn = true; args.remove(at: i) }
        guard args.count >= 2 else { fail("usage: wake folder phrase [--plugged-in] [--file speech.wav [speed]]") }
        let phrase = Phrase(args[1])
        guard phrase.isLongEnough else { fail("The wake phrase is too short. Use two words, such as Hey Mako.") }
        let listener = Listener(phrase: phrase, folder: URL(filePath: args[0]), language: language(of: args[1]), pluggedIn: pluggedIn)
        if args.count > 3, args[2] == "--file" {
            Thread.detachNewThread {
                do { try rehearse(listener, args[3], args.count > 4 ? Double(args[4]) ?? 1 : 1) } catch { fail(error.localizedDescription) }
            }
        } else {
            listener.queue.async { listener.follow() }
        }
        Thread.detachNewThread {
            while let line = readLine() { listener.queue.async { listener.obey(line) } }
            if args.count == 2 { exit(0) } // Mako has gone
        }
        RunLoop.main.run()
    }
}
