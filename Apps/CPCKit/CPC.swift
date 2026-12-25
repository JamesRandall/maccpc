import CCPC
import Foundation

public struct CPCError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct Picture: Sendable {
    public static let width = Int(CPC_WIDTH), height = Int(CPC_HEIGHT)
    /// RGBA, a byte each. Lines are twice as tall as pixels are wide.
    public var pixels = [UInt32](repeating: 0xFF00_0000, count: width * height)
    public var number: UInt64 = 0
    public init() {}
}

/// The keyboard: ten rows of eight, a bit set for a key that's down.
public struct Keys: Sendable, Equatable {
    public var rows = [UInt8](repeating: 0, count: 10)
    public init() {}
    public init(_ codes: some Sequence<UInt8>) { for c in codes { press(c) } }
    /// A key's code is its row times 16, and its bit.
    public mutating func press(_ code: UInt8) { rows[Int(code >> 4)] |= 1 << (code & 7) }
    public func union(_ o: Keys) -> Keys { var k = self; for i in 0..<10 { k.rows[i] |= o.rows[i] }; return k }

    /// Every key's name and code, as the core has them.
    public static let named: [(name: String, code: UInt8)] = ((try? CPC.command("keys")) as? [[String: Any]] ?? []).map { ($0["name"] as? String ?? "", UInt8($0["code"] as? Int ?? 0)) }
    private static let byName = Dictionary(named.map { ($0.name.lowercased(), $0.code) }, uniquingKeysWith: { a, _ in a })
    public static func code(_ name: String) -> UInt8? { byName[name.lowercased()] }

    public struct Stroke: Sendable { public let code: UInt8, shift: Bool, control: Bool }
    private static let characters: [Character: Stroke] = {
        let all = (32..<127).map { Character(UnicodeScalar($0)) } + ["£"]
        let l = (try? CPC.command("character", ["text": String(all)])) as? [Any] ?? []
        var d: [Character: Stroke] = [:]
        for (c, s) in zip(all, l) {
            guard let s = s as? [String: Any], let code = s["code"] as? Int else { continue }
            d[c] = Stroke(code: UInt8(code), shift: s["shift"] as? Bool ?? false, control: s["control"] as? Bool ?? false)
        }
        return d
    }()
    /// The keys that type a character.
    public static func stroke(_ c: Character) -> Stroke? { characters[c] }
}

public struct Lights: OptionSet, Sendable, Hashable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let tape = Lights(rawValue: 1), recording = Lights(rawValue: 2), driveA = Lights(rawValue: 4), driveB = Lights(rawValue: 8)
    public static let writing = Lights(rawValue: 16), typing = Lights(rawValue: 32), discMotor = Lights(rawValue: 64), loadingTape = Lights(rawValue: 128)
}

/// A CPC: the Rust core's session. Not thread-safe: use it from one thread at a time.
public final class CPC: @unchecked Sendable {
    public enum Stop: Int32 { case ran, frame, debugger }
    public static let hz = Double(CPC_HZ)
    public static let frameCycles = UInt64(CPC_FRAME_CYCLES)
    public static let thumbnailSize = (width: Int(CPC_THUMB_WIDTH), height: Int(CPC_THUMB_HEIGHT))

    private let s: OpaquePointer

    /// The 32K of OS and BASIC, and the disc drive's 16K.
    public init(firmware: Data, amsdos: Data?) throws {
        var error: UnsafeMutablePointer<CChar>?
        let made = firmware.withUnsafeBytes { f in (amsdos ?? Data()).withUnsafeBytes { a in
            cpc_new(f.bindMemory(to: UInt8.self).baseAddress, f.count, a.count == 0 ? nil : a.bindMemory(to: UInt8.self).baseAddress, a.count, &error)
        } }
        guard let made else { throw CPCError(Self.take(error) ?? "The CPC couldn’t start.") }
        s = made
    }

    deinit { cpc_free(s) }

    private static func take(_ p: UnsafeMutablePointer<CChar>?) -> String? {
        guard let p else { return nil }
        defer { cpc_string_free(p) }
        return String(cString: p)
    }

