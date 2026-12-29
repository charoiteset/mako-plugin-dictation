// The part of Dictation that has to be a Mac app: the microphone icon over Mako's message box, recording, the shortcut, the wake phrase, and pasting.
// server.mjs opens it and they talk over a local socket, a line of JSON at a time. It quits when the socket closes.
//   Dictation <socket> [recording.wav]   With a recording it "hears" that instead of the microphone, shows nothing and pastes nothing, for the tests.
import AVFoundation
import AppKit
import Carbon.HIToolbox
import Speech

let MAKO = ["com.ironpark.mako", "mako"]
let arguments = CommandLine.arguments.filter { !$0.hasPrefix("-psn") }
let testing = arguments.count > 2

/// Mako in front, whatever its build calls itself. A second Mako with a folder of its own doesn't count.
func makoInFront() -> Bool {
    guard let app = NSWorkspace.shared.frontmostApplication, app.executableURL?.lastPathComponent == "mako-gui" || MAKO.contains(app.bundleIdentifier ?? "") else { return false }
    if checked?.pid != app.processIdentifier { checked = (app.processIdentifier, isOurs(app.processIdentifier, socket: arguments.count > 1 ? arguments[1] : "")) }
    return checked!.ours
}
var checked: (pid: pid_t, ours: Bool)?

/// The same Mako, in front or not.
func makoOpen() -> NSRunningApplication? {
    NSWorkspace.shared.runningApplications.first {
        ($0.executableURL?.lastPathComponent == "mako-gui" || MAKO.contains($0.bundleIdentifier ?? "")) && isOurs($0.processIdentifier, socket: arguments.count > 1 ? arguments[1] : "")
    }
}

/// Whether that Mako keeps its things in the folder our socket is in: <folder>/plugin-data/dictation/s.
func isOurs(_ pid: pid_t, socket: String) -> Bool {
    let environment = environmentOf(pid)
    guard let folder = environment["MAKO_HOME"] ?? environment["HOME"].map({ $0 + "/Library/Application Support/mako" }) else { return true } // macOS didn't say
    let real = { (path: String) in URL(fileURLWithPath: path).resolvingSymlinksInPath().path }
    return real((socket as NSString).deletingLastPathComponent).hasPrefix(real(folder) + "/")
}

func environmentOf(_ pid: pid_t) -> [String: String] {
    var name = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
    guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 4 else { return [:] }
    var bytes = [UInt8](repeating: 0, count: size)
    guard sysctl(&name, 3, &bytes, &size, nil, 0) == 0 else { return [:] }
    // How many arguments, the program, the arguments, and then the environment.
    let count = Int(bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
    let words = bytes[4..<size].split(separator: 0).map { String(decoding: $0, as: UTF8.self) }.dropFirst(1 + count)
    return Dictionary(words.compactMap { word in word.firstIndex(of: "=").map { (String(word[..<$0]), String(word[word.index(after: $0)...])) } }, uniquingKeysWith: { first, _ in first })
}

// MARK: - The socket

final class Line {
    private let handle: FileHandle
    private var rest = Data()
    init?(_ path: String, hear: @escaping ([String: Any]) -> Void) {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        guard withUnsafePointer(to: &address, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, size) } }) == 0 else { return nil }
        signal(SIGPIPE, SIG_IGN)
        handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        handle.readabilityHandler = { [weak self] handle in
            let more = handle.availableData
            DispatchQueue.main.async {
                guard let self, !more.isEmpty else { return NSApp.terminate(nil) }
                self.rest.append(more)
                while let end = self.rest.firstIndex(of: 10) {
                    let line = self.rest[self.rest.startIndex ..< end]
                    self.rest = Data(self.rest[(end + 1)...])
                    if let said = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { hear(said) }
                }
            }
        }
    }
    func say(_ what: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: what) else { return }
        data.append(10)
        try? handle.write(contentsOf: data)
    }
}

// MARK: - The icon

/// The microphone. While you talk it's a thin line that follows your voice, and it can say a few words when something needs you.
final class Icon: NSView {
    enum Look: Equatable { case microphone, voice, words(String) }
    var look = Look.microphone { didSet { needsDisplay = true } }
    var level = 0.0
    var pressed: () -> Void = {}, moved: (NSPoint) -> Void = { _ in }, menuFor: () -> NSMenu = { NSMenu() }
    private var shown = 0.0, phase = 0.0, over = false, from: NSPoint?, dragged = false
    static let font = NSFont.systemFont(ofSize: 13)

