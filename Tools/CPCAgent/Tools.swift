#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import CPCKit

public protocol ToolProvider: AnyObject {
    var toolList: [[String: Any]] { get }
    func call(_ name: String, _ arguments: [String: Any]) -> [String: Any]
}

public func textResult(_ s: String) -> [String: Any] { ["content": [["type": "text", "text": s]]] }
public func errorResult(_ s: String) -> [String: Any] { ["content": [["type": "text", "text": s]], "isError": true] }
func imageResult(_ png: Data, _ text: String) -> [String: Any] {
    ["content": [["type": "image", "data": png.base64EncodedString(), "mimeType": "image/png"], ["type": "text", "text": text]]]
}

public let agentInstructions = """
MacCPC is an Amstrad CPC 464 (Z80, 64K, Locomotive BASIC 1.0) with a full debugger. Type at it with type_text, hold keys with press_keys, \
load tapes, discs, snapshots, BASIC and Z80 source with open, let it run with run, and look at it with read_screen (the text) or screenshot. \
Write whole programs with set_listing (BASIC) or open on an .asm file (machine code, with source-level debugging). \
Everything is exact and repeatable: keep and restore take instant snapshots, and rewind, step_back and reverse_continue go back in time. \
Addresses can be numbers, hex strings ("&C000", "0xC000"), symbols, or expressions ("hl + 2"); the firmware's calls are named already (TXT_OUTPUT is &BB5A). \
Memory from &10000 up is the RAM under the ROMs, then the ROMs. A stopped CPC stays stopped until continue, step or run.
"""

/// The tools agents get. Most are the core's own commands, described.
public final class CPCTools: ToolProvider {
    typealias Args = [String: Any]
    struct Tool {
        let name: String
        let about: String
        var properties: [String: [String: Any]] = [:]
        var required: [String] = []
        let run: (CPCTools, Args) throws -> [String: Any]
    }

    let machine: AgentMachine

    public init(machine: AgentMachine) { self.machine = machine }

    public var toolList: [[String: Any]] {
        Self.tools.map { ["name": $0.name, "description": $0.about,
                          "inputSchema": ["type": "object", "properties": $0.properties, "required": $0.required] as [String: Any]] }
    }

    public func call(_ name: String, _ arguments: [String: Any]) -> [String: Any] {
        guard let t = Self.tools.first(where: { $0.name == name }) else { return errorResult("There's no tool called \(name).") }
        if let missing = t.required.first(where: { arguments[$0] == nil || arguments[$0] is NSNull }) { return errorResult("\(name) needs “\(missing)”.") }
        do { return try t.run(self, arguments) } catch { return errorResult(error.localizedDescription) }
    }

    // MARK: Helpers

    static func text(_ d: String) -> [String: Any] { ["type": "string", "description": d] }
    static func number(_ d: String) -> [String: Any] { ["type": "number", "description": d] }
    static func flag(_ d: String) -> [String: Any] { ["type": "boolean", "description": d] }
    static func address(_ d: String) -> [String: Any] { ["type": ["string", "integer"], "description": d + " A number, hex, a symbol or an expression."] }
    static func choice(_ d: String, _ c: [String]) -> [String: Any] { ["type": "string", "enum": c, "description": d] }
    static let keyNames: [String: Any] = ["type": "array", "items": ["type": "string", "enum": Keys.named.map(\.name)], "description": "Keys to hold, together"]

    static func hex(_ v: Any?) -> String { String(format: "&%04X", UInt32(truncatingIfNeeded: (v as? NSNumber)?.int64Value ?? 0)) }

    /// JSON, with addresses as people write them.
    static func pretty(_ v: Any) -> [String: Any] {
        let keys: Set = ["address", "pc", "function", "sp", "target", "load", "entry", "screen"]
        func tidy(_ v: Any, _ key: String?) -> Any {
            if let d = v as? [String: Any] { return Dictionary(uniqueKeysWithValues: d.map { ($0.key, tidy($0.value, $0.key)) }) }
            if let a = v as? [Any] { return a.map { tidy($0, key == "addresses" ? "address" : nil) } }
            if let key, keys.contains(key), let n = v as? NSNumber { return hex(n) }
            return v
        }
        let t = tidy(v, nil)
        guard JSONSerialization.isValidJSONObject(t), let d = try? JSONSerialization.data(withJSONObject: t, options: [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted]) else {
            return textResult(t is NSNull ? "Done." : "\(t)")
        }
        return textResult(String(decoding: d, as: UTF8.self))
    }

