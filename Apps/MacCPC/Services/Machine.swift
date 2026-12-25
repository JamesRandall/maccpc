import AppKit
import CPCAgent
import CPCKit
import SwiftUI
import UniformTypeIdentifiers

/// The CPC in the window: what the menus, toolbar, library and agents all
/// work.
@MainActor @Observable
final class Machine {
    static let shared = Machine()

    /// Something put in it: a tape or a disc.
    struct Media: Equatable {
        var url: URL
        /// Where a disc's changes go, if that's not where it came from.
        var file: URL
        @MainActor var title: String { GameLibrary.shared.title(for: url) }
    }

    @ObservationIgnored private(set) var host: EmulatorHost?
    @ObservationIgnored var renderer: Renderer?
    private(set) var isOn = false
    /// What was last started.
    private(set) var program: URL?
    private(set) var tape: Media?
    private(set) var discs: [Media?] = [nil, nil]
    private(set) var paused = false
    private(set) var fullSpeed = false
    /// Why the debugger stopped it, while it's stopped.
    private(set) var stopReason: String?
    private(set) var stopNumber = 0
    private(set) var recording: URL?
    @ObservationIgnored private var recorder: VideoRecorder?
    var error: String?
    /// A passing message over the picture.
    private(set) var notice: String?
    var showingTimeline = false
    private(set) var lights: Lights = []
    private(set) var hurrying = false
    private(set) var speed = 0.0
    /// Goes up when a tape or disc is changed, by anyone.
    private(set) var mediaNumber = 0
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var pausedByBackground = false
    @ObservationIgnored let debugger = DebuggerModel()

    nonisolated static let tapeTypes = ["cdt", "tzx", "csw", "wav"], discTypes = ["dsk", "edsk"], programTypes = ["bas", "bin", "asm", "z80", "s"]
    nonisolated static let snapshotType = "sna", stateType = "maccpcstate"
    nonisolated static let mediaTypes = tapeTypes + discTypes + programTypes + [snapshotType, "zip"]
    nonisolated static func canOpen(_ u: URL) -> Bool { (mediaTypes + [stateType]).contains(u.pathExtension.lowercased()) }

    var title: String { program.map { GameLibrary.shared.title(for: $0) } ?? "MacCPC" }

    // MARK: On and off

