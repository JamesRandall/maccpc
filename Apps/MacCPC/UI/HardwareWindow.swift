import CPCKit
import SwiftUI
import UniformTypeIdentifiers

/// What's plugged into the CPC, and what's inside it.
struct HardwareView: View {
    @State private var s = AppSettings.shared
    @State private var error: String?
    @State private var names: [String: String] = [:]
    static let makers = (try? CPC.command("makers")) as? [String] ?? ["Amstrad"]

    var body: some View {
        Form {
            Section {
                Picker(selection: change($s.extraMemory)) {
                    Text("64K, as it came").tag(0); Text("128K, like a CPC 6128").tag(64); Text("320K").tag(256); Text("576K").tag(512)
                } label: { Text("Memory"); Text("Extra memory plugs in the back, as Dk’tronics’ did.") }
                Toggle(isOn: change($s.discDrive)) { Text("Disc drive"); Text("The DDI-1 interface, with AMSDOS and two 3-inch drives.") }
                Toggle(isOn: change($s.printer)) { Text("Printer"); Text("PRINT #8 and LIST #8 come out in the Print Centre.") }
            } header: { Text("Plugged In") }
            Section {
                Picker(selection: Binding(get: { s.greenScreen }, set: { s.greenScreen = $0; Machine.shared.optionsChanged() })) { Text("Colour (CTM644)").tag(false); Text("Green (GT65)").tag(true) } label: { Text("Monitor") }
            }
            Section {
                Picker(selection: change($s.crtc)) { Text("Type 0 (HD6845S)").tag(0); Text("Type 1 (UM6845R)").tag(1); Text("Type 2 (MC6845)").tag(2) } label: { Text("Screen controller"); Text("They differ in small ways that some demos can tell.") }
                Picker(selection: change($s.maker)) { ForEach(Self.makers, id: \.self) { Text($0).tag($0) } } label: { Text("Sold as"); Text("A link inside chose the name it starts up with.") }
            } header: { Text("Inside") }
            Section {
                ForEach(s.roms.keys.sorted { Int($0)! < Int($1)! }, id: \.self) { slot in
                    LabeledContent {
                        Button("Remove", role: .destructive) { s.roms[slot] = nil; Machine.shared.hardwareChanged() }
                    } label: { Text(names[s.roms[slot] ?? ""] ?? s.roms[slot] ?? ""); Text("Slot \(slot): \(s.roms[slot] ?? "")") }
                }
                Button("Add a ROM…") { choose() }
                if let error { Text(error).foregroundStyle(.red) }
            } header: { Text("ROM Box") } footer: { Text("Programs on ROM, such as assemblers and utilities, have their commands ready from the start. Slot 0 replaces BASIC; slot 7’s the disc drive’s. Any change here switches the CPC off and on again.").foregroundStyle(.secondary) }
        }
        .formStyle(.grouped).frame(width: 540).fixedSize(horizontal: false, vertical: true)
        .task(id: s.roms) { for f in s.roms.values { names[f] = (try? CPC.command("rom", ["path": AppSettings.romFolder.appendingPathComponent(f).path]) as? JSON)?["name"] as? String } }
    }

    private func change<T>(_ b: Binding<T>) -> Binding<T> { Binding(get: { b.wrappedValue }, set: { b.wrappedValue = $0; Machine.shared.hardwareChanged() }) }
    private func choose() {
        let p = NSOpenPanel()
        p.message = "Choose a ROM: a file of up to 16K"
        guard p.runModal() == .OK, let u = p.url else { return }
        // The first slot that's free: a 464 looks in 1 to 7.
        guard let slot = ([1, 2, 3, 4, 5, 6] + Array(8..<16)).first(where: { s.roms["\($0)"] == nil }) else { return error = "The ROM box is full." }
        do { try s.addROM(u, slot: slot); error = nil; Machine.shared.hardwareChanged() } catch { self.error = error.localizedDescription }
    }
}
