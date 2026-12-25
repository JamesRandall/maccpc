import Foundation
import CPCKit
import Testing
@testable import CPCAgent

private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

private func tools() throws -> CPCTools {
    CPCTools(machine: try HeadlessMachine(firmware: try Data(contentsOf: root.appendingPathComponent("resources/roms/cpc464.rom")),
                                          amsdos: try Data(contentsOf: root.appendingPathComponent("resources/roms/amsdos.rom"))))
}
private func text(_ r: [String: Any]) -> String {
    (r["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined()
}

@Test func everyToolHasAGoodSchema() throws {
    let l = try tools().toolList
    #expect(Set(l.map { $0["name"] as! String }).count == l.count)
    #expect(JSONSerialization.isValidJSONObject(l))
    for t in l {
        let s = t["inputSchema"] as! [String: Any], p = s["properties"] as! [String: Any]
        for r in s["required"] as! [String] { #expect(p[r] != nil, "\(t["name"]!) requires \(r)") }
    }
}

@Test func debugsAProgram() throws {
    let t = try tools()
    #expect(text(t.call("run", ["seconds": 2])).contains("frame"))
    let code = "main: ld b,0\nloop: inc b\n jr loop"
    #expect(t.call("assemble", ["address": "&8000", "source": code, "write": true])["isError"] == nil)
    _ = t.call("add_symbol", ["name": "loop", "address": 0x8002])
    _ = t.call("set_register", ["name": "pc", "value": "&8000"])
    _ = t.call("add_breakpoint", ["address": "loop", "condition": "b == 9"])
    #expect(text(t.call("continue", [:])).contains("Reached loop"))
    #expect(text(t.call("evaluate", ["expression": "b"])).contains("\"value\" : 9"))
    #expect(text(t.call("disassemble", ["count": 1])).contains("→ 8002"))
    #expect(t.call("step_back", ["count": 2])["isError"] == nil)
    #expect(text(t.call("evaluate", ["expression": "b"])).contains("\"value\" : 8"))
    let shot = (t.call("screenshot", [:])["content"] as! [[String: Any]])[0]
    #expect(Data(base64Encoded: shot["data"] as! String)!.starts(with: [0x89, 0x50, 0x4E, 0x47]))
}

@Test func typesAndWritesBASIC() throws {
    let t = try tools()
    _ = t.call("run", ["seconds": 1.5])
    #expect(text(t.call("type_text", ["text": "PRINT 6*7\n"])).contains("\n 42"))
    #expect(t.call("set_listing", ["text": "10 score=99\n20 PRINT \"over\":GOTO 20", "run": true])["isError"] == nil)
    _ = t.call("run", ["seconds": 1])
    #expect(text(t.call("read_screen", [:])).contains("over"))
    #expect(text(t.call("basic_listing", [:])).contains("20 PRINT \"over\":GOTO 20"))
    #expect(text(t.call("basic_variables", [:])).contains("score"))
    #expect(t.call("press_keys", ["keys": ["esc"]])["isError"] == nil)
}

@Test func mistakesAreExplained() throws {
    let t = try tools()
    for (n, a) in [("nope", [:]), ("press_keys", ["keys": ["triangle"]]), ("open", [:]), ("open", ["path": "/nowhere.dsk"]), ("evaluate", ["expression": "1 +"])] as [(String, [String: Any])] {
        let r = t.call(n, a)
        #expect(r["isError"] as? Bool == true && !text(r).isEmpty, "\(n)")
    }
}
