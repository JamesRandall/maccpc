import CPCKit
import CGtk
import Foundation

/// The first thing MacCPC shows (unless Preferences says otherwise): its
/// three parts, the CPC, the Game Library and the debugger, and things
/// worth trying.
@MainActor
enum WelcomeWindow {
    private static var m: Machine { .shared }
    private static func go(_ run: () -> Void) { run(); Windows.dismiss(.welcome) }
    private static func play(_ n: Int) { if let u = Included.all[n].url { m.open(u) } }

    static func make() -> Window {
        let hero = Box(.horizontal, spacing: 32) {
            Box(.vertical, spacing: 12) {
                Label("Welcome to", style: "title-2", "dim-label").xalign(0)
                Label(App.name, style: "hero").xalign(0)
                Label("The Amstrad CPC 464, on your computer. Load a tape, write some BASIC, or take the whole machine apart while it runs.", style: "title-4", "dim-label").xalign(0).wrap().maxWidthChars(48)
                KeyStripe.make().margin(top: 4)
            }.expand(horizontal: true).align(vertical: GTK_ALIGN_CENTER)
            LiveScreen.make().align(vertical: GTK_ALIGN_CENTER)
        }
        let cards = Box(.horizontal, spacing: 18) {
            card("first", "The CPC", "64K, Locomotive BASIC and a tape deck, exactly as it was, or with a disc drive and more memory. Tapes load in seconds. Rewind when it goes wrong.", Art.tape()) {
                if let g = GameLibrary.shared.recent.first { Button("Play \(g.title)") { go { m.open(g.url) } }.tooltip("The last thing you played, from the start") }
                Button("Open a Tape or Disc…") { m.openFile() }.tooltip("CDT, TZX, CSW, WAV, DSK or SNA, or a program: BAS, BIN or ASM")
                Button("Switch On") { go { Windows.open(.console) } }.style("first").tooltip("Straight to BASIC")
            }
            card("second", "Game Library", "Drag in your tapes and discs, or a whole folder of them, and they’re sorted, named and ready. With new programs to try, and a Top 25 to look out in the loft.", Art.covers()) {
                Button("Browse Games") { go { Windows.open(.library) } }.style("second")
            }
            card("third", "The Debugger", "Step forwards, or backwards, through Z80 or BASIC. Watch memory, find the sprites in it, silence a channel, patch code as it runs, and see what’s eating the frame.", Art.code()) {
                Button("Edit BASIC") { go { Windows.open(.console); Windows.open(.basic) } }
                Button("Open the Debugger") { go { Windows.open(.console); Windows.open(.debugger) } }.style("third")
            }
        }.homogeneous()
        let explore = Box(.horizontal, spacing: 12) {
            tile("network-server-symbolic", "Let an AI drive", "Connect an agent with MCP") { Windows.open(.agentSetup) }
            tile("video-display-symbolic", "Copper", "What the chips can do") { go { play(0) } }
            tile("application-x-firmware-symbolic", "More memory, more drives", "Choose what’s plugged in") { Windows.open(.hardware) }
            tile("starred-symbolic", "What’s new in \(WhatsNew.version)", "Everything in this version", new: WhatsNew.unseen) { Windows.open(.whatsNew) }
        }.homogeneous()
        let all = LaunchScreen.allCases
        let launch = DropDown(all.map(\.title), selected: all.firstIndex(of: LaunchScreen.preference) ?? 0) { AppSettings.store.set(all[$0].rawValue, forKey: LaunchScreen.key) }
        let footer = Box(.horizontal, spacing: 10) {
            Label("When \(App.name) opens, show", style: "dim-label")
            launch
            Spacer()
            Label("Menu ▸ Welcome to \(App.name) brings this back.", style: "dim-label")
        }
        let body = Box(.vertical, spacing: 24) { hero; cards; Label("Things to Try", style: "heading", "dim-label").xalign(0); explore; footer }.margin(top: 0, bottom: 22, start: 36, end: 36)
        let w = toolWindow("Welcome to \(App.name)", 1080, 960, header: HeaderBar(title: Label("")), ScrolledWindow(body, horizontal: GTK_POLICY_NEVER).expand())
        w.style("home")
        // (It's dark whatever the rest of the desktop is.)
        w.minimumSize(width: 900, height: 480)
        body.onDropFiles { u, _, _ in
            guard let f = u.first(where: Machine.canOpen) else { return false }
            go { m.open(f) }
            return true
        }
        // What's been chosen from here has gone in.
        let before = m.timesOn
        w.track { if m.timesOn != before { MainLoop.after(0) { w.close() } } }
        return w
    }