    var wanted: NSSize {
        switch look {
        case .microphone: NSSize(width: 28, height: 28)
        case .voice: NSSize(width: 150, height: 28)
        case .words(let words): NSSize(width: ceil((words as NSString).size(withAttributes: [.font: Icon.font]).width) + 28, height: 28)
        }
    }
    func step() {
        guard look == .voice else { return }
        shown += (level - shown) * 0.18
        phase += 0.09
        needsDisplay = true
    }
    override func draw(_ dirty: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if look != .microphone || over { // the icon alone has no frame
            (dark ? NSColor(white: 0.17, alpha: 0.98) : NSColor(white: 0.95, alpha: 0.98)).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        }
        switch look {
        case .microphone:
            let size = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular).applying(.init(paletteColors: [dark ? NSColor(white: 0.68, alpha: 1) : NSColor(white: 0.4, alpha: 1)]))
            guard let image = NSImage(systemSymbolName: "mic", accessibilityDescription: "Dictate")?.withSymbolConfiguration(size) else { return }
            image.draw(in: NSRect(x: bounds.midX - image.size.width / 2, y: bounds.midY - image.size.height / 2, width: image.size.width, height: image.size.height))
        case .words(let words):
            let how: [NSAttributedString.Key: Any] = [.font: Icon.font, .foregroundColor: NSColor.labelColor], size = (words as NSString).size(withAttributes: how)
            (words as NSString).draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2), withAttributes: how)
        case .voice:
            let line = NSBezierPath(), left = 12.0, width = bounds.width - 24
            for i in 0 ... 120 {
                let at = Double(i) / 120, edge = sin(.pi * at)
                let wave = sin(at * 11 - phase) * 0.7 + sin(at * 19 - phase * 1.4) * 0.3
                let point = NSPoint(x: left + at * width, y: bounds.midY + wave * edge * (0.5 + shown * bounds.height * 0.36))
                if i == 0 { line.move(to: point) } else { line.line(to: point) }
            }
            line.lineWidth = 1.5
            NSColor.secondaryLabelColor.setStroke()
            line.stroke()
        }
    }
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }
    override func mouseEntered(with _: NSEvent) { over = true; needsDisplay = true }
    override func mouseExited(with _: NSEvent) { over = false; needsDisplay = true }
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { from = event.locationInWindow; dragged = false }
    override func mouseDragged(with _: NSEvent) {
        guard let from, let window else { return }
        let mouse = NSEvent.mouseLocation, to = NSPoint(x: mouse.x - from.x, y: mouse.y - from.y)
        if !dragged, hypot(to.x - window.frame.minX, to.y - window.frame.minY) < 4 { return }
        dragged = true
        window.setFrameOrigin(to)
    }
    override func mouseUp(with _: NSEvent) {
        if dragged, let window { moved(window.frame.origin) } else { pressed() }
        from = nil
    }
    var dragging: Bool { from != nil }
    override func menu(for _: NSEvent) -> NSMenu? { menuFor() }
}

/// Holds the icon back in a Mako that just opened, until its place is known and still, so it doesn't show in one spot and slide to another.
struct Arrival {
    private var pid: pid_t?, opened = 0.0, target: NSRect?, still = 0.0, done = false
    /// A Mako that doesn't say where its message box is gets the worked-out place after two seconds.
    mutating func ready(pid now: pid_t, told: Bool, target place: NSRect, at time: Double) -> Bool {
        if pid != now { self = Arrival(); pid = now; opened = time }
        if done { return true }
        if target != place { target = place; still = time }
        done = time - still >= 0.3 && (told || time - opened >= 2)
        return done
    }
}

/// Keeps the icon on Mako's window, and only while Mako is in front. It never takes the keyboard.
final class Spot {
    let icon = Icon(frame: NSRect(x: 0, y: 0, width: 28, height: 28))
    var level: () -> Double = { 0 }
    private var back: DispatchWorkItem?
    private lazy var panel: NSPanel = {
        let panel = NSPanel(contentRect: icon.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.contentView = icon
        return panel
    }()

    init() {
        guard !testing else { return }
        icon.moved = { [weak self] origin in
            guard let self, let window = Spot.mako() else { return }
            UserDefaults.standard.set([window.maxX - origin.x - self.panel.frame.width, origin.y - window.minY], forKey: "place")
        }
        let timer = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in self?.follow() }
        RunLoop.main.add(timer, forMode: .common)
    }

