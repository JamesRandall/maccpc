import CPCKit
import GameController
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("Picture & Sound", systemImage: "tv") { PictureSettings() }
            Tab("Keyboard", systemImage: "keyboard") { KeyboardSettings() }
            Tab("Controllers", systemImage: "gamecontroller") { ControllerSettings() }
            Tab("Hardware", systemImage: "memorychip") { HardwareView() }
        }
        .frame(width: 580)
    }
}

struct GeneralSettings: View {
    @State private var s = AppSettings.shared
    @AppStorage(LaunchScreen.key, store: AppSettings.store) private var launch = LaunchScreen.preference
    var body: some View {
        Form {
            Picker("When MacCPC opens, show", selection: $launch) { ForEach(LaunchScreen.allCases) { Text($0.title).tag($0) } }
            Section("Loading") {
                Toggle(isOn: $s.fastTape) { Text("Load tapes at full speed"); Text("In seconds. Turn it off for the five minutes of stripes, as it was.") }.onChange(of: s.fastTape) { Machine.shared.optionsChanged() }
                Toggle(isOn: $s.fastDisc) { Text("Fast discs"); Text("The drive doesn’t wait for the disc to come round. A few protected discs mind.") }.onChange(of: s.fastDisc) { Machine.shared.optionsChanged() }
            }
            Section("Running") {
                Toggle(isOn: $s.rewindEnabled) { Text("Rewind"); Text("Keeps the last minute, to go back to and for the debugger’s backwards steps.") }.onChange(of: s.rewindEnabled) { Machine.shared.optionsChanged() }
                Toggle("Pause when MacCPC’s in the background", isOn: $s.pauseInBackground)
            }
            Section("AI Agents") {
                Toggle(isOn: $s.servesAgents) { Text("Let agents attach"); Text("Programs on this Mac, run by you, can work the CPC with MCP. Changes when MacCPC next opens.") }
            }
            Section {
                LabeledContent { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([AppSettings.folder("Original Discs")]) } } label: { Text("Original discs"); Text("What’s saved to a disc goes into its file. A copy’s kept here of how each was at first.") }
            }
        }.formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
    }
}

struct PictureSettings: View {
    @State private var s = AppSettings.shared
    var body: some View {
        Form {
            Section("Picture") {
                Picker("Style", selection: $s.displayStyle) { ForEach(DisplayStyle.allCases) { Text($0.name).tag($0) } }.pickerStyle(.segmented)
                Toggle(isOn: $s.greenScreen) { Text("Green monitor"); Text("The GT65, in 27 shades.") }.onChange(of: s.greenScreen) { Machine.shared.optionsChanged() }
            }
            Section("Sound") {
                Slider(value: $s.volume, in: 0...1) { Text("Volume") } minimumValueLabel: { Image(systemName: "speaker") } maximumValueLabel: { Image(systemName: "speaker.wave.3") }
                    .onChange(of: s.volume) { Machine.shared.applyVolume() }
                Toggle("Mute", isOn: $s.muted).onChange(of: s.muted) { Machine.shared.applyVolume() }
                Toggle(isOn: $s.stereo) { Text("Stereo"); Text("As from the socket on the back: the first channel on the left, the third on the right. Otherwise it’s the little speaker’s mono.") }.onChange(of: s.stereo) { Machine.shared.optionsChanged() }
                Toggle("Hear tapes load", isOn: $s.tapeSound).onChange(of: s.tapeSound) { Machine.shared.optionsChanged() }
            }
        }.formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
    }
}

struct KeyboardSettings: View {
    @State private var s = AppSettings.shared
    @State private var waiting: JoystickKey?
    @State private var monitor: Any?
    var body: some View {
        Form {
            Section {
                Picker(selection: $s.keyboardMode) { ForEach(KeyboardMode.allCases) { Text($0.name).tag($0) } } label: { Text("Keys go by"); Text(s.keyboardMode == .characters ? "Type as you always do: every symbol comes out as it’s marked on your Mac." : "Best for games with keys side by side. Some symbols are elsewhere: \" is SHIFT and 2.") }
                    .onChange(of: s.keyboardMode) { InputCenter.shared.releaseKeys() }
            } footer: { Text("COPY is Option, CLR is Forward Delete, and the number pad is the function keys f0 to f9, as are F1 to F10.").foregroundStyle(.secondary) }
            Section {
                Toggle(isOn: $s.keyboardJoystick) { Text("These keys are the joystick"); Text("The joystick button in the toolbar does this too.") }.onChange(of: s.keyboardJoystick) { InputCenter.shared.releaseKeys() }
                ForEach(JoystickKey.allCases) { k in
                    LabeledContent(k.name) { Button(waiting == k ? "Press a key…" : MacKey.name(s.joystickKeys[k.rawValue] ?? 0)) { wait(k) }.frame(minWidth: 90).foregroundStyle(waiting == k ? Color.accentColor : .primary) }
                }
            } header: { HStack { Text("Joystick on the Keyboard"); Spacer(); Button("Restore Defaults") { s.joystickKeys = JoystickKey.standard } } }
        }
        .formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
        .onDisappear { stop() }
    }
    private func wait(_ k: JoystickKey) {
        stop()
        waiting = k
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { e in
            if e.type == .flagsChanged, !e.modifierFlags.contains(.option) { return e }
            if e.keyCode != 53 { s.joystickKeys[k.rawValue] = e.keyCode }
            stop()
            return nil
        }
    }
    private func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil; waiting = nil }
}

struct ControllerSettings: View {
    @State private var s = AppSettings.shared
    @State private var connected: [String] = []
    var body: some View {
        Form {
            Section {
                LabeledContent("Connected", value: connected.isEmpty ? "None" : connected.joined(separator: ", "))
                Picker("The stick and D-pad are", selection: $s.padDirections) { ForEach(PadDirections.allCases) { Text($0.name).tag($0) } }
            } footer: { Text("Any controller that works with your Mac works here. The first is the first joystick, set up below; a second is the second joystick.").foregroundStyle(.secondary) }
            Section {
                ForEach(PadButton.allCases) { b in
                    Picker(b.name, selection: Binding(get: { s.padButtons[b.rawValue] ?? "" }, set: { s.padButtons[b.rawValue] = $0 })) {
                        Text("Nothing").tag("")
                        ForEach(Keys.named, id: \.name) { k in Text(Self.label(k.name)).tag(k.name) }
                    }
                }
            } header: { HStack { Text("Buttons"); Spacer(); Button("Restore Defaults") { s.padButtons = PadButton.standard; s.padDirections = .joystick } } }
        }
        .formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
        .onAppear { list() }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidConnect)) { _ in list() }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { _ in list() }
    }
    static func label(_ n: String) -> String {
        if n.hasPrefix("joy ") { return "Joystick: " + n.dropFirst(4) }
        return ["enter": "small ENTER", "return": "ENTER", "capslock": "CAPS LOCK"][n] ?? n.uppercased()
    }
    private func list() { connected = GCController.controllers().map { $0.vendorName ?? "Controller" } }
}
