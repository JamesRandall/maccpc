import CPCKit
import CGtk
import CSDL3
import Foundation
import Observation

/// The keyboard and the computer's game controllers (through SDL), as the
/// CPC's keyboard and its two joysticks (which it reads as keys).
@MainActor @Observable
final class InputCenter {
    static let shared = InputCenter()
    struct Modifiers: OptionSet {
        let rawValue: Int
        static let shift = Modifiers(rawValue: 1), control = Modifiers(rawValue: 2)
    }
    private struct Held { var code: UInt8; /// What SHIFT has to be, if it's not up to the user.
        var shift: Bool? }
    @ObservationIgnored private var held: [UInt16: Held] = [:]
    @ObservationIgnored private var order: [UInt16] = []
    @ObservationIgnored private var modifiers: Modifiers = []
    @ObservationIgnored private var capsTap = false
    @ObservationIgnored private weak var host: EmulatorHost?
    @ObservationIgnored private var pads: [(id: SDL_JoystickID, pad: OpaquePointer)] = []
    /// What the controllers call themselves.
    private(set) var names: [String] = []
    /// What's down, for the tests.
    @ObservationIgnored private(set) var pressed = Keys()

    @ObservationIgnored private let shift = Keys.code("shift")!
    @ObservationIgnored private let control = Keys.code("control")!
    @ObservationIgnored private let caps = Keys.code("capslock")!

    private init() {
        guard SDL.controllers else { return }
        // SDL's events, looked for often enough for a controller.
        g_timeout_add(8, { _ in MainActor.assumeIsolated { InputCenter.shared.look() }; return 1 }, nil)
    }

    private func look() {
        var e = SDL_Event(), changed = false
        while SDL_PollEvent(&e) {
            switch SDL_EventType(rawValue: e.type) {
            case SDL_EVENT_GAMEPAD_ADDED:
                if let p = SDL_OpenGamepad(e.gdevice.which) { pads.append((e.gdevice.which, p)) }
                refresh()
            case SDL_EVENT_GAMEPAD_REMOVED:
                if let i = pads.firstIndex(where: { $0.id == e.gdevice.which }) { SDL_CloseGamepad(pads.remove(at: i).pad) }
                refresh()
            case SDL_EVENT_GAMEPAD_AXIS_MOTION, SDL_EVENT_GAMEPAD_BUTTON_DOWN, SDL_EVENT_GAMEPAD_BUTTON_UP: changed = true
            default: break
            }
        }
        if changed { update() }
    }
    private func refresh() {
        names = pads.map { SDL_GetGamepadName($0.pad).map { String(cString: $0) } ?? "Controller" }
        update()
    }

    func attach(_ h: EmulatorHost?) { host = h; update() }

    // MARK: The keyboard

