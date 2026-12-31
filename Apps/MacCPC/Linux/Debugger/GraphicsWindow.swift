import CPCKit
import CGtk
import Foundation

/// Memory as pictures: find the sprites, fonts and screens in a game.
@MainActor
final class GraphicsWindow {
    enum Layout: String, CaseIterable { case rows = "Line by line", screen = "Like the screen" }
    private var m: Machine { .shared }
    private var address: UInt32 = 0xC000, mode = 1, across = 80, down = 200, layout = Layout.screen, masked = false
    private var image: CGImage?
    private var over: String? { didSet { if over != oldValue { under.text = over ?? "—" } } }
    private var settling = false

    private let picture = DotView(), under = Label("—", style: "numeric")
    private lazy var field = EntryRow("Address", text: "&C000")
    private lazy var modeRow = ComboRow("Mode", items: ["0: 16 colours", "1: 4 colours", "2: 2 colours"], selected: 1) { [unowned self] in if !settling { mode = $0 } }
    private lazy var layoutRow = ComboRow("Laid out", items: Layout.allCases.map(\.rawValue), selected: 1) { [unowned self] in if !settling { layout = Layout.allCases[$0]; maskRow.isEnabled = layout == .rows } }
    private lazy var acrossRow = SpinRow("Bytes across", value: 80, range: 1...128) { [unowned self] in if !settling { across = Int($0) } }
    private lazy var downRow = SpinRow("Lines", value: 200, range: 8...512, step: 8) { [unowned self] in if !settling { down = Int($0) } }
    private lazy var maskRow = SwitchRow("Every other byte’s a mask") { [unowned self] in masked = $0 }

    /// Pixels in a byte, and how wide each is against the narrowest.
    private var perByte: Int { [2, 4, 8][min(mode, 2)] }
    private var wide: Int { 8 / perByte }

    static func make() -> Window {
        let g = GraphicsWindow(), w = g.window()
        w.keep(g)
        return w
    }

    private func window() -> Window {
        picture.shape = 0.5
        picture.zoom = 2
        picture.area.accessibleLabel("Memory as a picture").align(horizontal: GTK_ALIGN_START, vertical: GTK_ALIGN_START).margin(16)
        let motion = MotionController()
        motion.onMotion { [unowned self] x, y in
            over = picture.dot(x, y).flatMap { $0.x / 8 < across && $0.y < down ? "&" + hex4(place($0.x / 8, $0.y)) : nil }
        }
        motion.onLeave { [unowned self] in over = nil }
        picture.area.add(motion)
        picture.area.onClick { [unowned self] _, x, y in if let d = picture.dot(x, y) { Clipboard.setText("&" + hex4(place(d.x / 8, d.y))) } }

        adw_entry_row_set_show_apply_button(cast(field.widget), 1)
        field.object.on("apply") { [unowned self] in go() }
        field.object.on("entry-activated") { [unowned self] in go() }
        maskRow.isEnabled = false
        let page = { [unowned self] in across * (layout == .screen ? 8 : down) }
        let zoom = Scale(value: 2, range: 1...8, step: 0.25) { [unowned self] in picture.zoom = $0 }.drawValue(false).expand(horizontal: true).accessibleLabel("Zoom")
        let settings = PreferencesPage {
            PreferencesGroup {
                field
                ActionRow("A page").suffix(Box(.horizontal, spacing: 6) {
                    Button("The Screen") { [unowned self] in screen() }
                    Button(icon: "go-previous-symbolic") { [unowned self] in move(-page()) }.tooltip("Back a page")
                    Button(icon: "go-next-symbolic") { [unowned self] in move(page()) }.tooltip("On a page")
                }.align(vertical: GTK_ALIGN_CENTER))
                ActionRow("By a byte").suffix(Box(.horizontal, spacing: 6) {
                    Button(icon: "list-remove-symbolic") { [unowned self] in move(-1) }.tooltip("Back a byte")
                    Button(icon: "list-add-symbolic") { [unowned self] in move(1) }.tooltip("On a byte")
                }.align(vertical: GTK_ALIGN_CENTER))
            }
            PreferencesGroup { modeRow; layoutRow; acrossRow; downRow; maskRow }
            PreferencesGroup { ActionRow("Zoom").suffix(zoom.size(width: 170)); ActionRow("Under the pointer").suffix(under) }
        }.size(width: 350)
        let split = Paned(.horizontal, start: ScrolledWindow(picture.area).expand().style("dark-view"), end: settings, position: 610).resizes(start: true, end: false).expand()
        let copy = Button(icon: "edit-copy-symbolic") { [unowned self] in if let image { Platform.copy(image) } }.tooltip("Copy the picture")
        let w = toolWindow("Graphics", 960, 620, header: HeaderBar(title: WindowTitle("Graphics")).end(copy), split)
        w.minimumSize(width: 780, height: 460)
        w.track { [unowned self] in split.isEnabled = m.isOn }
        poll(split, { 100 }, { [unowned self] in asked() }) { [unowned self] i in if let i { image = i; picture.show(i) } }
        w.track { [unowned self] in _ = m.timesOn; MainLoop.after(0) { [weak self] in self?.screen() } }
        return w
    }