    private static func card(_ style: String, _ title: String, _ blurb: String, _ art: Widget, @WidgetList _ actions: () -> [Widget]) -> Widget {
        Box(.vertical, spacing: 12) {
            art.size(height: 132)
            Label(title, style: "title-2").xalign(0)
            Label(blurb, style: "dim-label").xalign(0).wrap().align(vertical: GTK_ALIGN_START).expand(vertical: true)
            Box(.vertical, spacing: 8, actions)
        }.style("home-card", style)
    }
    private static func tile(_ icon: String, _ title: String, _ detail: String, new: Bool = false, _ run: @escaping () -> Void) -> Widget {
        Button(child: Box(.horizontal, spacing: 12) {
            Icon(icon, size: 22)
            Box(.vertical, spacing: 2) { Label(title, style: "heading").xalign(0).ellipsize(); Label(detail, style: "caption", "dim-label").xalign(0).ellipsize() }.expand(horizontal: true)
            if new { Label("New", style: "new").align(vertical: GTK_ALIGN_CENTER) }
        }, run).style("explore")
    }
}

/// Something that moves, drawn so many times a second while it can be seen.
@MainActor
func moving(_ width: Int32, _ height: Int32, _ perSecond: Double, _ draw: @escaping @MainActor (Cairo, Double, Double, Double) -> Void) -> DrawingArea {
    let from = Date.now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600), started = CACurrentMediaTime()
    let d = DrawingArea(width: width, height: height) { c, w, h in draw(c, w, h, from + CACurrentMediaTime() - started) }
    var last = 0.0
    d.onTick { _ in
        let t = CACurrentMediaTime()
        if t - last >= 1 / perSecond - 0.004 { last = t; d.queueDraw() }
        return true
    }
    return d.canTarget(false)
}

/// The keyboard's colours: red, green and blue, among the grey.
@MainActor
enum KeyStripe {
    static func make() -> Widget {
        let keys = [("ESC", Look.red), ("CTRL", Look.green), ("COPY", Look.green), ("ENTER", Look.blue), ("F0", Look.blue)], font = "Sans Bold 9px"
        return DrawingArea(width: 254, height: 24) { c, _, h in
            for (i, (name, p)) in keys.enumerated() {
                let x = Double(i) * 52
                c.roundedRectangle(x, 0, 46, h, radius: 5)
                c.shade((0, 0), (0, h), [(Paint(min(1, p.r * 1.12), min(1, p.g * 1.12), min(1, p.b * 1.12)), 0.8), (p, 0.8)])
                c.roundedRectangle(x + 0.5, 0.5, 45, h - 1, radius: 5); c.color(1, 1, 1, 0.18); c.stroke()
                let m = c.measure(name, font: font)
                c.color(1, 1, 1); c.text(name, x: x + 23 - m.width / 2, y: h / 2 - m.height / 2, font: font)
            }
        }.align(horizontal: GTK_ALIGN_START).canTarget(false)
    }
}