    func command(_ name: String, _ a: Args = [:]) throws -> Any { try machine.use { try $0.command(name, a) } }

    /// Where it is now, in a line or two.
    func place(_ why: [String: Any]?) throws -> [String: Any] {
        let s = try machine.use { s -> String in
            let st = s.object("status")
            let d = s.list("disassemble", ["count": 1]).first ?? [:]
            let place = (st["place"] as? String).map { " (\($0))" } ?? ""
            return "\(Self.hex(st["pc"]))\(place): \(d["text"] as? String ?? "")\nframe \(st["frame"] ?? 0), \(String(format: "%.3f", st["seconds"] as? Double ?? 0)) s"
        }
        let head = (why?["text"] as? String).map { $0 + "\n" } ?? ""
        return textResult(head + s)
    }

    func run(_ seconds: Double, keys: [String]? = nil) throws -> [String: Any]? {
        let input = try keys.map { l in Keys(try l.map { n in
            guard let k = Keys.code(n) else { throw CPCError("“\(n)” isn’t a key. They’re: \(Keys.named.map(\.name).joined(separator: ", ")).") }
            return k
        }) }
        return try machine.advance(seconds: min(max(seconds, 0), 600), input: input)
    }

    /// Sets a step going, and waits for it.
    func step(_ a: Args) throws -> [String: Any] {
        _ = try command("step", a)
        let why = try machine.advance(seconds: a["timeout"] as? Double ?? 10, input: nil)
        if why == nil {
            _ = try command("cancel_step")
            return try place(["text": "It hasn’t got there yet, and has been left where it is."])
        }
        return try place(why)
    }

    static func passes(_ name: String, _ about: String, _ properties: [String: [String: Any]] = [:], required: [String] = [], command: String? = nil) -> Tool {
        Tool(name: name, about: about, properties: properties, required: required) { t, a in pretty(try t.command(command ?? name, a)) }
    }

    // MARK: The tools