    /// Mako's front window, in the coordinates AppKit uses. macOS tells where windows are without asking the user.
    static func mako() -> NSRect? {
        guard makoInFront(), let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, let first = NSScreen.screens.first,
              let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for window in all where window[kCGWindowOwnerPID as String] as? pid_t == pid && window[kCGWindowLayer as String] as? Int == 0 {
            guard let bounds = window[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: bounds), rect.width > 400, rect.height > 300 else { continue }
            return NSRect(x: rect.minX, y: first.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        }
        return nil
    }
    /// Where the row of buttons in Mako's message box has room, from the window's right and bottom, until the user drags the icon somewhere else.
    /// Mako saves its widths, but not whether the right panel is open, so there's always room left for it: without it the icon is further left, in the same row.
    static func row(in width: Double, looks: [String: Any]) -> [Double] {
        func size(_ name: String, _ usual: Double) -> Double { (looks[name] as? Double).flatMap { $0 > 0 ? $0 : nil } ?? usual }
        let scale = size("ui_scale", 100) / 100, sidebar = size("sidebar_width", 272), panel = size("details_width", 320)
        let details = width < sidebar + panel + 400 ? 0 : panel // a narrow window has no room for both
        let chat = width - sidebar - details, side = max(0, (chat - size("chat_max_width", 900)) / 2)
        let compact = looks["compact_chat"] as? Bool == true
        return [details + side + (compact ? 165 : 210) * scale, (compact ? 44 : 69.5) * scale]
    }
    static func looks() -> [String: Any] {
        guard arguments.count > 1, let data = FileManager.default.contents(atPath: URL(fileURLWithPath: arguments[1]).appendingPathComponent("../../../gui.json").standardizedFileURL.path) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
    /// A Mako that keeps a place free for the icon writes where it is, as its panels open and close, and null while there's no message box.
    struct Place: Decodable {
        struct Slot: Decodable { let right, bottom, window: Double }
        let pid: pid_t, slot: Slot?
    }
    static func place() -> Place? {
        guard arguments.count > 1, let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let data = FileManager.default.contents(atPath: URL(fileURLWithPath: arguments[1]).appendingPathComponent("../../../run/mic-slot.json").standardizedFileURL.path),
              let place = try? JSONDecoder().decode(Place.self, from: data), place.pid == pid else { return nil } // left by a Mako that's gone
        return place
    }
    private var beat = 0, window: NSRect?, row = [530, 69.5], arrival = Arrival()
    var asked = false, look: () -> Void = {} // whether a chat is open in Mako, and asking for that
    private var told: Bool? // the same, from a Mako that says where the message box is
    var chat: Bool { told ?? asked }
    var changed: () -> Void = {}
    private func follow() {
        beat += 1
        if beat % 36 == 0 { look() }
        if beat % 6 == 0 || panel.isVisible == false && beat % 3 == 0 {
            window = Spot.mako()
        }
        if beat % 3 == 0, let window {
            let place = Spot.place(), before = chat
            told = place.map { $0.slot != nil }
            // Another window of Mako's has a width of its own, and only the main one says where its message box is.
            if let slot = place?.slot, abs(slot.window - window.width) < 2 { row = [slot.right, slot.bottom + 1] } else { row = Spot.row(in: window.width, looks: Spot.looks()) }
            if chat != before { changed() }
        }
        guard let window, chat || icon.look != .microphone else { if panel.isVisible { panel.orderOut(nil) }; return }
        icon.level = level()
        icon.step()
        if icon.dragging { return }
        // Kept from the right and the bottom, where the message box is, and it grows to the left.
        let kept = UserDefaults.standard.array(forKey: "place") as? [Double] ?? row, size = icon.wanted
        let x = min(max(window.maxX - kept[0] - size.width, window.minX + 4), window.maxX - size.width - 4), y = min(max(window.minY + kept[1], window.minY + 4), window.maxY - size.height - 4)
        let frame = NSRect(origin: NSPoint(x: x, y: y), size: size)
        if !panel.isVisible, let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
           !arrival.ready(pid: pid, told: told != nil, target: frame, at: ProcessInfo.processInfo.systemUptime) { return }
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
        if let seconds = lasts { lasts = nil; goBack(after: seconds) }
    }
    private var lasts: Double?
    /// The seconds count from when the user can see it: with the wake phrase they may be in another app.
    func show(_ look: Icon.Look, for seconds: Double? = nil) {
        back?.cancel()
        icon.look = look
        lasts = seconds
    }
    private func goBack(after seconds: Double) {
        let later = DispatchWorkItem { [weak self] in self?.icon.look = .microphone }
        back = later
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: later)
    }
}

// MARK: - The shortcut

final class Keys {
    static let shortcuts: [String: (UInt32, Int)] = [
        "Shift+Command+Space": (UInt32(kVK_Space), shiftKey | cmdKey),
        "Control+Option+D": (UInt32(kVK_ANSI_D), controlKey | optionKey),
        "Control+Shift+Space": (UInt32(kVK_Space), controlKey | shiftKey),
    ]
    private var refs: [UInt32: EventHotKeyRef] = [:]
    var pressed: (UInt32, Bool) -> Void = { _, _ in }