    private func move(_ n: Int) { address = UInt32(clamping: max(0, Int(address) + n)); field.text = "&" + hex4(address) }
    private func go() {
        let e = field.text
        Task { if let v = try? await m.host?.answer({ u32($0.object("evaluate", ["expression": e])["value"]) }) { address = v } }
    }
    private func screen() {
        Task { @MainActor in
            guard let (a, w, r, n) = try? await m.host?.answer({ s -> (UInt32, Int, Int, Int) in
                let h = s.object("hardware"), c = h["crtc"] as? JSON ?? [:], g = h["gateArray"] as? JSON ?? [:]
                return (u32(c["screen"]), c["bytesAcross"] as? Int ?? 80, c["rows"] as? Int ?? 25, g["mode"] as? Int ?? 1)
            }) else { return }
            settling = true
            (address, across, down, mode, layout) = (a, max(1, min(128, w)), min(512, max(8, r * 8)), min(n, 2), .screen)
            field.text = "&" + hex4(a)
            (modeRow.selected, layoutRow.selected, acrossRow.value, downRow.value) = (mode, 1, Double(across), Double(down))
            maskRow.isEnabled = false
            settling = false
        }
    }
    /// The address of a byte of the picture.
    private func place(_ x: Int, _ y: Int) -> UInt32 { Self.place(x, y, address, across, layout, masked) }
    private nonisolated static func place(_ x: Int, _ y: Int, _ address: UInt32, _ across: Int, _ layout: Layout, _ masked: Bool) -> UInt32 {
        switch layout {
        case .rows: address &+ UInt32((y * across + x) * (masked ? 2 : 1) + (masked ? 1 : 0))
        case .screen:
            // Eight lines 2K apart, each going round its own 2K.
            (address & ~0x3FFF) | UInt32(y & 7) << 11 | ((address & 0x7FF) &+ UInt32(y / 8 * across + x)) & 0x7FF
        }
    }

    /// What it shows now, for the emulation thread to draw.
    private func asked() -> @Sendable (CPC) throws -> CGImage? {
        let (m, a, d, p, w, address, layout, masked) = (mode, across, down, perByte, wide, address, layout, masked)
        return { s in
            let places = (0..<d).flatMap { y in (0..<a).map { Self.place($0, y, address, a, layout, masked) } }
            guard let low = places.min(), let high = places.max(), high - low < 1 << 20 else { return nil }
            let b = s.peek(low, Int(high - low) + 1)
            let g = s.object("hardware")["gateArray"] as? JSON ?? [:]
            let inks = (g["inks"] as? [JSON] ?? []).map { k -> UInt32 in let c = u32(k["rgb"]); return 0xFF00_0000 | (c & 0xFF) << 16 | c & 0xFF00 | c >> 16 & 0xFF }
            guard inks.count == 16 else { return nil }
            var px = [UInt32](repeating: 0, count: a * 8 * d)
            for (n, at) in places.enumerated() {
                let v = Int(b[Int(at - low)])
                for x in 0..<p {
                    let bit = { (i: Int) in v >> i & 1 }
                    let pen = switch m {
                    case 0: bit(7 - x) | bit(3 - x) << 1 | bit(5 - x) << 2 | bit(1 - x) << 3
                    case 1: bit(7 - x) | bit(3 - x) << 1
                    default: bit(7 - x)
                    }
                    for k in 0..<w { px[n / a * a * 8 + n % a * 8 + x * w + k] = inks[pen] }
                }
            }
            return CGImage.pixels(px, width: a * 8, height: d)
        }
    }
}
