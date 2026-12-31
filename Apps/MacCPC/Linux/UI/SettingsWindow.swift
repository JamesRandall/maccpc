import CPCKit
import CGtk
import Foundation

@MainActor
enum SettingsWindow {
    private static var s: AppSettings { .shared }
    private static var m: Machine { .shared }
    private(set) static var open: Dialog?

    static func show() {
        if open != nil { return }
        let pages = ViewStack().add(general(), name: "general", title: "General", icon: "preferences-system-symbolic").add(picture(), name: "picture", title: "Picture & Sound", icon: "video-display-symbolic")
            .add(keyboard(), name: "keyboard", title: "Keyboard", icon: "input-keyboard-symbolic").add(controllers(), name: "controllers", title: "Controllers", icon: "input-gaming-symbolic")
            .add(HardwareWindow.page(), name: "hardware", title: "Hardware", icon: "application-x-firmware-symbolic")
        self.pages = pages
        let d = Dialog(title: "Preferences", content: ToolbarView(content: pages).top(HeaderBar(title: pages.switcher(narrow: true))), width: 980, height: 640)
        open = d
        d.onClosed { open = nil }
        // (In a window that's too narrow for its tabs, it has one of its own.)
        d.present(over: Ask.parent.flatMap { $0.width >= 1000 ? $0 : nil })
    }
    /// For the self-test, which looks at each.
    private(set) static var pages: ViewStack?
    static let names = ["general", "picture", "keyboard", "controllers", "hardware"]

    /// A switch for a setting, that follows it wherever it's changed.
    static func toggle(_ title: String, _ about: String? = nil, _ path: ReferenceWritableKeyPath<AppSettings, Bool>, _ then: @escaping () -> Void = {}) -> SwitchRow {
        let r = SwitchRow(title, subtitle: about, isOn: s[keyPath: path]) { if s[keyPath: path] != $0 { s[keyPath: path] = $0; then() } }
        r.track { r.isOn = s[keyPath: path] }
        return r
    }
    /// What's chosen, said in full: it's the words under the title that wrap to make room.
    private static func whole(_ r: ComboRow) {
        let one = """
            <interface><template class="GtkListItem"><property name="child"><object class="GtkLabel"><property name="xalign">1</property>
            <binding name="label"><lookup name="string" type="GtkStringObject"><lookup name="item">GtkListItem</lookup></lookup></binding>
            </object></property></template></interface>
            """
        let bytes = one.withCString { g_bytes_new($0, gsize(strlen($0))) }, factory = gtk_builder_list_item_factory_new_from_bytes(nil, bytes)
        adw_combo_row_set_factory(cast(r.widget), factory)
        g_object_unref(gpointer(factory))
        g_bytes_unref(bytes)
    }
    static func pick<T: Equatable>(_ title: String, _ about: String? = nil, _ all: [(T, String)], _ path: ReferenceWritableKeyPath<AppSettings, T>, _ then: @escaping () -> Void = {}) -> ComboRow {
        let r = ComboRow(title, subtitle: about, items: all.map(\.1), selected: all.firstIndex { $0.0 == s[keyPath: path] } ?? 0) { if s[keyPath: path] != all[$0].0 { s[keyPath: path] = all[$0].0; then() } }
        linux_preferences_combo_row_full_labels(cast(r.widget))
        whole(r)
        r.track { r.selected = all.firstIndex { $0.0 == s[keyPath: path] } ?? 0 }
        return r
    }

    private static func general() -> Widget {
        let all = LaunchScreen.allCases
        return PreferencesPage {
            PreferencesGroup {
                ComboRow("When \(App.name) opens, show", items: all.map(\.title), selected: all.firstIndex(of: LaunchScreen.preference) ?? 0) { AppSettings.store.set(all[$0].rawValue, forKey: LaunchScreen.key) }
                Updates.row()
            }
            PreferencesGroup(title: "Loading") {
                toggle("Load tapes at full speed", "In seconds. Turn it off for the five minutes of stripes, as it was.", \.fastTape) { m.optionsChanged() }
                toggle("Fast discs", "The drive doesn’t wait for the disc to come round. A few protected discs mind.", \.fastDisc) { m.optionsChanged() }
            }
            PreferencesGroup(title: "Running") {
                toggle("Rewind", "Keeps the last minute, to go back to and for the debugger’s backwards steps.", \.rewindEnabled) { m.optionsChanged() }
                toggle("Pause when \(App.name)’s in the background", nil, \.pauseInBackground)
            }
            PreferencesGroup(title: "AI Agents") {
                toggle("Let agents attach", "Programs on this computer, run by you, can work the CPC with MCP. Changes when \(App.name) next opens.", \.servesAgents)
            }
            PreferencesGroup {
                ActionRow("Original discs", subtitle: "What’s saved to a disc goes into its file. A copy’s kept here of how each was at first.").suffix(Button("Show in Files") { Platform.reveal(AppSettings.folder("Original Discs")) }.align(vertical: GTK_ALIGN_CENTER))
            }
        }
    }