    public func run(cycles: UInt64) -> Stop { Stop(rawValue: cpc_run(s, cycles)) ?? .ran }
    public var now: UInt64 { cpc_now(s) }

    public func picture() -> Picture {
        var p = Picture()
        if let px = cpc_frame(s, &p.number) { p.pixels = Array(UnsafeBufferPointer(start: px, count: Picture.width * Picture.height)) }
        return p
    }

    public func takeAudio(_ buffer: inout [Int16]) -> Int {
        buffer.withUnsafeMutableBufferPointer { cpc_audio(s, $0.baseAddress!, $0.count) }
    }
    /// How loud each channel's been since last asked, 0 to 1.
    public func levels() -> [Float] {
        var l: [Float] = [0, 0, 0]
        cpc_levels(s, &l)
        return l
    }

    public func input(_ k: Keys) { cpc_keys(s, k.rows) }
    public var lights: Lights { Lights(rawValue: cpc_lights(s)) }
    public func discWrites(_ drive: Int) -> UInt64 { cpc_disc_writes(s, UInt32(drive)) }
    public var printed: UInt64 { cpc_printed(s) }
    public var screenText: String { Self.take(cpc_screen_text(s)) ?? "" }

    // MARK: Commands

    private static func command(_ s: OpaquePointer?, _ name: String, _ arguments: [String: Any]) throws -> Any {
        let json = try JSONSerialization.data(withJSONObject: arguments)
        let reply = take(cpc_command(s, name, String(decoding: json, as: UTF8.self))) ?? "{}"
        let r = try JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any] ?? [:]
        if let e = r["error"] as? String { throw CPCError(e) }
        return r["ok"] ?? NSNull()
    }

    @discardableResult
    public func command(_ name: String, _ arguments: [String: Any] = [:]) throws -> Any { try Self.command(s, name, arguments) }
    public func object(_ name: String, _ arguments: [String: Any] = [:]) -> [String: Any] {
        (try? command(name, arguments)) as? [String: Any] ?? [:]
    }
    public func list(_ name: String, _ arguments: [String: Any] = [:]) -> [[String: Any]] {
        (try? command(name, arguments)) as? [[String: Any]] ?? []
    }
    /// The few commands that don't need a machine: "look", "new_disc", "extract", "add", "rom", "keys", "character", "inks", "makers".
    @discardableResult
    public static func command(_ name: String, _ arguments: [String: Any] = [:]) throws -> Any { try command(nil, name, arguments) }

    /// 0 to FFFF is memory as the CPU sees it; from 10000 it's all the RAM, from 100000 the OS ROM, and from 104000 the upper ROMs.
    public func peek(_ address: UInt32, _ count: Int) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: count)
        cpc_peek(s, address, &b, count)
        return b
    }
    @discardableResult
    public func poke(_ address: UInt32, _ bytes: [UInt8]) -> Bool { cpc_poke(s, address, bytes, bytes.count) }

    // MARK: States

    public func saveState() -> Data {
        var n = 0
        guard let p = cpc_save_state(s, &n) else { return Data() }
        defer { cpc_bytes_free(p, n) }
        return Data(bytes: p, count: n)
    }
    public func loadState(_ d: Data) throws {
        let e = d.withUnsafeBytes { cpc_load_state(s, $0.bindMemory(to: UInt8.self).baseAddress!, $0.count) }
        if let e = Self.take(e) { throw CPCError(e) }
    }

    public func thumbnail(_ index: Int) -> (at: UInt64, pixels: [UInt32]) {
        var p = [UInt32](repeating: 0, count: Self.thumbnailSize.width * Self.thumbnailSize.height)
        return (cpc_thumbnail(s, index, &p), p)
    }
}

/// The CPC's 27 colours, by the hardware's numbers for them.
public struct Ink: Sendable, Identifiable {
    public let hardware: Int, ink: Int, name: String, rgb: UInt32
    public var id: Int { hardware }
    public static let all: [Ink] = ((try? CPC.command("inks")) as? [[String: Any]] ?? []).map {
        Ink(hardware: $0["hardware"] as? Int ?? 0, ink: $0["ink"] as? Int ?? 0, name: $0["name"] as? String ?? "", rgb: UInt32($0["rgb"] as? Int ?? 0))
    }
}