    init() {
        var kinds = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, me in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            Unmanaged<Keys>.fromOpaque(me!).takeUnretainedValue().pressed(id.id, GetEventKind(event) == UInt32(kEventHotKeyPressed))
            return noErr
        }, 2, &kinds, Unmanaged.passUnretained(self).toOpaque(), nil)
    }
    /// The keys are only taken while they're needed, so they do what they always did everywhere else.
    func hold(_ id: UInt32, _ key: (UInt32, Int)?) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
        guard let key else { return }
        var ref: EventHotKeyRef?
        if RegisterEventHotKey(key.0, UInt32(key.1), EventHotKeyID(signature: 0x4D4B_4454, id: id), GetApplicationEventTarget(), 0, &ref) == noErr { refs[id] = ref }
    }
}

// MARK: - The fn key

/// What presses of fn mean: held, it dictates for as long as it is, and pressed twice, until it's pressed twice again.
struct FnKey {
    enum Act { case toggle, hold, release }
    static let holdAfter = 0.25, tapGap = 0.35
    private(set) var down = false
    private var spent = false, held = false, since = 0.0, tapped: Double? // spent: this press has had its meaning, or goes with another key

    /// Whether fn and any other key are down, now and then on from the last time.
    mutating func see(fn: Bool, other: Bool, at time: Double) -> Act? {
        if fn, !down {
            let twice = !other && tapped.map { time - $0 <= FnKey.tapGap } == true
            self = FnKey(down: true, spent: twice || other, since: time)
            return twice ? .toggle : nil
        }
        if !fn, down {
            let was = self
            self = FnKey()
            if was.held { return .release }
            if !was.spent, !other, time - was.since < FnKey.holdAfter { tapped = time }
            return nil
        }
        if other { // fn+delete and the like. Words being said aren't lost to a stray key.
            tapped = nil
            spent = down
        } else if down, !spent, !held, time - since >= FnKey.holdAfter {
            held = true
            return .hold
        }
        return nil
    }
}

/// What macOS does when fn is pressed, such as changing the language. It asks no app first, so that is put off while fn dictates.
/// What it was is kept until it's put back, so after a crash that happens the next time this app opens.
struct FnAction {
    var get: () -> Int32, set: (Int32) -> Void, kept = UserDefaults.standard
    static let nothing: Int32 = 0

    func putOff() {
        let was = get()
        guard was != FnAction.nothing else { return } // the user's own choice, or put off already
        kept.set(Int(was), forKey: "fn-action")
        kept.synchronize()
        set(FnAction.nothing)
    }
    func putBack() {
        guard let was = kept.object(forKey: "fn-action") as? Int else { return }
        if get() == FnAction.nothing { set(Int32(was)) } // one chosen since is left as it is
        kept.removeObject(forKey: "fn-action")
    }
    /// This Mac's, with the calls System Settings makes, which work at once.
    static let system: FnAction? = {
        guard let carbon = dlopen("/System/Library/Frameworks/Carbon.framework/Carbon", RTLD_NOW),
              let get = dlsym(carbon, "TISGetFnUsageType"), let set = dlsym(carbon, "TISUpdateFnUsageType") else { return nil }
        return FnAction(get: unsafeBitCast(get, to: (@convention(c) () -> Int32).self), set: unsafeBitCast(set, to: (@convention(c) (Int32) -> Void).self))
    }()
}

/// Looks at fn while it's wanted. Being told of keys needs a permission, and looking whether one is down doesn't. Which other key is down is neither kept nor passed on.
final class FnWatch {
    var act: (FnKey.Act) -> Void = { _ in }
    private var key = FnKey(), timer: Timer?
    var wanted = false {
        didSet {
            settle()
            guard wanted, timer == nil else { return }
            key = FnKey()
            timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in self?.look() }
            RunLoop.main.add(timer!, forMode: .common)
        }
    }
    /// macOS keeps its own use of fn until fn was seen here once, so it's never lost on a Mac where this can't see the key.
    private func settle() { wanted && UserDefaults.standard.bool(forKey: "fn-seen") ? FnAction.system?.putOff() : FnAction.system?.putBack() }
    private func look() {
        guard wanted || key.down else { timer?.invalidate(); timer = nil; return } // a press is followed to its end, in another app too
        func isDown(_ code: Int) -> Bool { CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(code)) }
        let other = (0 ..< 128).contains { $0 != kVK_Function && $0 != kVK_CapsLock && isDown($0) }
        // Arrows and F keys count as fn too in these flags, but they are other keys that are down.
        guard let what = key.see(fn: NSEvent.modifierFlags.contains(.function), other: other, at: ProcessInfo.processInfo.systemUptime) else { return }
        if !UserDefaults.standard.bool(forKey: "fn-seen") { UserDefaults.standard.set(true, forKey: "fn-seen"); settle() }
        act(what)
    }
}

// MARK: - The wake phrase

/// The program that waits for the user's phrase and records what follows it, wake.swift. It comes with the app, and needs macOS 26.
/// It has the microphone open, so it only runs while the user has turned it on and Mako is open.
final class Wake {
    struct Word: Equatable { let phrase: String, pluggedIn: Bool }
    var told: (String, String) -> Void = { _, _ in }
    private(set) var word: Word?
    private var program: Process?, input: FileHandle?

