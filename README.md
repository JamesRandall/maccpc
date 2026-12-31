# MacCPC

An Amstrad CPC 464 for your Mac, or for Linux: a native app in Swift for each (SwiftUI and Metal, or GTK 4 and libadwaita), around an emulator in Rust.

![The welcome screen](docs/welcome.jpg)

- **The machine.** Z80, Gate Array, CRTC (types 0, 1 and 2), AY sound chip, PPI and tape deck, timed to the microsecond. Plug in the DDI-1 disc interface with two drives, up to 512K more memory, a printer, and ROMs of your own.
- **Tapes, discs and the rest.** CDT, TZX, CSW, WAV, DSK, SNA, BASIC as text or tokens, binaries, and Z80 source, or a ZIP of one. They start themselves, and tapes load in seconds. Record to new tapes; what's saved to a disc goes into its file.
- **The Game Library.** Your own games, five programs written for MacCPC, and a list of 25 classics to look out. No commercial games are included.
- **Rewind**, save states, screenshots and movies.
- **The debugger.** Goes forwards and backwards, through Z80, your source or BASIC. Breakpoints on code, memory, ports, interrupts and BASIC lines, with conditions and log messages; a profiler and a trace; the hardware's insides; a graphics finder.
- **BASIC.** Edit the program in the CPC in a window of its own, and watch its variables.
- **Agents and editors.** An MCP server and a debug adapter, for the CPC in the window or a hidden one.

![The debugger](docs/debugger.png)

## Building

It needs macOS 26, Xcode 26 or later and Rust.

```sh
scripts/build-app.sh          # build/MacCPC.app
DEV=1 scripts/build-app.sh    # quicker to build, a little slower to run
```

If the build says `actool isn't working`, run `xcodebuild -runFirstLaunch` once. Until then the app has a plain icon, not a layered one.

### On Linux

MacCPC is a GNOME app on Linux, with the same core, library, debugger and agent tools. Releases have a `.deb` for Ubuntu and Debian (26.04's libraries or later) and a `.tar.xz` with an installer for others, for Intel and Arm. To build it you need Swift 6.2, Rust, GTK 4 and libadwaita:

```sh
scripts/linux-deps.sh           # what it builds against
scripts/install-linux.sh        # builds it, and installs it in ~/.local
```

Shortcuts use Alt where this page has ⌘, as Ctrl is the CPC's. [docs/linux.md](docs/linux.md) has the rest.

## Keys

Type as you always do. COPY is Option, CLR is Forward Delete, and f0 to f9 are the number pad, or F1 to F10. ⌘J makes the cursor keys, Space and Option a joystick; game controllers just work. ⌘V types what's on the clipboard, and ⌘C copies the words on the screen.

On Linux, COPY is Insert (and right Alt, where that isn't AltGr), CONTROL is Ctrl, the joystick's second button is right Alt, and left Alt does what ⌘ does here.

## Agents, and VS Code

```sh
claude mcp add maccpc -- /Applications/MacCPC.app/Contents/MacOS/maccpc-mcp --attach
```

*MCP ▸ Connect an AI Agent…* has this with the right path. Without `--attach`, the server has a hidden CPC of its own. The VS Code extension is in [Tools/vscode](Tools/vscode).

## What's where

| | |
|---|---|
| `core` | The emulator, debugger, assembler and file formats. No clocks, threads or windows: the same input always gives the same result |
| `ffi`, `Apps/CPCKit` | The core for C, and that for Swift |
| `cli` | `maccpc-cli`, for scripts: runs things, takes pictures, lists BASIC, looks in tapes and discs |
| `Apps/MacCPC` | The app; its Linux interface is in `Linux/` |
| `Apps/System` | The libraries it uses on Linux |
| `Tools/CPCAgent`, `Tools/maccpc-mcp` | The MCP server and debug adapter |
| `resources/programs` | The included programs |

## Testing

```sh
cargo test --release --workspace
swift test
Tests/scripts/agents.py mcp .build/debug/maccpc-mcp resources/programs/Copper.asm    # and dap
MACCPC_SELFTEST=/tmp/test build/MacCPC.app/Contents/MacOS/MacCPC    # results.txt, and a picture of each window
```

The Z80 passes ZEXALL and, with `SST_DIR` set to a copy of [SingleStepTests' Z80 tests](https://github.com/SingleStepTests/z80), all 1,604,000 of those.

## Licensing

This project is publicly distributed under the GNU General Public License, version 3 or later.

James Randall, as copyright holder, retains the right to distribute and license his original code under alternative terms, including incorporation into proprietary commercial products published under the Playable Things brand.

Third-party components remain subject to their respective licences. This statement does not alter the rights granted to recipients under the GNU General Public License.

GPL 3, for everything but the ROMs. The CPC's firmware, BASIC and AMSDOS are © 1984 Amstrad Consumer Electronics plc and Locomotive Software Ltd: see [Licences/CPC ROMs.txt](Licences/CPC%20ROMs.txt) before giving the app out.
