import Foundation
import CPCAgent
import CPCKit

let help = """
maccpc-mcp: MacCPC for AI agents (MCP) and editors (DAP), over standard input and output.

  maccpc-mcp --attach        Drive the CPC in the MacCPC window (the app must be open)
  maccpc-mcp                 Drive a CPC of its own, without a window
  maccpc-mcp --dap           Be a debug adapter, for VS Code and other editors
  maccpc-mcp --dap --attach  …debugging in the MacCPC window
"""

let arguments = Array(CommandLine.arguments.dropFirst())
func fail(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }

if arguments.contains("--help") || arguments.contains("-h") {
    print(help)
} else if arguments.contains("--attach"), arguments.contains("--dap") {
    do { try DAPRelay.run() } catch { fail(error.localizedDescription) }
} else if arguments.contains("--attach") {
    MCPServer(tools: AppConnection(), instructions: agentInstructions).run()
} else {
    do {
        let machine = try HeadlessMachine(firmware: AgentPaths.rom("cpc464.rom").flatMap { try? Data(contentsOf: $0) } ?? { fail("Can’t find the CPC’s ROMs.") }(),
                                          amsdos: AgentPaths.rom("amsdos.rom").flatMap { try? Data(contentsOf: $0) })
        _ = try machine.advance(seconds: 1.5, input: nil)
        if arguments.contains("--dap") {
            DAPServer(machine: machine).run()
        } else {
            MCPServer(tools: CPCTools(machine: machine), instructions: agentInstructions).run()
        }
    } catch { fail(error.localizedDescription) }
}