    func listen(for new: Word?) {
        guard new != word else { return }
        word = new
        stop()
        start()
    }
    func tell(_ command: String) { try? input?.write(contentsOf: Data("\(command)\n".utf8)) }
    /// It exits when its input ends, also when this app does.
    func stop() {
        program = nil
        try? input?.close()
        input = nil
    }
    private func start() {
        guard let word else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dictation-wake-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let program = Process(), to = Pipe(), from = Pipe()
        program.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/wake")
        program.arguments = [folder.path, word.phrase] + (word.pluggedIn ? ["--plugged-in"] : []) + (testing ? ["--file", arguments[2]] : [])
        (program.standardInput, program.standardOutput) = (to, from)
        var rest = Data()
        from.fileHandleForReading.readabilityHandler = { [weak self, weak program] handle in
            let more = handle.availableData
            if more.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async {
                rest.append(more)
                while let end = rest.firstIndex(of: 10) {
                    let line = String(decoding: rest[rest.startIndex ..< end], as: UTF8.self)
                    rest = Data(rest[(end + 1)...])
                    guard let self, let program, self.program === program else { continue }
                    let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
                    self.told(parts[0], parts.count > 1 ? parts[1] : "")
                }
            }
        }
        program.terminationHandler = { [weak self] program in
            try? FileManager.default.removeItem(at: folder)
            DispatchQueue.main.async {
                guard let self, self.program === program else { return }
                self.stop()
                self.told("over", "")
                if !testing { DispatchQueue.main.asyncAfter(deadline: .now() + 30) { if self.program == nil { self.start() } } }
            }
        }
        do { try program.run() } catch { return told("error", error.localizedDescription) }
        (self.program, input) = (program, to.fileHandleForWriting)
    }
    /// What a crash left behind.
    static func tidy() {
        let folder = FileManager.default.temporaryDirectory
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix("dictation-wake-") {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}

// MARK: - The signature

/// Where the user writes how they want their words written. It opens from the menu, and closes with Save or Cancel.
final class SignatureBox: NSObject, NSWindowDelegate {
    final class Words: NSTextView {
        var example = ""
        override func draw(_ dirty: NSRect) {
            super.draw(dirty)
            guard string.isEmpty else { return }
            let room = bounds.insetBy(dx: textContainerInset.width + 5, dy: textContainerInset.height)
            (example as NSString).draw(with: room, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [.font: font!, .foregroundColor: NSColor.placeholderTextColor])
        }
        override func didChangeText() { super.didChangeText(); needsDisplay = true }
        override func cancelOperation(_: Any?) { window?.close() }
    }
    private(set) var window: NSWindow?
    private var words: Words!, save: (String) -> Void = { _ in }, before: NSRunningApplication?

    func open(_ own: String, example: String, save: @escaping (String) -> Void) {
        self.save = save
        if window == nil {
            before = NSWorkspace.shared.frontmostApplication
            window = make()
            window!.center()
        }
        words.string = own
        words.example = example
        SignatureBox.editKeys()
        NSApp.activate(ignoringOtherApps: true)
        window!.makeKeyAndOrderFront(nil)
        window!.makeFirstResponder(words)
    }
    private func make() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 230), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.title = "Signature"
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.delegate = self
        let label = NSTextField(labelWithString: "Your writing style.")
        label.textColor = .secondaryLabelColor
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 380, height: 120))
        words = Words(frame: scroll.bounds)
        words.isRichText = false
        words.allowsUndo = true
        words.font = .systemFont(ofSize: 13)
        words.textContainerInset = NSSize(width: 4, height: 7)
        words.autoresizingMask = .width
        words.setAccessibilityLabel("Signature")
        scroll.documentView = words
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let cancel = NSButton(title: "Cancel", target: window, action: #selector(NSWindow.close)), done = NSButton(title: "Save", target: self, action: #selector(saved))
        done.keyEquivalent = "\r"
        let buttons = NSStackView(views: [cancel, done]), all = NSView()
        for view in [label, scroll, buttons] { view.translatesAutoresizingMaskIntoConstraints = false; all.addSubview(view) }
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: all.topAnchor, constant: 16), label.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            scroll.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 10), scroll.leadingAnchor.constraint(equalTo: all.leadingAnchor, constant: 20), scroll.trailingAnchor.constraint(equalTo: all.trailingAnchor, constant: -20),
            buttons.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 16), buttons.trailingAnchor.constraint(equalTo: scroll.trailingAnchor), buttons.bottomAnchor.constraint(equalTo: all.bottomAnchor, constant: -16),
        ])
        window.contentView = all
        return window
    }
    @objc func saved() {
        save(words.string.trimmingCharacters(in: .whitespacesAndNewlines))
        window?.close()
    }
    func windowWillClose(_: Notification) {
        window = nil
        before?.activate(options: [])
    }
    /// An app without a menu bar has no Command+V and the like of its own.
    private static func editKeys() {
        guard NSApp.mainMenu == nil else { return }
        let edit = NSMenu(title: "Edit"), item = NSMenuItem()
        for (title, action, key) in [("Undo", "undo:", "z"), ("Redo", "redo:", "Z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        item.submenu = edit
        NSApp.mainMenu = NSMenu()
        NSApp.mainMenu!.addItem(item)
    }
}

// MARK: - Dictation

final class Dictation: NSObject, NSApplicationDelegate {
    enum Phase { case idle, asking, recording, writing }
    let spot = Spot(), keys = Keys(), fn = FnWatch(), wake = Wake()
    var phrase: Wake.Word?, woken: URL?, wokenLevel = 0.0, saved: (() -> Void)?, wrong = "" // woken: the recording that the phrase began
    var fnOn = false, count = 0, held: Int? // the recording that fn is held for
    var line: Line!
    var phase = Phase.idle, recorder: AVAudioRecorder?, shortcut: String?, pressedAt = Date.distantPast, limit: Timer?, style = "as-spoken", signature = "", example = ""

    func applicationDidFinishLaunching(_: Notification) {
        guard arguments.count > 1, let line = Line(arguments[1], hear: { [weak self] in self?.told($0) }) else { return NSApp.terminate(nil) }
        self.line = line
        if !testing { FnAction.system?.putBack() } // left off by a crash
        signal(SIGTERM, SIG_IGN)
        ending = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        ending?.setEventHandler { NSApp.terminate(nil) }
        ending?.resume()
        fn.act = { [weak self] in self?.fnDid($0) }
        if !testing { Wake.tidy() }
        wake.told = { [weak self] in self?.wakeTold($0, $1) }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.followWake() }
        }
        keys.pressed = { [weak self] id, down in self?.key(id, down) }
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didDeactivateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.look(); self?.takeKeys() }
        }
        spot.look = { [weak self] in self?.look() }
        spot.changed = { [weak self] in self?.takeKeys() }
        clicks = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.look() } }
        spot.icon.pressed = { [weak self] in self?.press() }
        spot.icon.menuFor = { [weak self] in self?.menu() ?? NSMenu() }
        spot.level = { [weak self] in
            if let self, self.woken != nil { return self.wokenLevel }
            guard let recorder = self?.recorder else { return 0 }
            recorder.updateMeters()
            return max(0, min(1, (Double(recorder.averagePower(forChannel: 0)) + 50) / 42))
        }
        line.say(["at": "open"])
    }

    private var ending: DispatchSourceSignal?
    func applicationWillTerminate(_: Notification) { wake.stop(); if !testing { FnAction.system?.putBack() } }

    // A right click on the icon.
    static let styles = [("As spoken", "as-spoken"), ("Engineering", "engineering"), ("Debug", "debug"), ("Signature", "signature")]
    func menu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, _ value: String = "", on: Bool = false) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = value
            item.state = on ? .on : .off
            menu.addItem(item)
        }
        for (title, id) in Dictation.styles {
            if id == "signature" { menu.addItem(.separator()) }
            add(title, #selector(pick), id, on: id == style)
        }
        return menu
    }
    @objc func pick(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        guard id == "signature" else { return line.say(["at": "style", "style": id]) }
        box.open(signature, example: example) { [weak self] own in self?.line.say(["at": "style", "style": id, "signature": own]) }
    }
    let box = SignatureBox()

    /// macOS asks the user, once for each version of this app, because it forgets the answer when the app changes.
    func askToPaste() {
        let made = (try? FileManager.default.attributesOfItem(atPath: Bundle.main.executablePath ?? ""))?[.modificationDate] as? Date ?? .distantPast
        guard UserDefaults.standard.object(forKey: "asked") as? Date != made else { return }
        UserDefaults.standard.set(made, forKey: "asked")
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    func press() { phase == .recording ? stop() : phase == .idle ? start() : () }

    // Only Mako knows which page is open, and the helper asks it.
    private var clicks: Any?
    func look() {
        guard !testing, makoInFront(), let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        line.say(["at": "look", "pid": Int(pid)])
    }

    func takeKeys() {
        if !testing { fn.wanted = fnOn && makoInFront() && (spot.chat || phase != .idle) }
        keys.hold(1, makoInFront() && (spot.chat || phase != .idle) ? shortcut.flatMap { Keys.shortcuts[$0] } : nil)
        keys.hold(2, makoInFront() && phase == .recording ? (UInt32(kVK_Escape), 0) : nil)
    }

    /// Hold to talk, or press once to start and once more to stop.
    func key(_ id: UInt32, _ down: Bool) {
        if id == 2 { if down { cancel() }; return }
        if down {
            pressedAt = phase == .idle ? Date() : .distantFuture; press()
        } else if phase == .recording, Date().timeIntervalSince(pressedAt) > 0.6 { stop() }
    }

    func fnDid(_ what: FnKey.Act) {
        switch what {
        case .toggle: press()
        case .hold: if phase == .idle { start(); held = count }
        case .release:
            if held == count, phase == .asking || phase == .recording { stop() }
            held = nil
        }
    }

    func told(_ said: [String: Any]) {
        let text = said["text"] as? String ?? ""
        switch said["do"] as? String {
        case "keys":
            shortcut = said["shortcut"] as? String; fnOn = said["fn"] as? Bool ?? false; takeKeys()
            phrase = (said["phrase"] as? String).map { Wake.Word(phrase: $0, pluggedIn: said["pluggedIn"] as? Bool ?? false) }
            wrong = ""
            followWake()
        case "state": style = said["style"] as? String ?? style; signature = said["signature"] as? String ?? ""; example = said["example"] as? String ?? ""
        case "page": spot.asked = said["chat"] as? Bool ?? true; takeKeys()
        case "press": press()
        case "cancel": cancel()
        case "hear": hear(URL(fileURLWithPath: said["file"] as? String ?? ""))
        case "take": take()
        case "drop": drop(); if !text.isEmpty { spot.show(.words(text), for: 6) }
        case "finish": finishWoken(for: said["session"] as? String ?? "")
        case "done": if woken != nil { endWoken { try? FileManager.default.removeItem(at: $0) } }
        case "sent":
            phase = .idle
            text.isEmpty ? spot.show(.microphone) : spot.show(.words(text), for: 6)
            line.say(["at": "idle"])
        case "write": phase = .idle; write(text, note: said["note"] as? String ?? "", copy: said["copy"] as? Bool ?? false)
        case "say": if phase != .recording { phase = .idle; spot.show(.words(text), for: 6) }
        default: break
        }
    }

    // What follows the wake phrase. The helper knows which chat is open, and when what was said is a whole sentence.
    func followWake() {
        guard phrase != nil, testing || makoOpen() != nil else { if woken != nil { cancel() }; return wake.listen(for: nil) }
        if phrase == wake.word { return }
        if testing { return wake.listen(for: phrase) }
        AVCaptureDevice.requestAccess(for: .audio) { allowed in
            DispatchQueue.main.async {
                if self.woken != nil { self.cancel() }
                allowed ? self.wake.listen(for: self.phrase) : self.spot.show(.words("Allow the microphone in System Settings, Privacy & Security"), for: 6)
            }
        }
    }
    func wakeTold(_ what: String, _ rest: String) {
        switch what {
        case "heard":
            guard phase == .idle, woken == nil, saved == nil else { return wake.tell("stop") }
            (phase, woken, wokenLevel) = (.asking, URL(fileURLWithPath: rest), 0)
            line.say(["at": "woken", "pid": Int(makoOpen()?.processIdentifier ?? 0)])
        case "level": wokenLevel = Double(rest) ?? 0
        case "pause": woken != nil ? line.say(["at": "paused", "file": rest]) : ()
        case "more": line.say(["at": "more"])
        case "quiet": line.say(["at": "rested"])
        case "end": line.say(["at": "ended", "sure": rest.isEmpty])
        case "saved": let then = saved; saved = nil; then?()
        case "error":
            if wrong != rest { wrong = rest; spot.show(.words("The wake phrase is off: \(rest)"), for: 8) }
        case "over": // it stopped by itself
            saved = nil
            if woken != nil { woken = nil; phase = .idle; spot.show(.microphone); line.say(["at": "idle"]) }
        default: break
        }
    }
    private func take() {
        guard woken != nil, phase == .asking else { return }
        phase = .recording
        wake.tell("take")
        takeKeys()
        spot.show(.voice)
        line.say(["at": "recording"])
    }
    private func drop() {
        guard woken != nil else { return }
        endWoken { try? FileManager.default.removeItem(at: $0) }
        phase = .idle
        spot.show(.microphone)
    }
    /// Has the helper write down all of it, for a chat, or for the message box when that's empty.
    private func finishWoken(for session: String) {
        guard woken != nil else { return }
        endWoken { [weak self] file in self?.line.say(["at": "recorded", "file": file.path, "session": session]) }
    }
    private func endWoken(_ then: @escaping (URL) -> Void) {
        guard let file = woken else { return }
        woken = nil
        phase = .writing
        keys.hold(2, nil)
        spot.show(.words("Writing"))
        saved = { then(file) }
        wake.tell("stop")
    }

    func start() {
        guard woken == nil else { return }
        phase = .asking
        count += 1
        if testing { return begin() }
        AVCaptureDevice.requestAccess(for: .audio) { allowed in
            DispatchQueue.main.async {
                allowed ? self.begin() : self.failed("Allow the microphone in System Settings, Privacy & Security")
            }
        }
    }

    func begin() {
        guard phase == .asking else { return } // stopped before macOS had an answer
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("dictation-\(UUID().uuidString).wav")
        if testing {
            try? FileManager.default.copyItem(at: URL(fileURLWithPath: arguments[2]), to: file)
            fake = file
        } else {
            let sound: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false]
            guard let recorder = try? AVAudioRecorder(url: file, settings: sound), recorder.prepareToRecord() else { return failed("The microphone doesn't work") }
            recorder.isMeteringEnabled = true
            wake.tell("pause") // or it would hear the phrase in a dictation
            guard recorder.record() else { wake.tell("resume"); return failed("The microphone doesn't work") }
            self.recorder = recorder
        }
        phase = .recording
        takeKeys()
        limit = Timer.scheduledTimer(withTimeInterval: 600, repeats: false) { [weak self] _ in self?.stop() }
        spot.show(.voice)
        line.say(["at": "recording"])
    }
    var fake: URL?

    func stop() {
        if woken != nil { return phase == .recording ? finishWoken(for: "") : () } // ended by hand, so it isn't sent
        if phase == .asking { phase = .idle; return line.say(["at": "idle"]) }
        guard phase == .recording, let file = recorder?.url ?? fake else { return }
        let seconds = recorder?.currentTime ?? 1
        end()
        guard seconds > 0.3 else { try? FileManager.default.removeItem(at: file); phase = .idle; spot.show(.microphone); return line.say(["at": "idle"]) }
        phase = .writing
        spot.show(.words("Writing"))
        line.say(["at": "recorded", "file": file.path])
    }
    func cancel() {
        if woken != nil {
            drop()
            return line.say(["at": "idle"])
        }
        guard phase == .recording else { return }
        if let file = recorder?.url ?? fake { end(); try? FileManager.default.removeItem(at: file) }
        phase = .idle
        spot.show(.microphone)
        line.say(["at": "idle"])
    }
    private func end() {
        recorder?.stop()
        recorder = nil
        wake.tell("resume")
        fake = nil
        limit?.invalidate()
        keys.hold(2, nil)
    }
    func failed(_ why: String) {
        phase = .idle
        spot.show(.words(why), for: 6)
        line.say(["at": "failed", "error": why])
    }

    /// Puts the words where the cursor is in Mako. Without permission to paste, they're on the clipboard.
    func write(_ text: String, note: String, copy: Bool = false) {
        let board = NSPasteboard.general
        guard AXIsProcessTrusted(), makoInFront(), !testing, !copy else {
            if !testing {
                board.clearContents()
                board.setString(text, forType: .string)
                if !AXIsProcessTrusted() { askToPaste() }
            }
            spot.show(.words(note.isEmpty ? "Copied. Press ⌘V" : "Copied, press ⌘V. \(note)"), for: note.isEmpty ? 4 : 7)
            return line.say(["at": "copied"])
        }
        let before = (board.pasteboardItems ?? []).map { item in item.types.compactMap { type in item.data(forType: type).map { (type, $0) } } }
        board.clearContents()
        board.setString(text, forType: .string)
        let mine = board.changeCount
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
        note.isEmpty ? spot.show(.microphone) : spot.show(.words(note), for: 6)
        line.say(["at": "pasted"])
        // Give back what was copied before, unless something else was copied since.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard board.changeCount == mine else { return }
            board.clearContents()
            board.writeObjects(before.map { kinds in
                let item = NSPasteboardItem()
                for (type, data) in kinds { item.setData(data, forType: type) }
                return item
            })
        }
    }

    /// macOS before 26 only has the older recognizer. It's used on this Mac or not at all.
    func hear(_ file: URL) {
        SFSpeechRecognizer.requestAuthorization { allowed in
            DispatchQueue.main.async {
                func no(_ why: String) { self.line.say(["at": "heard", "error": why]) }
                guard allowed == .authorized else { return no("Allow Dictation in System Settings, Privacy & Security, Speech Recognition.") }
                guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
                    return no("This macOS can't write your language without sending your voice to Apple. Choose Whisper in Dictation's settings.")
                }
                let request = SFSpeechURLRecognitionRequest(url: file)
                request.requiresOnDeviceRecognition = true
                request.shouldReportPartialResults = false
                request.addsPunctuation = true
                var answered = false
                recognizer.recognitionTask(with: request) { result, error in
                    guard !answered, result?.isFinal == true || error != nil else { return }
                    answered = true
                    DispatchQueue.main.async {
                        if let result { self.line.say(["at": "heard", "text": result.bestTranscription.formattedString]) } else { no(error!.localizedDescription) }
                    }
                }
            }
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let dictation = Dictation()
app.delegate = dictation
app.run()
