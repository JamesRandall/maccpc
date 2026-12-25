import AppKit
import CPCKit
import SwiftUI

/// With MACCPC_SELFTEST set to a folder, the app goes through its own
/// windows, saves a picture of each there, writes results.txt, and quits.
/// Its settings and files are its own.
@MainActor
enum SelfTest {
    private static var lines: [String] = []
    private static var folder: URL { AppSettings.selfTestFolder! }

    private static func check(_ what: String, _ ok: Bool, _ detail: String = "") {
        lines.append("\(ok ? "pass" : "FAIL")  \(what)\(detail.isEmpty ? "" : "  (\(detail))")")
        try? lines.joined(separator: "\n").write(to: folder.appendingPathComponent("results.txt"), atomically: true, encoding: .utf8)
    }
    private static func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    private static func until(_ s: Double, _ f: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(s)
        while Date() < end { if f() { return true }; await wait(0.05) }
        return f()
    }
    private static func screen() -> String { (try? Machine.shared.host?.ask { $0.screenText }) ?? "" }

    private static func shoot(_ id: Windows.ID, _ name: String? = nil) {
        guard let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix(id.rawValue) == true && $0.isVisible }), let v = w.contentView?.superview ?? w.contentView,
              let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return check("window \(id.rawValue)", false) }
        v.cacheDisplay(in: v.bounds, to: r)
        // Metal's picture isn't in that, so it's drawn again where it goes.
        if id == .console, let tv = television(in: v), let i = Machine.shared.renderer?.image(width: Int(tv.bounds.width * 2), height: Int(tv.bounds.height * 2)) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
            var f = tv.convert(tv.safeAreaRect, to: v)
            if v.isFlipped { f.origin.y = v.bounds.height - f.maxY }
            NSGraphicsContext.current?.cgContext.draw(i, in: f)
            NSGraphicsContext.restoreGraphicsState()
        }
        try? r.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name ?? id.rawValue).png"))
        check("window \(name ?? id.rawValue)", true, "\(Int(w.frame.width))x\(Int(w.frame.height))")
    }
    private static func television(in v: NSView) -> ScreenMTKView? {
        v as? ScreenMTKView ?? v.subviews.lazy.compactMap { television(in: $0) }.first
    }

    /// A view that's not in a window of the app's own just now.
    private static func shoot(_ view: some View, _ name: String, _ width: Double, _ height: Double) async {
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: view.frame(width: width, height: height))
        w.orderFront(nil)
        await wait(0.6)
        if let v = w.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: r)
            try? r.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name).png"))
        }
        w.close()
    }

    static func start() {
        Task {
            await run()
            check("finished", true)
            NSApp.terminate(nil)
        }
    }

    private static func run() async {
        await wait(3)
        let m = Machine.shared
        check("opens", NSApp.windows.contains { $0.isVisible })
        shoot(.welcome)

        // BASIC, typed as a person would.
        Windows.open(.console)
        check("switched on", await until(3) { m.isOn })
        guard let h = m.host else { return }
        check("gets to BASIC", await until(5) { screen().contains("Ready") })
        check("at the right speed", await until(3) { abs(h.published.speed - 1) < 0.05 }, "\(h.published.speed)")
        let keys = InputCenter.shared
        for c in "?\"Hi*\"" { keys.keyDown(200, characters: String(c), plain: String(c)); await wait(0.07); keys.keyUp(200); await wait(0.07) }
        keys.keyDown(36, characters: "\r", plain: "\r"); await wait(0.07); keys.keyUp(36)
        check("the keyboard types", await until(2) { screen().components(separatedBy: "\n").contains { $0.trimmingCharacters(in: .whitespaces) == "Hi*" } }, screen().suffix(60).description)
        AppSettings.shared.keyboardJoystick = true
        keys.keyDown(126, characters: nil, plain: nil)
        check("the keyboard's joystick", keys.pressed == Keys([Keys.code("joy up")!]))
        keys.releaseKeys()
        AppSettings.shared.keyboardJoystick = false

        m.type("10 FOR i=1 TO 26:PEN i MOD 4:PRINT\"MacCPC \";:NEXT\n20 PRINT #8,\"Printed by a CPC\"\n30 a$=\"done\":n=42:PRINT a$\nRUN\n")
        check("types and runs a program", await until(8) { screen().contains("done") }, screen().suffix(80).description)
        check("prints", await until(2) { PrintCentre.shared.pages.text(page: 0).contains("Printed by a CPC") }, PrintCentre.shared.pages.text(page: 0))
        for w in [Windows.ID.basic, .printer] { Windows.open(w); await wait(1.2); shoot(w) }

        // A tape of its own.
        m.deck("record")
        m.type("|TAPE\nSPEED WRITE 1\nSAVE\"mine\"\n")
        _ = await until(5) { screen().contains("REC and PLAY") }
        m.type("\n")
        m.toggleSpeed()
        check("saves to tape", await until(20) { screen().components(separatedBy: "Ready").count > 6 && (try? h.ask { ($0.object("status")["tape"] as? JSON)?["recorded"] as? Double ?? 0 }) ?? 0 > 5 && !m.lights.contains(.recording) })
        m.toggleSpeed()
        let tape = folder.appendingPathComponent("My Tape.cdt")
        m.deck("finish", ["path": tape.path])
        check("no error with the tape", m.error == nil, m.error ?? "")
        m.open(tape)
        check("loads a tape", await until(20) { screen().contains("done") }, "\(h.published.now / 4_000_000) s of the CPC’s time; \(screen().suffix(60))")
        check("the library has it", GameLibrary.shared.games.contains { $0.path == tape.path && $0.kind == "tape" })
        Windows.open(.tape); await wait(1); shoot(.tape)

        // And a disc.
        let disc = folder.appendingPathComponent("My Disc.dsk")
        _ = try? CPC.command("new_disc", ["path": disc.path])
        m.insert(disc)
        m.type("|DISC\nSAVE\"ondisc\"\n")
        _ = await until(8) { h.published.lights.contains(.writing) }
        await wait(3)
        let l = (try? CPC.command("look", ["path": disc.path])) as? JSON
        check("a disc's saved to its file", (l?["files"] as? [JSON])?.contains { ($0["name"] as? String)?.hasPrefix("ONDISC") == true } == true, "\(l?["files"] ?? "") \(m.error ?? "")")
        Windows.open(.disc); await wait(1); shoot(.disc)

        // A program from the shelf.
        guard let demo = Included.all[0].url else { return check("included programs", false) }
        for p in Included.all { check("included: \(p.title)", p.url.flatMap { try? CPC.command("look", ["path": $0.path]) } != nil) }
        m.open(demo)
        await wait(4)
        check("the demo's a picture", Set(h.published.picture.pixels).count > 8, "\(Set(h.published.picture.pixels).count) colours")
        shoot(.console)
        AppSettings.shared.greenScreen = true; m.optionsChanged(); await wait(0.3); shoot(.console, "green")
        AppSettings.shared.greenScreen = false; m.optionsChanged()
        m.toggleSpeed(); await wait(1.5)
        check("full speed is faster", h.published.speed > 5, "\(h.published.speed)")
        m.toggleSpeed()

        m.pause()
        await wait(0.1)
        let at = h.published.now
        await wait(0.3)
        check("pauses", h.published.now == at)
        m.quickSave()
        check("saves a state", FileManager.default.fileExists(atPath: m.quickURL(1).path), m.error ?? "")
        m.resume(); await wait(1); m.pause()
        m.quickLoad()
        await wait(0.2)
        check("loads a state", h.published.now == at, "\(h.published.now) and \(at)")
        m.resume(); await wait(2)
        let before = h.published.now
        m.rewind(1)
        await wait(0.05)
        check("rewinds", h.published.now < before)

        m.toggleRecording()
        await wait(1.5)
        let movie = m.recording
        m.toggleRecording()
        await wait(1.5)
        let size = movie.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? Int } ?? 0
        check("records a movie", size > 10_000, "\(size) bytes")
        m.screenshot()
        check("no error so far", m.error == nil, m.error ?? "")

        m.debug(demo)
        let d = m.debugger
        check("stops at the start of a program", await until(4) { m.paused && d.lines.contains { $0.current } }, m.stopReason ?? "")
        await wait(0.5)
        check("the debugger has code and source", d.lines.count > 10 && d.lines.contains { $0.file != nil }, "\(d.lines.count) lines")
        let pc = d.pc
        d.step("into")
        check("steps", await until(2) { m.paused && d.pc != pc }, hex4(d.pc))
        await wait(0.3)
        d.goBack("back")
        check("steps back", await until(2) { d.pc == pc }, "\(hex4(d.pc)) and \(hex4(pc))")
        await wait(0.3)
        d.run("add_breakpoint", ["kind": "out", "address": "&7F00", "length": "&FF00"])
        m.resume()
        check("stops at a breakpoint", await until(3) { m.paused && d.breakpoints.first?.hits ?? 0 > 0 }, m.stopReason ?? "")
        await wait(0.3)
        shoot(.debugger)
        d.run("delete_breakpoint", ["all": true])
        await wait(0.3)
        check("no debugger errors", d.error == nil, d.error ?? "")
        m.resume()
        for w in [Windows.ID.graphics, .library, .hardware, .agentSetup, .agentLog, .whatsNew] {
            Windows.open(w)
            await wait(1.2)
            shoot(w)
        }
        await shoot(GameLibraryView(shelf: .included), "library-included", 980, 700)
        await shoot(GameLibraryView(shelf: .classics), "library-classics", 980, 700)
        await shoot(GeneralSettings(), "settings-general", 560, 560)
        await shoot(PictureSettings(), "settings-picture", 560, 560)
        await shoot(KeyboardSettings(), "settings-keyboard", 560, 560)
        await shoot(ControllerSettings(), "settings-controllers", 560, 560)
        m.open(tape)
        _ = await until(10) { screen().contains("done") }
        m.toggleSpeed(); await wait(0.5); m.toggleSpeed()
        m.switchOff()
        check("switches off", !m.isOn)
        check("resumes where it was", m.hasResume(tape))
    }
}