    private static func picture() -> Widget {
        let volume = Scale(value: s.volume, range: 0...1, step: 0.05) { s.volume = $0; m.applyVolume() }.drawValue(false).size(width: 240).accessibleLabel("Volume")
        return PreferencesPage {
            PreferencesGroup(title: "Picture") {
                pick("Style", nil, DisplayStyle.allCases.map { ($0, $0.name) }, \.displayStyle)
                toggle("Green monitor", "The GT65, in 27 shades.", \.greenScreen) { m.optionsChanged() }
            }
            PreferencesGroup(title: "Sound") {
                ActionRow("Volume").suffix(volume)
                toggle("Mute", nil, \.muted) { m.applyVolume() }
                toggle("Stereo", "As from the socket on the back: the first channel on the left, the third on the right. Otherwise it’s the little speaker’s mono.", \.stereo) { m.optionsChanged() }
                toggle("Hear tapes load", nil, \.tapeSound) { m.optionsChanged() }
            }
        }
    }

    private static func keyboard() -> Widget {
        let mode = pick("Keys go by", nil, KeyboardMode.allCases.map { ($0, $0.name) }, \.keyboardMode) { InputCenter.shared.releaseKeys() }
        mode.track { mode.subtitle = s.keyboardMode == .characters ? "Type as you always do: every symbol comes out as it’s marked on your computer." : "Best for games with keys side by side. Some symbols are elsewhere: \" is SHIFT and 2." }
        return PreferencesPage {
            PreferencesGroup(description: "COPY is Insert (and right Alt, if it isn’t AltGr on your keyboard), CLR is Delete, and the number pad is the function keys f0 to f9, as are F1 to F10. Ctrl is the CPC’s: \(App.name)’s own shortcuts are with left Alt.") { mode }
            PreferencesGroup(title: "Joystick on the Keyboard") {
                toggle("These keys are the joystick", "The joystick button in the toolbar does this too.", \.keyboardJoystick) { InputCenter.shared.releaseKeys() }
                for k in JoystickKey.allCases { KeyRow.make(k.name, { s.joystickKeys[k.rawValue] ?? 0 }) { s.joystickKeys[k.rawValue] = $0 } }
            }.headerSuffix(Button("Restore Defaults") { s.joystickKeys = JoystickKey.standard }.style("flat"))
        }
    }

    private static func controllers() -> Widget {
        let connected = ActionRow("Connected")
        connected.track { let n = InputCenter.shared.names; connected.subtitle = n.isEmpty ? "None" : n.joined(separator: ", ") }
        let keys = [("", "Nothing")] + Keys.named.map { ($0.name, label($0.name)) }
        return PreferencesPage {
            PreferencesGroup(description: "Any controller that works with your computer works here. The first is the first joystick, set up below; a second is the second joystick.") {
                connected
                pick("The stick and D-pad are", nil, PadDirections.allCases.map { ($0, $0.name) }, \.padDirections)
            }
            PreferencesGroup(title: "Buttons") { PadButton.allCases.map { b in
                    let r = ComboRow(b.name, items: keys.map(\.1), selected: keys.firstIndex { $0.0 == s.padButtons[b.rawValue] ?? "" } ?? 0) { if s.padButtons[b.rawValue] ?? "" != keys[$0].0 { s.padButtons[b.rawValue] = keys[$0].0 } }
                    r.track { r.selected = keys.firstIndex { $0.0 == s.padButtons[b.rawValue] ?? "" } ?? 0 }
                    return r
                } }.headerSuffix(Button("Restore Defaults") { s.padButtons = PadButton.standard; s.padDirections = .joystick }.style("flat"))
        }
    }
    private static func label(_ n: String) -> String {
        if n.hasPrefix("joy ") { return "Joystick: " + n.dropFirst(4) }
        return ["enter": "small ENTER", "return": "ENTER", "capslock": "CAPS LOCK"][n] ?? n.uppercased()
    }
}

/// Which key does something, to change.
@MainActor
enum KeyRow {
    static func make(_ name: String, _ key: @escaping () -> UInt16, _ set: @escaping (UInt16) -> Void) -> Widget {
        let b = Button().align(vertical: GTK_ALIGN_CENTER).size(width: 130)
        var waiting = false
        func label() { b.label = waiting ? "Press a key…" : MacKey.name(key()) }
        b.track { label() }
        b.onClicked { waiting = true; b.grabFocus(); label() }
        let keys = KeyController()
        keys.phase(GTK_PHASE_CAPTURE)
        keys.onPressed { _, code, _ in
            guard waiting, let k = PCKeys.macCode(code) else { return false }
            waiting = false
            // (Esc leaves it as it was. Left Alt's for shortcuts, and Shift and Ctrl are the CPC's.)
            if ![53, 54, 55, 56, 57, 58, 59, 60, 62].contains(k) { set(k) }
            label()
            return true
        }
        b.add(keys)
        let focus = FocusController()
        focus.onLeave { waiting = false; label() }
        b.add(focus)
        return ActionRow(name).suffix(b)
    }
}
