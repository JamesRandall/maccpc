import CPCKit
import CGtk
import Foundation

/// What's plugged into the CPC, and what's inside it.
@MainActor
enum HardwareWindow {
    private static var s: AppSettings { .shared }
    private static var m: Machine { .shared }
    static let makers = (try? CPC.command("makers")) as? [String] ?? ["Amstrad"]

    static func make() -> Window { toolWindow("Hardware", 580, 720, page()) }

    /// (It's a page of Preferences too.)
    static func page() -> Widget {
        let changed = { m.hardwareChanged() }
        let box = PreferencesGroup(title: "ROM Box", description: "Programs on ROM, such as assemblers and utilities, have their commands ready from the start. Slot 0 replaces BASIC; slot 7’s the disc drive’s. Any change here switches the CPC off and on again.")
        var rows: [Widget] = []
        box.track {
            let all = s.roms
            rows.forEach(box.remove)
            rows = all.keys.sorted { Int($0) ?? 0 < Int($1) ?? 0 }.map { slot in
                let f = all[slot] ?? "", name = (try? CPC.command("rom", ["path": AppSettings.romFolder.appendingPathComponent(f).path]) as? JSON)?["name"] as? String
                return ActionRow(name ?? f, subtitle: "Slot \(slot): \(f)").suffix(Button("Remove") { MainLoop.after(0) { s.roms[slot] = nil; changed() } }.align(vertical: GTK_ALIGN_CENTER))
            }
            rows.append(ButtonRow("Add a ROM…", icon: "list-add-symbolic") { choose() })
            rows.forEach(box.add)
        }
        return PreferencesPage {
            PreferencesGroup(title: "Plugged In") {
                SettingsWindow.pick("Memory", "Extra memory plugs in the back, as Dk’tronics’ did.", [(0, "64K, as it came"), (64, "128K, like a CPC 6128"), (256, "320K"), (512, "576K")], \.extraMemory, changed)
                SettingsWindow.toggle("Disc drive", "The DDI-1 interface, with AMSDOS and two 3-inch drives.", \.discDrive, changed)
                SettingsWindow.toggle("Printer", "PRINT #8 and LIST #8 come out in the Print Centre.", \.printer, changed)
            }
            PreferencesGroup { SettingsWindow.pick("Monitor", nil, [(false, "Colour (CTM644)"), (true, "Green (GT65)")], \.greenScreen) { m.optionsChanged() } }
            PreferencesGroup(title: "Inside") {
                SettingsWindow.pick("Screen controller", "They differ in small ways that some demos can tell.", [(0, "Type 0 (HD6845S)"), (1, "Type 1 (UM6845R)"), (2, "Type 2 (MC6845)")], \.crtc, changed)
                SettingsWindow.pick("Sold as", "A link inside chose the name it starts up with.", makers.map { ($0, $0) }, \.maker, changed)
            }
            box
        }
    }
    private static func choose() {
        Platform.choose([], "Choose a ROM: a file of up to 16K") { u in
            // The first slot that's free: a 464 looks in 1 to 7.
            guard let slot = ([1, 2, 3, 4, 5, 6] + Array(8..<16)).first(where: { s.roms["\($0)"] == nil }) else { return Ask.tell("Hardware", "The ROM box is full.") }
            do { try s.addROM(u, slot: slot); m.hardwareChanged() } catch { Ask.tell("Hardware", error.localizedDescription) }
        }
    }
}