    static let tools: [Tool] = [
        passes("status", "What the CPC's doing: where the program is, time, screen mode, tape, discs, hardware, and which line of BASIC is running."),
        Tool(name: "open", about: "Load and start a file: a tape (cdt, tzx, csw, wav), disc (dsk), snapshot (sna), BASIC program (bas, as text or tokens), code (bin with an AMSDOS header) or Z80 source (asm, assembled with its symbols), or a zip of one. A tape or disc is loaded as a person would, which takes a while: run on, then read_screen.",
             properties: ["path": text("The file"), "start": flag("Restart the CPC and start it (the default); false only puts a tape or disc in"), "drive": number("For a disc: 0 is A, 1 is B"),
                          "command": text("For a disc: what to type to start it, such as run\"game"), "stopAtStart": flag("For source: stop at its first instruction")], required: ["path"]) { t, a in
            pretty(try t.machine.open(a["path"] as? String ?? "", a))
        },
        Tool(name: "power_cycle", about: "Switch the CPC off and on again. It takes a second to get to BASIC’s Ready.") { t, _ in
            _ = try t.command("power_cycle"); return textResult("Switched off and on again.")
        },
        passes("reset", "Reset the CPC, as CTRL, SHIFT and ESC do."),
        Tool(name: "run", about: "Let the CPC run for some emulated seconds. Says so if a breakpoint stops it first.",
             properties: ["seconds": number("How long (1)")]) { t, a in
            try t.place(try t.run(a["seconds"] as? Double ?? 1))
        },
        Tool(name: "type_text", about: "Type at the keyboard, then run on until it's all been typed and for a moment after, and give the screen's text. End a line with \\n for ENTER.",
             properties: ["text": text("What to type"), "after": number("Emulated seconds to run on afterwards (0.5)")], required: ["text"]) { t, a in
            _ = try t.command("type", ["text": a["text"] as? String ?? ""])
            for _ in 0..<600 {
                if let why = try t.run(0.1) { return try t.place(why) }
                if try t.machine.use({ !$0.lights.contains(.typing) }) { break }
            }
            if let why = try t.run(a["after"] as? Double ?? 0.5) { return try t.place(why) }
            return textResult(try t.machine.use { $0.screenText.trimmingCharacters(in: .newlines) })
        },
        Tool(name: "press_keys", about: "Hold keys (or a joystick: joy up, joy fire 1…) for a time, let go, then run on for a moment. For games.",
             properties: ["keys": keyNames, "seconds": number("How long to hold them (0.1)"), "after": number("How long to run on afterwards (0.1)")], required: ["keys"]) { t, a in
            let why = try t.run(a["seconds"] as? Double ?? 0.1, keys: a["keys"] as? [String] ?? [])
            return try t.place(try why ?? t.run(a["after"] as? Double ?? 0.1))
        },
        Tool(name: "play", about: "A sequence of keys in one go, for menus and games.",
             properties: ["steps": ["type": "array", "items": ["type": "object", "properties": ["keys": keyNames, "seconds": number("How long (0.1)")]] as [String: Any],
                                    "description": "In order; no keys is a wait"]], required: ["steps"]) { t, a in
            for s in a["steps"] as? [[String: Any]] ?? [] {
                if let why = try t.run(s["seconds"] as? Double ?? 0.1, keys: s["keys"] as? [String] ?? []) { return try t.place(why) }
            }
            return try t.place(try t.run(0.1))
        },
        Tool(name: "read_screen", about: "The text on the screen, in the CPC's own characters. (Graphics are ▒.)") { t, _ in textResult(try t.machine.use { $0.screenText.trimmingCharacters(in: .newlines) }) },
        Tool(name: "screenshot", about: "The picture on the monitor now.") { t, _ in
            let p = try t.machine.use { $0.picture() }
            guard let png = p.television?.png else { return errorResult("There’s no picture.") }
            return imageResult(png, "Frame \(p.number)")
        },
        Tool(name: "basic_listing", about: "The BASIC program in memory, as text, and the line it's running.") { t, _ in
            let r = try t.command("listing") as? [String: Any] ?? [:], now = r["current"] as? Int ?? 0
            let l = (r["lines"] as? [[String: Any]] ?? []).map { "\($0["number"] as? Int == now && now > 0 ? "→" : "")\($0["number"] ?? "") \($0["text"] ?? "")" }
            return textResult(l.isEmpty ? "There’s no program." : l.joined(separator: "\n"))
        },
        passes("set_listing", "Make some text the CPC's BASIC program, all at once, and run it if asked.", ["text": text("Numbered lines of Locomotive BASIC"), "run": flag("RUN it"), "restart": flag("Restart the CPC first")], required: ["text"]),
        passes("basic_variables", "The BASIC program's variables and arrays.", command: "variables"),
        passes("tape", "Work the tape deck, or see what's on the tape. SAVE to a blank one with record, then finish.", ["do": choice("What to do", ["play", "stop", "rewind", "seek", "eject", "record", "finish"]), "seconds": number("Where to seek to"), "path": text("For finish: a CDT file to keep it in")]),
        passes("disc", "What's on a disc, or do something with it: copy files out or in, or start a blank one.",
               ["drive": number("0 is A, 1 is B"), "do": choice("What to do", ["eject", "blank", "protect", "save", "add", "extract", "delete"]), "file": text("The file's name on the disc"), "path": text("For save: a DSK file"),
                "from": text("For add: the file on the Mac"), "to": text("For extract: where on the Mac; without it, the contents are given"), "text": flag("For extract: BASIC as text"), "tokenise": flag("For add: a .bas text file becomes a program"),
                "load": address("For add: where code loads."), "entry": address("For add: where code starts.")]),
        passes("printer_output", "What the CPC has printed (PRINT #8).", ["since": number("Only after this many characters")], command: "printer"),
        passes("machine", "What's plugged in."),
        passes("set_machine", "Change the hardware, which restarts the CPC.", ["extraMemory": number("K more than 64: 0, 64, 256 or 512"), "disc": flag("The disc interface"), "printer": flag("A printer"), "crtc": number("The CRTC's type: 0, 1 or 2"), "maker": text("Whose name it starts up with")]),
        passes("keep", "Take an instant snapshot of the whole CPC, under a name.", ["name": text("What to call it")]),
        Tool(name: "restore", about: "Go back to a kept snapshot, exactly.", properties: ["name": text("Which")]) { t, a in
            _ = try t.command("restore", a); return try t.place(["text": "Restored."])
        },
        passes("snapshots", "The snapshots that have been kept."),
        Tool(name: "save_state", about: "Save the CPC to a file.", properties: ["path": text("Where")], required: ["path"]) { t, a in
            try t.machine.use { $0.saveState() }.write(to: URL(fileURLWithPath: a["path"] as? String ?? ""))
            return textResult("Saved.")
        },
        Tool(name: "load_state", about: "Load a saved CPC from a file.", properties: ["path": text("Which")], required: ["path"]) { t, a in
            let d = try Data(contentsOf: URL(fileURLWithPath: a["path"] as? String ?? ""))
            try t.machine.use { try $0.loadState(d) }
            return try t.place(["text": "Loaded."])
        },
        passes("options", "How the CPC behaves.", ["tapeSound": flag("Hear the tape"), "fastDisc": flag("Discs don't wait"), "stereo": flag("Stereo sound"), "greenScreen": flag("The green monitor"), "mutedChannels": number("A mask of sound channels to silence")]),
        Tool(name: "pause", about: "Hold the CPC still (in the app).") { t, _ in try t.machine.setRunning(false); return try t.place(["text": "Paused."]) },
        Tool(name: "continue", about: "Carry on after a breakpoint. In the app it then runs by itself; without a window, for up to `seconds`.",
             properties: ["seconds": number("How long to wait for the next breakpoint (5)")]) { t, a in
            let why = try t.machine.advance(seconds: a["seconds"] as? Double ?? 5, input: nil)
            if why == nil { try? t.machine.setRunning(true) }
            return try t.place(why ?? ["text": "Still running: nothing stopped it."])
        },
        Tool(name: "step", about: "Step the CPU: into (one instruction, or `count`), over calls, out of the subroutine, by source line, to the next frame, scanline or interrupt, or by a statement of BASIC.",
             properties: ["kind": choice("What to step", ["into", "over", "out", "line", "line_over", "frame", "scanline", "interrupt", "basic"]),
                          "count": number("How many (1)"), "line": number("The scanline to stop at")]) { t, a in try t.step(a) },
        Tool(name: "run_to", about: "Run until the program reaches an address.",
             properties: ["address": address("Where to stop."), "timeout": number("Emulated seconds to wait (10)")], required: ["address"]) { t, a in
            var a = a; a["kind"] = "to"; return try t.step(a)
        },
        Tool(name: "step_back", about: "Undo instructions: the CPC goes back in time.", properties: ["count": number("How many (1)")]) { t, a in
            _ = try t.command("back", a); return try t.place(nil)
        },
        Tool(name: "reverse_continue", about: "Run backwards to the last time a breakpoint or watchpoint would have stopped it: who wrote this value?") { t, _ in
            let r = try t.command("reverse_continue") as? [String: Any]
            return try t.place(r?["reason"] as? [String: Any])
        },
        Tool(name: "rewind", about: "Go back some seconds (up to about a minute).", properties: ["seconds": number("How far (1)")]) { t, a in
            _ = try t.command("rewind", a); return try t.place(nil)
        },
        Tool(name: "registers", about: "The Z80's registers.") { t, _ in
            let r = try t.command("registers") as? [String: Any] ?? [:]
            let row = { (l: [String]) in l.map { "\($0)=\(hex(r[$0]))" }.joined(separator: " ") }
            return textResult([row(["pc", "sp", "af", "bc", "de", "hl"]), row(["ix", "iy", "af'", "bc'", "de'", "hl'"]), "flags=\(r["flags"] ?? "") i=\(hex(r["i"])) r=\(hex(r["r"])) im=\(r["im"] ?? 0) iff=\((r["iff"] as? Bool ?? false) ? 1 : 0)\((r["halted"] as? Bool ?? false) ? " halted" : "")"].joined(separator: "\n"))
        },
        passes("set_register", "Change a register.", ["name": text("Such as a, hl, ix or pc"), "value": address("Its new value.")], required: ["name", "value"]),
        Tool(name: "read_memory", about: "Memory, as hex and text.", properties: ["address": address("Where."), "length": number("How many bytes (128)")], required: ["address"]) { t, a in
            var a = a; a["length"] = min((a["length"] as? NSNumber)?.intValue ?? 128, 16384)
            let r = try t.command("peek", a) as? [String: Any] ?? [:]
            let at = UInt32(truncatingIfNeeded: (r["address"] as? NSNumber)?.int64Value ?? 0)
            let b = Array((r["hex"] as? String ?? "").utf8)
            let bytes = stride(from: 0, to: b.count, by: 2).compactMap { UInt8(String(decoding: b[$0..<$0 + 2], as: UTF8.self), radix: 16) }
            return textResult(stride(from: 0, to: bytes.count, by: 16).map { i in
                let row = bytes[i..<min(i + 16, bytes.count)]
                let h = row.map { String(format: "%02X", $0) }.joined(separator: " ").padding(toLength: 47, withPad: " ", startingAt: 0)
                return String(format: "%04X  ", at &+ UInt32(i)) + h + "  " + String(row.map { (32..<127).contains($0) ? Character(UnicodeScalar($0)) : "." })
            }.joined(separator: "\n"))
        },
        passes("write_memory", "Change memory: hex bytes, text, or a value of 1 or 2 bytes.",
               ["address": address("Where."), "hex": text("Bytes, such as \"0A 00\""), "text": text("Text"), "value": address("A number."), "size": number("Its size: 1 or 2 bytes")],
               required: ["address"], command: "poke"),
        passes("search_memory", "Find bytes, text or a value in RAM. Give an earlier search's addresses as `within` to narrow it down as the value changes.",
               ["hex": text("Bytes"), "text": text("Text"), "value": address("A number."), "size": number("1 or 2 bytes"),
                "within": ["type": "array", "items": ["type": "integer"], "description": "Addresses to look at again"], "max": number("How many to list (100)")], command: "search"),
        Tool(name: "disassemble", about: "The code at an address (or where the program is).",
             properties: ["address": address("Where (PC)."), "count": number("Instructions (24)"), "before": number("Instructions before it to show too")]) { t, a in
            var a = a; if a["count"] == nil { a["count"] = 24 }
            let l = try t.command("disassemble", a) as? [[String: Any]] ?? []
            return textResult(l.map { d in
                let head = (d["symbol"] as? String).map { "\($0):\n" } ?? ""
                let mark = d["current"] as? Bool == true ? "→" : d["breakpoint"] != nil ? "●" : " "
                let note = (d["note"] as? String).map { "   ; \($0)" } ?? ""
                return "\(head)\(mark) \(hex(d["address"]).dropFirst())  \((d["hex"] as? String ?? "").padding(toLength: 8, withPad: " ", startingAt: 0))  \(d["text"] ?? "")\(note)"
            }.joined(separator: "\n"))
        },
        passes("assemble", "Assemble Z80 code at an address, and with write put it in memory. (For whole programs, use open with an .asm file.)",
               ["address": address("Where it goes."), "source": text("One instruction, label or directive to a line"), "write": flag("Put it in memory")], required: ["address", "source"]),
        passes("add_breakpoint", "Stop when code runs (execute), memory is read or written (read, write, access), a port is used (in, out), there's an interrupt, or BASIC gets to a line.",
               ["kind": choice("What sort (execute)", ["execute", "read", "write", "access", "in", "out", "interrupt", "basic"]),
                "address": address("Where; for ports, the port."), "length": address("Bytes to watch (1); for ports, which bits of the address matter, such as &FF00."),
                "file": text("Or a source file…"), "line": number("…and line; or for basic, the line's number"),
                "condition": text("Only when this is true, such as a == 5 && [hl + 1] > 100"), "log": text("Don't stop: log this, with {expressions}"),
                "ignore": number("Let it pass this many times first")]),
        passes("breakpoints", "The breakpoints, and how often each has been met."),
        passes("update_breakpoint", "Change a breakpoint.", ["id": number("Which"), "enabled": flag("On or off"), "condition": text("A condition"), "log": text("Text to log"), "ignore": number("Times to ignore")], required: ["id"]),
        passes("delete_breakpoint", "Delete a breakpoint, or all of them.", ["id": number("Which"), "all": flag("All of them")]),
        passes("call_stack", "Who called whom to get here."),
        passes("evaluate", "Work out an expression: registers, symbols, [a byte], w[a word], and C's operators.", ["expression": text("Such as w[ix + 2] & &3FFF")], required: ["expression"]),
        passes("hardware", "The hardware's state: Gate Array and its inks, CRTC, sound chip, PPI, tape and discs."),
        passes("trace", "Record every instruction. Turn it on, run, then read the last of them with the values they made.", ["on": flag("Start or stop"), "count": number("How many to list (100)")]),
        passes("profile", "Find where the time goes, by function. Turn it on, run, then read it.", ["on": flag("Start or stop"), "clear": flag("Start again from nothing"), "max": number("How many functions (40)")]),
        passes("debug_log", "What log points have written.", ["since": number("Only lines after this number")], command: "log"),
        passes("load_symbols", "Names for addresses, from RASM, sjasmplus, Pasmo, WinAPE or VICE, or lines of \"name equ address\".",
               ["path": text("The file"), "replace": flag("Forget the others")], required: ["path"]),
        passes("find_symbols", "Look symbols up by name.", ["text": text("Part of the name"), "max": number("How many (100)")]),
        passes("add_symbol", "Name an address.", ["name": text("Its name"), "address": address("Where.")], required: ["name", "address"]),
    ]
}
