import CPCKit
import SwiftUI

/// Memory as pictures: find the sprites, fonts and screens in a game.
struct GraphicsView: View {
    enum Layout: String, CaseIterable, Identifiable { case rows = "Line by line", screen = "Like the screen"; var id: Self { self } }
    @State private var machine = Machine.shared
    @State private var address: UInt32 = 0xC000
    @State private var field = "&C000"
    @State private var mode = 1
    @State private var across = 80
    @State private var down = 200
    @State private var layout = Layout.screen
    @State private var masked = false
    @State private var zoom = 2.0
    @State private var image: CGImage?
    @State private var over: String?

    /// Pixels in a byte, and how wide each is against the narrowest.
    private var perByte: Int { [2, 4, 8][min(mode, 2)] }
    private var wide: Int { 8 / perByte }

    var body: some View {
        HSplitView {
            ScrollView([.horizontal, .vertical]) {
                if let image {
                    Image(decorative: image, scale: 1).resizable().interpolation(.none)
                        .frame(width: Double(across * 8) * zoom / 2, height: Double(down) * zoom)
                        .onContinuousHover { p in
                            if case .active(let at) = p {
                                let x = Int(at.x / (4 * zoom)), y = Int(at.y / zoom)
                                over = x >= 0 && y >= 0 && x < across && y < down ? "&\(hex4(place(x, y)))" : nil
                            } else { over = nil }
                        }
                        .onTapGesture { if let over { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(over, forType: .string) } }
                        .padding(16)
                        .accessibilityLabel("Memory from \(field) as a picture")
                }
            }
            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(white: 0.12))
            Form {
                Section {
                    TextField("Address", text: $field).onSubmit { go() }
                    HStack {
                        Button("The Screen") { screen() }
                        Button("◀︎") { move(-across * (layout == .screen ? 8 : down)) }.help("Back a page")
                        Button("▶︎") { move(across * (layout == .screen ? 8 : down)) }.help("On a page")
                    }
                    HStack { Text("By a byte"); Spacer(); Button("−") { move(-1) }; Button("+") { move(1) } }
                }
                Section {
                    Picker("Mode", selection: $mode) { Text("0: 16 colours").tag(0); Text("1: 4 colours").tag(1); Text("2: 2 colours").tag(2) }
                    Picker("Laid out", selection: $layout) { ForEach(Layout.allCases) { Text($0.rawValue).tag($0) } }
                    Stepper("Bytes across: \(across)", value: $across, in: 1...128)
                    Stepper("Lines: \(down)", value: $down, in: 8...512, step: 8)
                    Toggle("Every other byte’s a mask", isOn: $masked).disabled(layout == .screen)
                }
                Section { Slider(value: $zoom, in: 1...8) { Text("Zoom") }; LabeledContent("Under the pointer", value: over ?? "—") }
            }
            .formStyle(.grouped).frame(minWidth: 260, idealWidth: 280, maxWidth: 320)
        }
        .frame(minWidth: 740, minHeight: 460)
        .navigationTitle("Graphics")
        .toolbar { Button { copy() } label: { Label("Copy", systemImage: "doc.on.doc") }.help("Copy the picture") }
        .disabled(!machine.isOn)
        .task { screen(); while !Task.isCancelled { await draw(); try? await Task.sleep(for: .milliseconds(100)) } }
    }

    private func move(_ n: Int) { address = UInt32(clamping: max(0, Int(address) + n)); field = "&" + hex4(address) }
    private func go() { let e = field; machine.host?.send { s in
        let v = u32(s.object("evaluate", ["expression": e])["value"])
        Task { @MainActor in address = v }
    } }
    private func screen() {
        machine.host?.send { s in
            let h = s.object("hardware"), c = h["crtc"] as? JSON ?? [:], g = h["gateArray"] as? JSON ?? [:]
            let (a, w, r, m) = (u32(c["screen"]), c["bytesAcross"] as? Int ?? 80, c["rows"] as? Int ?? 25, g["mode"] as? Int ?? 1)
            Task { @MainActor in address = a; field = "&" + hex4(a); across = max(1, min(128, w)); down = max(8, r * 8); mode = min(m, 2); layout = .screen }
        }
    }
    /// The address of a byte of the picture.
    private func place(_ x: Int, _ y: Int) -> UInt32 {
        switch layout {
        case .rows: address &+ UInt32((y * across + x) * (masked ? 2 : 1) + (masked ? 1 : 0))
        case .screen:
            // Eight lines 2K apart, each going round its own 2K.
            (address & ~0x3FFF) | UInt32(y & 7) << 11 | ((address & 0x7FF) &+ UInt32(y / 8 * across + x)) & 0x7FF
        }
    }

    private func draw() async {
        let (m, a, d, p, w) = (mode, across, down, perByte, wide)
        let places = (0..<d).flatMap { y in (0..<a).map { place($0, y) } }
        guard let low = places.min(), let high = places.max(), high - low < 1 << 20 else { return }
        let r = try? await machine.host?.answer { s -> CGImage? in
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
        if let i = r ?? nil { image = i }
    }
    private func copy() {
        guard let image else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([NSImage(cgImage: image, size: .zero)])
    }
}
