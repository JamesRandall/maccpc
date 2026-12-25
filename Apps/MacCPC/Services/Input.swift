import AppKit
import Carbon.HIToolbox
import CPCKit
import GameController

/// How the Mac's keys become the CPC's.
enum KeyboardMode: String, CaseIterable, Identifiable {
    /// What's typed is what the Mac's keys say, whichever keys the CPC needed for it.
    case characters
    /// Each key's the one in the same place on a CPC.
    case positions
    var id: Self { self }
    var name: String { self == .characters ? "What the Mac’s keys say" : "Where they are on a CPC" }
}

/// The joystick on the keyboard.
enum JoystickKey: String, CaseIterable, Identifiable {
    case up, down, left, right, fire1 = "fire 1", fire2 = "fire 2"
    var id: Self { self }
    var name: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    var code: UInt8 { Keys.code("joy \(rawValue)") ?? 0 }
    static let standard: [String: UInt16] = [
        "up": UInt16(kVK_UpArrow), "down": UInt16(kVK_DownArrow), "left": UInt16(kVK_LeftArrow), "right": UInt16(kVK_RightArrow),
        "fire 1": UInt16(kVK_Space), "fire 2": UInt16(kVK_Option),
    ]
}

/// What a game controller's stick and D-pad do.
enum PadDirections: String, CaseIterable, Identifiable {
    case joystick, cursors, qaop
    var id: Self { self }
    var name: String {
        switch self {
        case .joystick: "The joystick"
        case .cursors: "The cursor keys"
        case .qaop: "Q, A, O and P"
        }
    }
    /// Up, down, left and right.
    var keys: [UInt8] {
        let n: [String] = switch self {
        case .joystick: ["joy up", "joy down", "joy left", "joy right"]
        case .cursors: ["up", "down", "left", "right"]
        case .qaop: ["q", "a", "o", "p"]
        }
        return n.compactMap(Keys.code)
    }
}

enum PadButton: String, CaseIterable, Identifiable {
    case a, b, x, y, leftShoulder, rightShoulder, leftTrigger, rightTrigger, menu, options
    var id: Self { self }
    var name: String {
        switch self {
        case .a: "A, or Cross"
        case .b: "B, or Circle"
        case .x: "X, or Square"
        case .y: "Y, or Triangle"
        case .leftShoulder: "Left shoulder"
        case .rightShoulder: "Right shoulder"
        case .leftTrigger: "Left trigger"
        case .rightTrigger: "Right trigger"
        case .menu: "Menu"
        case .options: "Options"
        }
    }
    static let standard = ["a": "joy fire 1", "b": "joy fire 2", "x": "space", "y": "return", "rightTrigger": "joy fire 1", "leftShoulder": "1", "rightShoulder": "2", "menu": "return", "options": "esc"]
    func isPressed(_ g: GCExtendedGamepad) -> Bool {
        switch self {
        case .a: g.buttonA.isPressed
        case .b: g.buttonB.isPressed
        case .x: g.buttonX.isPressed
        case .y: g.buttonY.isPressed
        case .leftShoulder: g.leftShoulder.isPressed
        case .rightShoulder: g.rightShoulder.isPressed
        case .leftTrigger: g.leftTrigger.isPressed
        case .rightTrigger: g.rightTrigger.isPressed
        case .menu: g.buttonMenu.isPressed
        case .options: g.buttonOptions?.isPressed == true
        }
    }
}

