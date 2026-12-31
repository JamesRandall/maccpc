import AppKit
import Carbon.HIToolbox
import CPCKit
import GameController

extension PadButton {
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

extension MacKey {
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