    /// Switches it on, if it isn't.
    @discardableResult
    func switchOn() -> EmulatorHost? {
        if let host { return host }
        do {
            let s = AppSettings.shared
            let cpc = try AppSettings.makeCPC()
            try cpc.command("set_machine", s.machine)
            try cpc.command("options", s.options)
            let h = EmulatorHost(cpc: cpc)
            h.onStop = { r, agent in Task { @MainActor in Machine.shared.stopped(r, byAgent: agent) } }
            h.onDiscSaved = { u, e in Task { @MainActor in if let e { Machine.shared.error = "“\(u.lastPathComponent)” couldn’t be saved: \(e.localizedDescription)" } else { Machine.shared.mediaNumber += 1 } } }
            h.onPrinted = { b in Task { @MainActor in PrintCentre.shared.print(b) } }
            h.setFastTape(s.fastTape)
            host = h
            isOn = true
            paused = false
            stopReason = nil
            applyVolume()
            renderer?.host = h
            InputCenter.shared.attach(h)
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in MainActor.assumeIsolated { Machine.shared.tick() } }
            AppAgent.shared.start()
            return h
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    /// The window's closed: remembers where the game was, and switches off.
    func switchOff() {
        guard let h = host else { return }
        saveResume()
        if recording != nil { toggleRecording() }
        h.shutDown()
        timer?.invalidate()
        host = nil
        renderer?.host = nil
        InputCenter.shared.attach(nil)
        (isOn, program, tape, discs, stopReason, notice, lights) = (false, nil, nil, [nil, nil], nil, nil, [])
    }

    func optionsChanged() {
        let o = AppSettings.shared.options
        host?.send { _ = try? $0.command("options", o) }
        host?.setFastTape(AppSettings.shared.fastTape)
        InputCenter.shared.update()
    }
    /// Different hardware: it starts again.
    func hardwareChanged() {
        guard let h = host else { return }
        let m = AppSettings.shared.machine
        self.do { _ = try h.ask { try $0.command("set_machine", m) } }
        program = nil
        resume()
        debugger.changed()
    }
    func applyVolume() {
        let s = AppSettings.shared
        host?.audio.setVolume(s.muted ? 0 : Float(s.volume))
    }

    private func tick() {
        guard let p = host?.published else { return }
        let l = paused ? [] : p.lights.subtracting([.loadingTape, .discMotor])
        if lights != l { lights = l }
        if hurrying != (p.hurrying && !paused) { hurrying = p.hurrying && !paused }
        let v = paused ? 0 : (p.speed * 20).rounded() / 20
        if speed != v { speed = v }
    }

    private func `do`(_ body: () throws -> Void) {
        do { try body() } catch { self.error = error.localizedDescription }
    }

    func say(_ s: String) {
        notice = s
        Task { try? await Task.sleep(for: .seconds(1.8)); if notice == s { notice = nil } }
    }

    // MARK: Tapes, discs and programs

    /// Opens a file, as a double-click or a drop does.
    func open(_ u: URL, resume: Bool = false) {
        Windows.open(.console)
        self.do {
            if u.pathExtension.lowercased() == Self.stateType { try loadState(u); return }
            _ = try start(u)
            if resume, let r = resumeURL, FileManager.default.fileExists(atPath: r.path) { try loadState(r); say("Picked up where you left off") }
        }
    }

    /// Assembles it, and stops at its first instruction.
    func debug(_ u: URL) {
        Windows.open(.console)
        self.do { _ = try start(u, more: ["stopAtStart": true]) }
        Windows.open(.debugger)
    }

    /// Discs that can't be written where they are have a copy that can.
    private func workingFile(_ u: URL) -> URL {
        let e = u.pathExtension.lowercased()
        let kept = Self.discTypes.contains(e) && FileManager.default.isWritableFile(atPath: u.path) && !u.path.hasPrefix(Bundle.main.bundlePath)
        return kept ? u : AppSettings.folder("Discs").appendingPathComponent(u.deletingPathExtension().lastPathComponent + ".dsk")
    }

    /// Puts a file in and (unless told not to) starts it. Says what it was.
    @discardableResult
    func start(_ u: URL, run: Bool = true, drive: Int = 0, more: [String: Any] = [:]) throws -> Any {
        let e = u.pathExtension.lowercased()
        guard e != Self.stateType else { try loadState(u); return ["kind": "state", "name": u.lastPathComponent] }
        if run { saveResume() }
        guard let h = switchOn() else { throw CPCError(error ?? "The CPC couldn’t start.") }
        let file = workingFile(u)
        let from = file != u && FileManager.default.fileExists(atPath: file.path) ? file : u
        let locked = from == u && !FileManager.default.isReadableFile(atPath: u.path)
        if locked { throw CPCError("“\(u.lastPathComponent)” can’t be read.") }
        let a = more.merging(["path": from.path, "start": run, "drive": drive]) { x, _ in x }
        let r = try h.ask { s -> [String: Any] in
            let r = try s.command("open", a) as? [String: Any] ?? [:]
            if r["kind"] as? String == "disc" { h.setDiscFile(drive, file) }
            return r
        }
        switch r["kind"] as? String {
        case "tape": tape = Media(url: u, file: u)
        case "disc":
            discs[drive] = Media(url: u, file: file)
            // The first time a disc's used, it's kept as it was, in case what's written to it is regretted.
            if file == u {
                let b = AppSettings.folder("Original Discs").appendingPathComponent(u.lastPathComponent)
                if !FileManager.default.fileExists(atPath: b.path) { try? FileManager.default.copyItem(at: u, to: b) }
            }
            if !AppSettings.shared.discDrive { AppSettings.shared.discDrive = true }
        default: break
        }
        if run {
            program = u
            GameLibrary.shared.played(u, kind: r["kind"] as? String ?? "")
            self.resume()
        }
        AppSettings.shared.remember(u)
        NSDocumentController.shared.noteNewRecentDocumentURL(u)
        mediaNumber += 1
        debugger.changed()
        return r
    }

    /// Puts something in without starting it, for the next side or the save disc.
    func insert(_ u: URL, drive: Int = 0) {
        Windows.open(.console)
        self.do { _ = try start(u, run: false, drive: drive); say("Put in \(GameLibrary.shared.title(for: u))") }
    }

    private func choose(_ types: [String], _ message: String) -> URL? {
        let p = NSOpenPanel()
        p.allowedContentTypes = types.compactMap { UTType(filenameExtension: $0) }
        p.message = message
        return p.runModal() == .OK ? p.url : nil
    }
    func openFile() { if let u = choose(Self.mediaTypes + [Self.stateType], "Choose a tape, disc, snapshot or program") { open(u) } }
    func insertTape() { if let u = choose(Self.tapeTypes + ["zip"], "Choose the tape to put in") { insert(u) } }
    func insertDisc(_ drive: Int) { if let u = choose(Self.discTypes + ["zip"], "Choose the disc for drive \(drive == 0 ? "A" : "B")") { insert(u, drive: drive) } }

    /// The other sides of a game that has several, beside this one.
    func otherSides(_ m: Media?) -> [URL] {
        guard let u = m?.url else { return [] }
        let name = { (u: URL) in u.deletingPathExtension().lastPathComponent.replacingOccurrences(of: #"(side|tape|part|disc|disk) ?([a-d]|\d)\b"#, with: "#", options: [.regularExpression, .caseInsensitive]) }
        guard name(u).contains("#") else { return [] }
        let l = (try? FileManager.default.contentsOfDirectory(at: u.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? []
        return l.filter { $0.pathExtension.lowercased() == u.pathExtension.lowercased() && name($0) == name(u) }.sorted { $0.path < $1.path }
    }

    /// Works the tape deck: play, stop, rewind, seek…
    func deck(_ what: String, _ a: [String: Any] = [:]) {
        guard let h = switchOn() else { return }
        self.do {
            _ = try h.ask { try $0.command("tape", a.merging(["do": what]) { x, _ in x }) }
            if what == "eject" || what == "record" { tape = nil }
            mediaNumber += 1
        }
    }
    /// What's been recorded becomes a tape in a file.
    func saveRecording() {
        let p = NSSavePanel()
        p.allowedContentTypes = [UTType(filenameExtension: "cdt")].compactMap(\.self)
        p.nameFieldStringValue = "My Tape.cdt"
        guard p.runModal() == .OK, let u = p.url else { return }
        deck("finish", ["path": u.path])
        if error == nil { tape = Media(url: u, file: u) }
    }

    func ejectDisc(_ drive: Int) {
        guard let h = host else { return }
        self.do {
            _ = try h.ask { s in _ = try s.command("disc", ["drive": drive, "do": "eject"]); h.setDiscFile(drive, nil) }
            discs[drive] = nil
            mediaNumber += 1
        }
    }
    /// A new, formatted disc, in a file.
    func newDisc(_ drive: Int) {
        let p = NSSavePanel()
        p.allowedContentTypes = [UTType(filenameExtension: "dsk")].compactMap(\.self)
        p.nameFieldStringValue = "My Disc.dsk"
        p.message = "Where the new disc’s kept"
        guard p.runModal() == .OK, let u = p.url else { return }
        self.do { try CPC.command("new_disc", ["path": u.path]); _ = try start(u, run: false, drive: drive); say("A new disc’s in drive \(drive == 0 ? "A" : "B")") }
    }

    func reset() { host?.send { _ = try? $0.command("reset") }; program = nil; resume(); say("Reset") }
    func powerCycle() { host?.send { _ = try? $0.command("power_cycle") }; program = nil; resume(); say("Off and on again") }

    // MARK: Text

    /// Types what's on the clipboard.
    func paste() {
        guard let s = NSPasteboard.general.string(forType: .string), !s.isEmpty else { return }
        type(s)
    }
    func type(_ s: String) { host?.send { _ = try? $0.command("type", ["text": s]) } }
    func stopTyping() { host?.send { _ = try? $0.command("stop_typing") } }
    /// Copies the words on the screen.
    func copyText() {
        guard let h = host, let t = try? h.ask({ $0.object("screen_text")["text"] as? String ?? "" }) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(t, forType: .string)
        say("Copied the text")
    }

    // MARK: Running

    func togglePause() { if paused { resume() } else { pause() } }
    func pause() { host?.isPaused = true; paused = true; debugger.changed() }
    func resume() {
        paused = false
        stopReason = nil
        host?.isPaused = false
        debugger.changed()
    }
    func toggleSpeed() { fullSpeed.toggle(); host?.isUnlimited = fullSpeed }
    /// Debuggers attached from outside, which show where it stopped themselves.
    @ObservationIgnored var debuggers = 0
    private func stopped(_ r: [String: Any], byAgent: Bool) {
        paused = true
        stopReason = r["text"] as? String ?? "Stopped"
        stopNumber += 1
        debugger.changed(follow: true)
        if r["kind"] as? String == "breakpoint", !byAgent, debuggers == 0 { Windows.open(.debugger) }
    }
    /// It was stopped or set going by someone else (an agent).
    func sync() {
        paused = host?.isPaused ?? false
        if !paused { stopReason = nil }
        mediaNumber += 1
        debugger.changed(follow: paused)
    }

    func background(_ away: Bool) {
        guard AppSettings.shared.pauseInBackground, isOn else { return }
        if away, !paused { pausedByBackground = true; pause() } else if !away, pausedByBackground { pausedByBackground = false; resume() }
    }

    func rewind(_ seconds: Double) {
        guard let h = host else { return }
        self.do { _ = try h.ask { try $0.command("rewind", ["seconds": seconds]) }; say("Back \(Int(seconds)) second\(seconds == 1 ? "" : "s")"); debugger.changed(follow: true) }
    }

    // MARK: States

    private static func key(_ u: URL?) -> String { u?.deletingPathExtension().lastPathComponent ?? "BASIC" }
    private func stateFolder(_ key: String) -> URL { AppSettings.folder("States/\(key)") }
    private var resumeURL: URL? { program.map { Self.resumeURL($0) } }
    private static func resumeURL(_ u: URL) -> URL { AppSettings.folder.appendingPathComponent("States/\(key(u))/Resume.\(stateType)") }
    func hasResume(_ u: URL) -> Bool { FileManager.default.fileExists(atPath: Self.resumeURL(u).path) }

    private func saveResume() {
        guard let h = host, let p = program, h.published.now > UInt64(CPC.hz * 15) else { return }
        _ = stateFolder(Self.key(p))
        try? saveState(Self.resumeURL(p))
        _ = h
    }

    private func saveState(_ u: URL) throws {
        guard let h = host else { return }
        let state = try h.ask { $0.saveState() }
        let info: [String: Any] = ["program": program?.path ?? "", "tape": tape?.url.path ?? "", "discs": discs.map { $0?.url.path ?? "" }, "title": title, "date": Date().timeIntervalSince1970,
                                   "picture": h.published.picture.television?.png?.base64EncodedString() ?? "", "state": state.count]
        // A line of JSON about it, then the state.
        var d = try JSONSerialization.data(withJSONObject: info)
        d.append(0x0A)
        d.append(try (state as NSData).compressed(using: .lz4) as Data)
        try d.write(to: u, options: .atomic)
    }

    private func loadState(_ u: URL) throws {
        var d = try Data(contentsOf: u)
        guard d.first == UInt8(ascii: "{"), let nl = d.firstIndex(of: 0x0A) else { throw CPCError("That isn’t a MacCPC state.") }
        let info = try JSONSerialization.jsonObject(with: d[..<nl]) as? [String: Any] ?? [:]
        d = try (Data(d[(nl + 1)...]) as NSData).decompressed(using: .lz4) as Data
        guard let h = switchOn() else { return }
        // What was in it, if that isn't in now.
        let put = { [self] (p: String?, now: URL?, drive: Int) throws in
            guard let p, !p.isEmpty, p != now?.path else { return }
            guard FileManager.default.fileExists(atPath: p) else { throw CPCError("This state needs “\((p as NSString).lastPathComponent)”, which isn’t where it was.") }
            _ = try start(URL(fileURLWithPath: p), run: false, drive: drive)
        }
        try put(info["tape"] as? String, tape?.url, 0)
        for (i, p) in (info["discs"] as? [String] ?? []).prefix(2).enumerated() { try put(p, discs[i]?.url, i) }
        let state = d
        try h.ask { try $0.loadState(state) }
        if let p = info["program"] as? String { program = p.isEmpty ? nil : URL(fileURLWithPath: p) }
        mediaNumber += 1
        debugger.changed(follow: true)
    }

    func quickURL(_ slot: Int) -> URL { stateFolder(Self.key(program)).appendingPathComponent("Quick \(slot).\(Self.stateType)") }
    func quickSave(_ slot: Int = 1) { self.do { try saveState(quickURL(slot)); say("Saved\(slot > 1 ? " in slot \(slot)" : "")") } }
    func quickLoad(_ slot: Int = 1) {
        guard FileManager.default.fileExists(atPath: quickURL(slot).path) else { return say("Nothing’s been saved\(slot > 1 ? " in slot \(slot)" : "") yet") }
        self.do { try loadState(quickURL(slot)); say("Loaded") }
    }
    /// As a state, or as a snapshot other emulators can read.
    func saveStateAs(snapshot: Bool = false) {
        guard let h = host else { return }
        let p = NSSavePanel()
        let e = snapshot ? Self.snapshotType : Self.stateType
        p.allowedContentTypes = [UTType(filenameExtension: e)].compactMap(\.self)
        p.nameFieldStringValue = "\(title).\(e)"
        guard p.runModal() == .OK, let u = p.url else { return }
        self.do { if snapshot { _ = try h.ask { try $0.command("save_snapshot", ["path": u.path]) } } else { try saveState(u) } }
    }
    func loadStateFrom() { if let u = choose([Self.stateType, Self.snapshotType], "Choose a state or snapshot") { open(u) } }

    // MARK: Pictures and movies

    private func newFile(_ kind: String, _ ext: String) -> URL {
        let f = Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.omitted)).replacingOccurrences(of: "T", with: " at ")
        let folder = AppSettings.isSelfTest ? AppSettings.folder : URL.picturesDirectory.appendingPathComponent("MacCPC")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("\(title.replacingOccurrences(of: "/", with: "-")) \(kind) \(f).\(ext)")
    }
    func screenshot() {
        guard let png = host?.published.picture.television?.png else { return }
        let u = newFile("Screenshot", "png")
        self.do { try png.write(to: u); say("Saved to Pictures ▸ MacCPC") }
    }
    func copyScreenshot() {
        guard let i = host?.published.picture.television else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([NSImage(cgImage: i, size: .zero)])
        say("Copied")
    }
    func toggleRecording() {
        if let r = recorder {
            host?.setRecorder(nil)
            (recorder, recording) = (nil, nil)
            Task { do { try await r.finish(); say("Saved to Pictures ▸ MacCPC") } catch { self.error = error.localizedDescription } }
        } else {
            self.do {
                let r = try VideoRecorder(url: newFile("Movie", "mp4"))
                (recorder, recording) = (r, r.url)
                host?.setRecorder(r)
            }
        }
    }
}

/// The app's windows, opened from anywhere.
@MainActor
enum Windows {
    enum ID: String, CaseIterable {
        case welcome, console, library, tape, disc, hardware, printer, basic, debugger, graphics, agentSetup = "mcp-setup", agentLog = "mcp-log", whatsNew = "whats-new"
    }
    static var action: OpenWindowAction?
    static var dismiss: DismissWindowAction?
    static func adopt(_ open: OpenWindowAction, _ dismiss: DismissWindowAction) {
        let first = action == nil
        (action, self.dismiss) = (open, dismiss)
        if first { Task { AppDelegate.ready() } }
    }
    static func open(_ id: ID) {
        action?(id: id.rawValue)
        NSApp.activate()
    }
}