enum MacKey {
    /// Keys that are the same in both modes. (The number pad was the function keys, with their numbers on.)
    private static let always: [Int: String] = [
        kVK_UpArrow: "up", kVK_DownArrow: "down", kVK_LeftArrow: "left", kVK_RightArrow: "right", kVK_Return: "return", kVK_Delete: "del", kVK_ForwardDelete: "clr",
        kVK_Escape: "esc", kVK_Tab: "tab", kVK_Space: "space", kVK_Option: "copy", kVK_RightOption: "copy", kVK_ANSI_KeypadEnter: "enter",
        kVK_F1: "f1", kVK_F2: "f2", kVK_F3: "f3", kVK_F4: "f4", kVK_F5: "f5", kVK_F6: "f6", kVK_F7: "f7", kVK_F8: "f8", kVK_F9: "f9", kVK_F10: "f0",
        kVK_ANSI_Keypad0: "f0", kVK_ANSI_Keypad1: "f1", kVK_ANSI_Keypad2: "f2", kVK_ANSI_Keypad3: "f3", kVK_ANSI_Keypad4: "f4", kVK_ANSI_Keypad5: "f5",
        kVK_ANSI_Keypad6: "f6", kVK_ANSI_Keypad7: "f7", kVK_ANSI_Keypad8: "f8", kVK_ANSI_Keypad9: "f9", kVK_ANSI_KeypadDecimal: "f.",
    ]
    private static let placed: [Int: String] = [
        kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9", kVK_ANSI_0: "0",
        kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "^", kVK_ANSI_Q: "q", kVK_ANSI_W: "w", kVK_ANSI_E: "e", kVK_ANSI_R: "r", kVK_ANSI_T: "t", kVK_ANSI_Y: "y", kVK_ANSI_U: "u",
        kVK_ANSI_I: "i", kVK_ANSI_O: "o", kVK_ANSI_P: "p", kVK_ANSI_LeftBracket: "@", kVK_ANSI_RightBracket: "[", kVK_ANSI_A: "a", kVK_ANSI_S: "s", kVK_ANSI_D: "d",
        kVK_ANSI_F: "f", kVK_ANSI_G: "g", kVK_ANSI_H: "h", kVK_ANSI_J: "j", kVK_ANSI_K: "k", kVK_ANSI_L: "l", kVK_ANSI_Semicolon: ":", kVK_ANSI_Quote: ";",
        kVK_ANSI_Backslash: "]", kVK_ANSI_Z: "z", kVK_ANSI_X: "x", kVK_ANSI_C: "c", kVK_ANSI_V: "v", kVK_ANSI_B: "b", kVK_ANSI_N: "n", kVK_ANSI_M: "m",
        kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".", kVK_ANSI_Slash: "/", kVK_ANSI_Grave: "\\", kVK_ISO_Section: "\\",
    ]
    static let same = coded(always), positions = coded(always.merging(placed) { a, _ in a })
    private static func coded(_ m: [Int: String]) -> [UInt16: UInt8] {
        Dictionary(uniqueKeysWithValues: m.compactMap { k, n in Keys.code(n).map { (UInt16(k), $0) } })
    }

    static func name(_ code: UInt16) -> String {
        let named: [Int: String] = [
            kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_Return: "Return", kVK_Space: "Space", kVK_Tab: "Tab",
            kVK_Delete: "Delete", kVK_Escape: "Esc", kVK_Shift: "Shift", kVK_RightShift: "Right Shift", kVK_Control: "Control", kVK_Option: "Option",
            kVK_RightOption: "Right Option", kVK_ANSI_KeypadEnter: "Enter",
        ]
        if let n = named[Int(code)] { return n }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let p = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "Key \(code)" }
        let data = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data
        var dead: UInt32 = 0, n = 0, chars = [UniChar](repeating: 0, count: 4)
        data.withUnsafeBytes {
            _ = UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress!, code, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                               OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &n, &chars)
        }
        let s = String(utf16CodeUnits: chars, count: n).uppercased()
        return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Key \(code)" : s
    }
}

/// The keyboard and the Mac's game controllers, as the CPC's keyboard and
/// its two joysticks (which it reads as keys).
@MainActor
final class InputCenter {
    static let shared = InputCenter()
    private struct Held { var code: UInt8; /// What SHIFT has to be, if it's not up to the user.
        var shift: Bool? }
    private var held: [UInt16: Held] = [:]
    private var order: [UInt16] = []
    private var modifiers: NSEvent.ModifierFlags = []
    private var capsTap = false
    private weak var host: EmulatorHost?
    private(set) var controllers: [GCController] = []
    /// What's down, for the tests.
    private(set) var pressed = Keys()

    private let shift = Keys.code("shift")!, control = Keys.code("control")!, caps = Keys.code("capslock")!

