import CPCKit
import Foundation
import Observation

/// What Settings remembers.
@MainActor @Observable
final class AppSettings {
    static let shared = AppSettings()
    /// Self-tests keep their settings (and files) apart from the user's.
    nonisolated static let selfTestFolder: URL? = ProcessInfo.processInfo.environment["MACCPC_SELFTEST"].map { URL(fileURLWithPath: $0) }
    nonisolated static var isSelfTest: Bool { selfTestFolder != nil }
    nonisolated(unsafe) static let store: UserDefaults = {
        #if os(Linux)
        guard isSelfTest else { return KeptDefaults(suiteName: nil)! }
        #else
        guard isSelfTest else { return .standard }
        #endif
        let d = UserDefaults(suiteName: "com.accidentalfish.maccpc.selftest")!
        d.removePersistentDomain(forName: "com.accidentalfish.maccpc.selftest")
        return d
    }()
    /// Application Support/MacCPC.
    nonisolated static let folder: URL = {
        let base = selfTestFolder?.appendingPathComponent("Support")
            ?? URL.applicationSupportDirectory.appendingPathComponent("MacCPC")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()
    nonisolated static func folder(_ name: String) -> URL {
        let u = folder.appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private static func get<T>(_ key: String, _ or: T) -> T { store.object(forKey: key) as? T ?? or }
    private static func set(_ key: String, _ v: Any?) { store.set(v, forKey: key) }

    // Picture and sound
    var displayStyle = DisplayStyle(rawValue: get("displayStyle", "")) ?? .crt { didSet { Self.set("displayStyle", displayStyle.rawValue) } }
    /// The GT65: the green monitor.
    var greenScreen = get("greenScreen", false) { didSet { Self.set("greenScreen", greenScreen) } }
    var volume = get("volume", 0.7) { didSet { Self.set("volume", volume) } }
    var muted = get("muted", false) { didSet { Self.set("muted", muted) } }
    var stereo = get("stereo", true) { didSet { Self.set("stereo", stereo) } }
    var tapeSound = get("tapeSound", true) { didSet { Self.set("tapeSound", tapeSound) } }

    // Running
    var fastTape = get("fastTape", true) { didSet { Self.set("fastTape", fastTape) } }
    var fastDisc = get("fastDisc", false) { didSet { Self.set("fastDisc", fastDisc) } }
    var rewindEnabled = get("rewind", true) { didSet { Self.set("rewind", rewindEnabled) } }
    var pauseInBackground = get("pauseInBackground", false) { didSet { Self.set("pauseInBackground", pauseInBackground) } }
    var servesAgents = get("servesAgents", true) { didSet { Self.set("servesAgents", servesAgents) } }
    var recent: [String] = get("recent", []) { didSet { Self.set("recent", recent) } }

    // The hardware
    /// K, beyond the 64 it came with.
    var extraMemory = get("extraMemory", 0) { didSet { Self.set("extraMemory", extraMemory) } }
    var discDrive = get("discDrive", true) { didSet { Self.set("discDrive", discDrive) } }
    var printer = get("printer", true) { didSet { Self.set("printer", printer) } }
    var crtc = get("crtc", 0) { didSet { Self.set("crtc", crtc) } }
    var maker = get("maker", "Amstrad") { didSet { Self.set("maker", maker) } }
    /// ROM files in the ROMs folder, by slot.
    var roms: [String: String] = get("roms", [:]) { didSet { Self.set("roms", roms) } }

    // The keyboard and joysticks
    var keyboardMode = KeyboardMode(rawValue: get("keyboardMode", "")) ?? .characters { didSet { Self.set("keyboardMode", keyboardMode.rawValue) } }
    /// The keyboard's joystick keys are the joystick.
    var keyboardJoystick = get("keyboardJoystick", false) { didSet { Self.set("keyboardJoystick", keyboardJoystick) } }
    var joystickKeys: [String: UInt16] = (get("joystickKeys", [String: Int]()) as [String: Int]).mapValues { UInt16($0) }.merging(JoystickKey.standard) { a, _ in a } {
        didSet { Self.set("joystickKeys", joystickKeys.mapValues { Int($0) }) }
    }
    var padDirections = PadDirections(rawValue: get("padDirections", "")) ?? .joystick { didSet { Self.set("padDirections", padDirections.rawValue) } }
    /// What a game controller's buttons press, by the CPC's names for its keys.
    var padButtons: [String: String] = get("padButtons", PadButton.standard) { didSet { Self.set("padButtons", padButtons) } }

    func remember(_ u: URL) {
        recent = Array(([u.path] + recent.filter { $0 != u.path }).prefix(12))
    }

    // MARK: ROMs

    /// In the app, or the source tree's when run with `swift run`.
    nonisolated static func resource(_ name: String) -> URL? {
        #if os(Linux)
        Files.shared(name, source: "resources/" + name)
        #else
        if let u = Bundle.main.resourceURL?.appendingPathComponent(name), FileManager.default.fileExists(atPath: u.path) { return u }
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../resources/\(name)").standardized
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
        #endif
    }
    nonisolated static func makeCPC() throws -> CPC {
        guard let f = resource("roms/cpc464.rom").flatMap({ try? Data(contentsOf: $0) }) else { throw CPCError("The CPC’s ROMs are missing from the app: please reinstall MacCPC.") }
        return try CPC(firmware: f, amsdos: resource("roms/amsdos.rom").flatMap { try? Data(contentsOf: $0) })
    }

    static var romFolder: URL { folder("ROMs") }
    func addROM(_ u: URL, slot: Int) throws {
        guard try (CPC.command("rom", ["path": u.path]) as? [String: Any])?["valid"] as? Bool == true else { throw CPCError("“\(u.lastPathComponent)” isn’t a CPC ROM: they’re up to 16K.") }
        let to = Self.romFolder.appendingPathComponent(u.lastPathComponent)
        if to.standardizedFileURL != u.standardizedFileURL {
            try? FileManager.default.removeItem(at: to)
            try FileManager.default.copyItem(at: u, to: to)
        }
        roms["\(slot)"] = u.lastPathComponent
    }

    /// As the core's set_machine takes it.
    var machine: [String: Any] {
        ["extraMemory": extraMemory, "disc": discDrive, "printer": printer, "crtc": crtc, "maker": maker,
         "roms": roms.compactMap { s, f -> [String: Any]? in
            let p = Self.romFolder.appendingPathComponent(f).path
            guard let slot = Int(s), FileManager.default.fileExists(atPath: p) else { return nil }
            return ["slot": slot, "path": p]
        }]
    }
    var options: [String: Any] {
        ["tapeSound": tapeSound, "fastDisc": fastDisc, "stereo": stereo, "greenScreen": greenScreen, "rewind": rewindEnabled]
    }
}

enum DisplayStyle: String, CaseIterable, Identifiable {
    case sharp, smooth, crt
    var id: Self { self }
    var name: String {
        switch self {
        case .sharp: "Sharp Pixels"
        case .smooth: "Smooth"
        case .crt: "CRT"
        }
    }
}