    /// What a key would press.
    private func translate(_ code: UInt16, _ characters: String?, _ plain: String?, _ m: Modifiers) -> Held? {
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
    func keyDown(_ code: UInt16, characters: String?, plain: String?, modifiers m: Modifiers = []) -> Bool {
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
    /// The app's own shortcuts are Alt's (left Alt's, if the right one's a key of the CPC's), and never reach the CPC.
    private static func isShortcut(_ s: GdkModifierType, rightAlt: Bool) -> Bool {
        s.rawValue & GDK_SUPER_MASK.rawValue != 0 || s.rawValue & GDK_ALT_MASK.rawValue != 0 && !rightAlt
    }
    /// A key as GTK has it. Says whether it was the CPC's.
    func press(value: UInt32, hardware: UInt32, state: GdkModifierType) -> Bool {
        guard let code = PCKeys.macCode(hardware) else { return false }
        switch Int(code) {
        case kVK_Shift, kVK_RightShift: set(.shift, true); return true
        case kVK_Control, kVK_RightControl: set(.control, true); return true
        case kVK_CapsLock:
            // (The computer's own Caps Lock does the work when characters are what matter.)
            if AppSettings.shared.keyboardMode == .positions {
                capsTap = true
                update()
                Task { try? await Task.sleep(for: .milliseconds(100)); capsTap = false; update() }
            }
            return true
        case kVK_RightOption:
            // The joystick's, or COPY; unless it's AltGr, for another symbol on a key.
            if keyDown(code, characters: nil, plain: nil) { return true }
            guard value == UInt32(GDK_KEY_Alt_R) else { return false }
            held[code] = Held(code: Keys.code("copy")!)
            update()
            return true
        case kVK_Option, kVK_Command, kVK_RightCommand: return false
        default: break
        }
        if Self.isShortcut(state, rightAlt: held[UInt16(kVK_RightOption)] != nil) { return false }
        // (Should one have come up where it wasn't heard.)
        var m: Modifiers = []
        if state.rawValue & GDK_SHIFT_MASK.rawValue != 0 { m.insert(.shift) }
        if state.rawValue & GDK_CONTROL_MASK.rawValue != 0 { m.insert(.control) }
        modifiers = m
        return keyDown(code, characters: Self.character(value), plain: PCKeys.plain(hardware), modifiers: m)
    }
    func release(hardware: UInt32) {
        guard let code = PCKeys.macCode(hardware) else { return }
        switch Int(code) {
        case kVK_Shift, kVK_RightShift: set(.shift, false)
        case kVK_Control, kVK_RightControl: set(.control, false)
        default: keyUp(code)
        }
    }
    static func character(_ value: UInt32) -> String? {
        UnicodeScalar(gdk_keyval_to_unicode(value)).flatMap { $0.value >= 32 ? String(Character($0)) : nil }
    }
    private func set(_ m: Modifiers, _ on: Bool) {
        if on { modifiers.insert(m) } else { modifiers.remove(m) }
        update()
    }
    func releaseKeys() { held.removeAll(); order.removeAll(); modifiers = []; update() }

    // MARK: All of it

    func update() {
        var k = Keys()
        for h in held.values { k.press(h.code) }
        // The last key typed has the say about SHIFT.
        let forced = order.reversed().lazy.compactMap { self.held[$0]?.shift }.first
        if forced ?? modifiers.contains(.shift) { k.press(shift) }
        if modifiers.contains(.control) { k.press(control) }
        if capsTap { k.press(caps) }
        for (i, c) in pads.prefix(2).enumerated() { read(c.pad, player: i, &k) }
        pressed = k
        host?.setInput(k)
    }

    private func axis(_ p: OpaquePointer, _ a: SDL_GamepadAxis) -> Double { Double(SDL_GetGamepadAxis(p, a)) / 32767 }
    private func read(_ p: OpaquePointer, player: Int, _ k: inout Keys) {
        let s = AppSettings.shared, x = axis(p, SDL_GAMEPAD_AXIS_LEFTX), y = axis(p, SDL_GAMEPAD_AXIS_LEFTY)
        // The second joystick shares its wires with these keys.
        let ways = player == 0 ? s.padDirections.keys : ["6", "5", "r", "t"].compactMap(Keys.code)
        let on = [SDL_GetGamepadButton(p, SDL_GAMEPAD_BUTTON_DPAD_UP) || y < -0.5, SDL_GetGamepadButton(p, SDL_GAMEPAD_BUTTON_DPAD_DOWN) || y > 0.5,
                  SDL_GetGamepadButton(p, SDL_GAMEPAD_BUTTON_DPAD_LEFT) || x < -0.5, SDL_GetGamepadButton(p, SDL_GAMEPAD_BUTTON_DPAD_RIGHT) || x > 0.5]
        for (o, w) in zip(on, ways) where o { k.press(w) }
        if player == 1 {
            if PadButton.a.isPressed(p) { k.press(Keys.code("f")!) }
            if PadButton.b.isPressed(p) { k.press(Keys.code("g")!) }
            return
        }
        for b in PadButton.allCases where b.isPressed(p) { if let n = s.padButtons[b.rawValue], let c = Keys.code(n) { k.press(c) } }
    }
}

extension PadButton {
    /// By where they are, and not what they're called.
    func isPressed(_ p: OpaquePointer) -> Bool {
        switch self {
        case .a: SDL_GetGamepadButton(p, SDL_GAMEPAD_BUTTON_SOUTH)
        case .b: SDL_GetGamepadButton(p, SDL_GAMEPAD_BUTTON_EAST)
        case .x: SDL_GetGamepadButton(p, SDL_GAMEPAD_BUTTON_WEST)
        case .y: SDL_GetGamepadButton(p, SDL_GAMEPAD_BUTTON_NORTH)
        case .leftShoulder: SDL_GetGamepadButton(p, SDL_GAMEPAD_BUTTON_LEFT_SHOULDER)
        case .rightShoulder: SDL_GetGamepadButton(p, SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER)
        case .leftTrigger: SDL_GetGamepadAxis(p, SDL_GAMEPAD_AXIS_LEFT_TRIGGER) > 8000
        case .rightTrigger: SDL_GetGamepadAxis(p, SDL_GAMEPAD_AXIS_RIGHT_TRIGGER) > 8000
        case .menu: SDL_GetGamepadButton(p, SDL_GAMEPAD_BUTTON_START)
        case .options: SDL_GetGamepadButton(p, SDL_GAMEPAD_BUTTON_BACK)
        }
    }
}

extension PCKeys {
    /// What a key types by itself.
    @MainActor static func plain(_ hardware: UInt32) -> String? {
        var v: guint = 0
        guard gdk_display_translate_key(gdk_display_get_default(), hardware, GdkModifierType(rawValue: 0), 0, &v, nil, nil, nil) != 0 else { return nil }
        return InputCenter.character(v)
    }
}