/// A CPC, really running: the demo that comes with MacCPC, on a monitor.
@MainActor
enum LiveScreen {
    private final class Running { var host: EmulatorHost?, number: UInt64 = .max, image: PlatformImage? }
    static func make() -> Widget {
        let r = Running()
        let d = moving(406, 294, 50) { c, w, h, _ in
            c.roundedRectangle(0, 0, w, h, radius: 19)
            c.shade((0, 0), (0, h), [(Paint(0.3, 0.3, 0.3), 1), (Paint(0.17, 0.17, 0.17), 1)])
            if let p = r.host?.published.picture, p.number != r.number, let i = p.image { (r.number, r.image) = (p.number, PlatformImage(i)) }
            let (x, y, across, down) = (11.0, 11.0, w - 22, h - 22)
            c.save()
            c.roundedRectangle(x, y, across, down, radius: 12); c.clip()
            c.color(0, 0, 0); c.rectangle(x, y, across, down); c.fill()
            if let i = r.image { c.image(i, x: x, y: y, width: across, height: down) }
            c.color(0, 0, 0, 0.28)
            for n in stride(from: 0.0, to: down, by: 2) { c.rectangle(x, y + n, across, 0.7) }
            c.fill()
            c.restore()
            c.roundedRectangle(x + 0.5, y + 0.5, across - 1, down - 1, radius: 12); c.color(1, 1, 1, 0.12); c.stroke()
        }
        d.onMap {
            guard r.host == nil, let u = Included.all[0].url, let c = try? AppSettings.makeCPC() else { return }
            _ = try? c.command("options", ["rewind": false])
            _ = try? c.command("open", ["path": u.path])
            r.host = EmulatorHost(cpc: c, sound: false)
        }
        d.onUnmap { r.host?.shutDown(); r.host = nil }
        return d.accessibleLabel("A CPC running a demo with colour bars and a scrolling message")
    }
}

@MainActor
private enum Art {
    private static func back(_ c: Cairo, _ w: Double, _ h: Double, _ a: Paint, _ b: Paint) {
        c.roundedRectangle(0, 0, w, h, radius: 12)
        c.clip()
        c.rectangle(0, 0, w, h)
        c.shade((0, 0), (w, h), [(a, 0.42), (b, 0.08)])
    }
    /// A cassette, turning.
    static func tape() -> Widget {
        let tape = Cassette()
        (tape.title, tape.wound, tape.isIn) = ("Side One", 0.35, true)
        return moving(200, 132, 30) { c, w, h, t in
            back(c, w, h, Look.red, Paint(1, 0.6, 0.1))
            c.translate(w / 2 - 135, 15)
            tape.angle = t * 140 * .pi / 180
            tape.draw(c, 270, 170)
        }
    }
    /// Some covers, fanned out: the user's own, or the Classics'.
    static func covers() -> Widget {
        let l = GameLibrary.shared, mine = l.games.filter { l.cover($0) != nil }.prefix(5)
        let all: [Cover.What] = mine.count >= 5 ? mine.map { .of($0) } : [18, 2, 0, 1, 11].map { .of(Classic.all[$0]) }
        return DrawingArea(width: 200, height: 132) { c, w, h in
            back(c, w, h, Look.green, Paint(0.2, 0.7, 0.7))
            for i in [0, 4, 1, 3, 2] {
                let place = Double(i) - 2
                c.save()
                c.translate(w / 2 + place * 42, h / 2 + 56 + abs(place) * 7)
                cairo_rotate(c.context, place * 9 * .pi / 180)
                c.translate(-40, -100)
                c.color(0, 0, 0, 0.35); c.roundedRectangle(-2, 0, 84, 104, radius: 7); c.fill()
                c.roundedRectangle(0, 0, 80, 100, radius: 5)
                c.clip()
                Cover.draw(c, all[i], 80, 100)
                c.restore()
            }
        }.canTarget(false)
    }
    /// Code scrolling past a breakpoint.
    private static let lines = ["ld hl,&C000", "ld de,sprite", "ld b,16", "ld a,(de)", "xor (hl)", "ld (hl),a", "inc de", "call SCR_NEXT_LINE", "djnz draw", "ld bc,&7F10", "out (c),c", "ret"]
    static func code() -> Widget {
        moving(200, 132, 4) { c, w, h, t in
            back(c, w, h, Look.blue, Paint(0.2, 0.7, 0.7))
            for row in 0..<7 {
                let i = (Int(t / 0.8) + row) % lines.count, y = h / 2 + (Double(row) - 3.5) * 18, font = "Monospace 12px"
                if row == 3 { c.paint(Look.blue); c.rectangle(0, y, w, 18); c.fill() }
                if i == 5 { c.color(1, 0.25, 0.25); c.circle(16, y + 9, radius: 4); c.fill() }
                c.color(1, 1, 1, 0.35); c.text(String(format: "%04X", 0x4000 + i * 3), x: 28, y: y + 1, font: font)
                if row == 3 { c.color(1, 1, 1) } else { c.color(1, 1, 1, 0.85) }
                c.text(lines[i], x: 72, y: y + 1, font: font)
            }
        }
    }
}
