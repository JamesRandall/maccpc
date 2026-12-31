import CPCKit
import CGtk
import Foundation

/// What the chips are doing, at the debugger's side.
@MainActor
enum ChipsView {
    private static var d: DebuggerModel { Machine.shared.debugger }

    static func make() -> Widget {
        let inks = DrawingArea(width: 270, height: 47) { _, _, _ in }, gate = FactsView(), a = FactsView(), b = FactsView()
        var pens: [JSON] = []
        inks.setDraw { c, w, _ in
            let across = (w + 3) / 9
            for (n, k) in pens.enumerated() {
                let x = Double(n % 9) * across, y = Double(n / 9) * 25
                c.paint(Paint(Int(u32(k["rgb"]))))
                c.roundedRectangle(x, y, across - 3, 22, radius: 3)
                c.fill()
                let s = n == 16 ? "B" : "\(n)", size = c.measure(s, font: "Sans Bold 7")
                for (dx, dy, shade) in [(1.0, 0.0, 0.0), (-1, 0, 0), (0, 1, 0), (0, -1, 0), (0, 0, 1)] {
                    c.color(shade, shade, shade, shade == 0 ? 0.6 : 1)
                    c.text(s, x: x + (across - 3 - size.width) / 2 + dx, y: y + (22 - size.height) / 2 + dy, font: "Sans Bold 7")
                }
            }
        }
        inks.accessibleLabel("The inks")
        let motion = MotionController()
        motion.onMotion { x, y in
            let n = Int(y / 25) * 9 + Int(x / ((Double(inks.width) + 3) / 9))
            guard pens.indices.contains(n) else { return }
            inks.tooltip("\(n == 16 ? "The border" : "Pen \(n)"): ink \(pens[n]["ink"] as? Int ?? 0), \(pens[n]["name"] as? String ?? "")")
        }
        inks.add(motion)

        let sound = channels(), box = Box(.vertical, spacing: 16) {
            Box(.vertical, spacing: 5) { Label("Gate Array", style: "heading").xalign(0); inks; gate.box }
            a.box
            Box(.vertical, spacing: 5) { Label("Sound", style: "heading").xalign(0); Label("Click a channel to silence it.", style: "caption", "dim-label").xalign(0); sound }
            b.box
        }
        box.track {
            _ = d.hardwareNumber
            let h = d.hardware, g = part(h, "gateArray"), c = part(h, "crtc"), p = part(h, "psg"), i = part(h, "ppi"), t = part(h, "tape")
            pens = (g["inks"] as? [JSON] ?? []) + [part(g, "border")]
            inks.queueDraw()
            gate.show([Facts("", [
                ("Mode", "\(g["mode"] ?? 0)"),
                ("ROMs in", [yes(g["lowerROM"]) ? "OS" : nil, yes(g["upperROM"]) ? "upper \(g["romSelected"] ?? 0)" : nil].compactMap(\.self).joined(separator: ", ")),
                ("RAM arrangement", "\(g["ramConfiguration"] ?? 0)"),
                ("Next interrupt", yes(g["interruptWaiting"]) ? "waiting" : "in \(g["linesToInterrupt"] ?? 0) lines")])])
            let registers = (c["registers"] as? [JSON] ?? []).prefix(16).enumerated().map { n, r in ("R\(n)  \(r["name"] as? String ?? "")", "\(r["value"] ?? 0)") }
            a.show([Facts("Screen Controller", [
                ("Screen at", "&\(hex4(u32(c["screen"])))"),
                ("Shape", "\(c["bytesAcross"] ?? 0) bytes × \(c["rows"] ?? 0) rows"),
                ("Scanline", "\(c["scanline"] ?? 0)\(yes(c["vsync"]) ? ", VSYNC" : "")")] + registers)])
            let drives = (h["discs"] as? [JSON] ?? []).enumerated().map { n, v in ("Drive \(n == 0 ? "A" : "B")", yes(v["disc"]) ? "track \(v["cylinder"] ?? 0)" : "empty") }
            let tape = yes(t["tape"]) ? "\(yes(t["motor"]) ? "motor on" : "motor off"), \(Int(t["seconds"] as? Double ?? 0)) of \(Int(t["length"] as? Double ?? 0)) s" : "none"
            b.show([
                Facts("Envelope and Noise", [("Envelope", "shape \(p["envelopeShape"] ?? 0), period \(p["envelopePeriod"] ?? 0)"), ("Noise", "period \(p["noisePeriod"] ?? 0)")]),
                Facts("Ports", [("PPI", "A \(hex2(i["a"]))  B \(hex2(i["b"]))  C \(hex2(i["c"]))"), ("Keyboard row", "\(i["keyboardRow"] ?? 0)")]),
                Facts("Tape and Discs", [("Tape", tape)] + drives + [("Disc controller", h["discController"] as? String ?? "")])])
        }
        box.onMap { d.wantsHardware = true; d.refresh() }
        box.onUnmap { d.wantsHardware = false }
        return ScrolledWindow(box.margin(14), horizontal: GTK_POLICY_NEVER)
    }

    /// The sound chip's three, each a button to silence it.
    private static func channels() -> Widget {
        let row = Box(.horizontal, spacing: 8).homogeneous()
        for n in 0..<3 {
            var level = 0.0, off = false
            let meter = DrawingArea(width: 60, height: 40) { _, _, _ in }
            meter.setDraw { [unowned meter] c, w, h in
                c.foreground(of: meter, alpha: 0.1)
                c.roundedRectangle(0, 0, w, h, radius: 4)
                c.fill()
                let high = h * min(1, level)
                guard high > 0.5 else { return }
                c.paint(off ? Paint(0.5, 0.5, 0.5) : Ink.green)
                c.roundedRectangle(0, h - high, w, high, radius: min(4, high / 2))
                c.fill()
            }
            let letter = ["A", "B", "C"][n], name = Label(letter, style: "caption-heading"), note = Label("", style: "caption", "dim-label").ellipsize()
            let b = Button(child: Box(.vertical, spacing: 3) { meter; name; note }) { d.run("options", ["mutedChannels": (d.hardware["mutedChannels"] as? Int ?? 0) ^ 1 << n]) }.style("flat")
            b.track {
                _ = d.hardwareNumber
                let p = part(d.hardware, "psg"), all = p["channels"] as? [JSON] ?? [], v = all.indices.contains(n) ? all[n] : [:]
                level = Double(yes(v["envelope"]) ? p["envelopeLevel"] as? Int ?? 0 : v["volume"] as? Int ?? 0) / 15
                off = (d.hardware["mutedChannels"] as? Int ?? 0) >> n & 1 != 0
                name.setStyle("off", off)
                note.text = [yes(v["tone"]) ? "\(Int(v["hertz"] as? Double ?? 0)) Hz" : nil, yes(v["noise"]) ? "noise" : nil].compactMap(\.self).joined(separator: ", ")
                b.accessibleLabel("Channel \(letter), \(off ? "silenced" : "heard")")
                meter.queueDraw()
            }
            row.append(b)
        }
        return row
    }

    private static func part(_ h: JSON, _ k: String) -> JSON { h[k] as? JSON ?? [:] }
    private static func yes(_ v: Any?) -> Bool { v as? Bool ?? false }
    private static func hex2(_ v: Any?) -> String { String(format: "%02X", u32(v)) }
}
