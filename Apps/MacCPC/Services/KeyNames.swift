#if os(macOS)
import Carbon.HIToolbox
#endif
import CPCKit
import Foundation

// (The keys' own names, kVK_ and so on, are Carbon's. Linux/Services/KeyCodes.swift has the same ones.)

/// How the Mac's keys become the CPC's.
enum KeyboardMode: String, CaseIterable, Identifiable {
    /// What's typed is what the Mac's keys say, whichever keys the CPC needed for it.
    case characters
    /// Each key's the one in the same place on a CPC.
    case positions
    var id: Self { self }
    var name: String { self == .characters ? "What the \(Platform.computer)’s keys say" : "Where they are on a CPC" }
}

/// The joystick on the keyboard.
enum JoystickKey: String, CaseIterable, Identifiable {
    case up, down, left, right, fire1 = "fire 1", fire2 = "fire 2"
    var id: Self { self }
    var name: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    var code: UInt8 { Keys.code("joy \(rawValue)") ?? 0 }
    static let standard: [String: UInt16] = [
        "up": UInt16(kVK_UpArrow), "down": UInt16(kVK_DownArrow), "left": UInt16(kVK_LeftArrow), "right": UInt16(kVK_RightArrow),
        "fire 1": UInt16(kVK_Space), "fire 2": UInt16(Platform.fire2),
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
}

enum MacKey {
    /// Keys that are the same in both modes. (The number pad was the function keys, with their numbers on.)
    private static let always: [Int: String] = [
        kVK_UpArrow: "up", kVK_DownArrow: "down", kVK_LeftArrow: "left", kVK_RightArrow: "right", kVK_Return: "return", kVK_Delete: "del", kVK_ForwardDelete: "clr",
        kVK_Escape: "esc", kVK_Tab: "tab", kVK_Space: "space", kVK_ANSI_KeypadEnter: "enter",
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
    static let same = coded(always.merging(Platform.copyKeys) { a, _ in a }), positions = coded(always.merging(Platform.copyKeys) { a, _ in a }.merging(placed) { a, _ in a })
    private static func coded(_ m: [Int: String]) -> [UInt16: UInt8] {
        Dictionary(uniqueKeysWithValues: m.compactMap { k, n in Keys.code(n).map { (UInt16(k), $0) } })
    }
}