    private init() {
        for n in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { _ in MainActor.assumeIsolated { InputCenter.shared.refresh() } }
        }
        refresh()
    }

    func attach(_ h: EmulatorHost?) { host = h; update() }

    private func refresh() {
        controllers = GCController.controllers().filter { $0.extendedGamepad != nil }
        for c in controllers {
            c.extendedGamepad?.valueChangedHandler = { _, _ in MainActor.assumeIsolated { InputCenter.shared.update() } }
        }
        update()
    }

    /// What a key would press.
    private func translate(_ code: UInt16, _ characters: String?, _ plain: String?, _ m: NSEvent.ModifierFlags) -> Held? {
        let s = AppSettings.shared
        if s.keyboardJoystick, let j = JoystickKey.allCases.first(where: { s.joystickKeys[$0.rawValue] == code }) { return Held(code: j.code) }
        if let k = MacKey.same[code] { return Held(code: k) }
        if s.keyboardMode == .positions { return MacKey.positions[code].map { Held(code: $0) } }
        // With CONTROL it's the key that matters, not what it types.
        if m.contains(.control) { return plain?.lowercased().first.flatMap(Keys.stroke).map { Held(code: $0.code) } }
        guard let c = characters?.first ?? plain?.first, let k = Keys.stroke(c) else { return MacKey.positions[code].map { Held(code: $0) } }
        return Held(code: k.code, shift: k.shift)
    }

    @discardableResult
    func keyDown(_ code: UInt16, characters: String?, plain: String?, modifiers m: NSEvent.ModifierFlags = []) -> Bool {
        if held[code] != nil { return true }
        guard let h = translate(code, characters, plain, m) else { return false }
        held[code] = h
        order.append(code)
        update()
        return true
    }
    func keyUp(_ code: UInt16) {
        held[code] = nil
        order.removeAll { $0 == code }
        update()
    }
    func flags(_ code: UInt16, _ m: NSEvent.ModifierFlags) {
        let was = modifiers
        modifiers = m
        switch Int(code) {
        case kVK_Option, kVK_RightOption:
            if m.contains(.option) { keyDown(code, characters: nil, plain: nil) } else { keyUp(UInt16(kVK_Option)); keyUp(UInt16(kVK_RightOption)) }
        case kVK_CapsLock:
            // (The Mac's own CAPS LOCK does the work when characters are what matter.)
            if AppSettings.shared.keyboardMode == .positions, was.contains(.capsLock) != m.contains(.capsLock) {
                capsTap = true
                Task { try? await Task.sleep(for: .milliseconds(100)); capsTap = false; update() }
            }
        default: break
        }
        update()
    }
    func releaseKeys() { held.removeAll(); order.removeAll(); modifiers = []; update() }

    func update() {
        var k = Keys()
        for h in held.values { k.press(h.code) }
        // The last key typed has the say about SHIFT.
        let forced = order.reversed().lazy.compactMap { self.held[$0]?.shift }.first
        if forced ?? modifiers.contains(.shift) { k.press(shift) }
        if modifiers.contains(.control) { k.press(control) }
        if capsTap { k.press(caps) }
        for (i, c) in controllers.prefix(2).enumerated() { if let g = c.extendedGamepad { read(g, player: i, &k) } }
        pressed = k
        host?.setInput(k)
    }

    private func read(_ g: GCExtendedGamepad, player: Int, _ k: inout Keys) {
        let s = AppSettings.shared, stick = g.leftThumbstick
        // The second joystick shares its wires with these keys.
        let ways = player == 0 ? s.padDirections.keys : ["6", "5", "r", "t"].compactMap(Keys.code)
        let on = [g.dpad.up.isPressed || stick.yAxis.value > 0.5, g.dpad.down.isPressed || stick.yAxis.value < -0.5,
                  g.dpad.left.isPressed || stick.xAxis.value < -0.5, g.dpad.right.isPressed || stick.xAxis.value > 0.5]
        for (o, w) in zip(on, ways) where o { k.press(w) }
        if player == 1 {
            if g.buttonA.isPressed { k.press(Keys.code("f")!) }
            if g.buttonB.isPressed { k.press(Keys.code("g")!) }
            return
        }
        for b in PadButton.allCases where b.isPressed(g) { if let n = s.padButtons[b.rawValue], let c = Keys.code(n) { k.press(c) } }
    }
}
