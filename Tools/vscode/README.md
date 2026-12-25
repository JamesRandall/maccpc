# MacCPC: Amstrad CPC debugger

Debug Z80 programs from VS Code, running in [MacCPC](../../README.md)'s window.

Open an `.asm` file and press F5: MacCPC assembles it, with its includes, and starts it. Or with a configuration like this in `launch.json`:

```json
{ "type": "maccpc", "request": "launch", "name": "Run", "program": "${workspaceFolder}/main.asm" }
```

To debug something built by another assembler, make `program` the disc, snapshot or binary and `symbols` its symbol file (RASM, sjasmplus, Pasmo, WinAPE or VICE). `"request": "attach"` joins whatever's running in the window.

There are breakpoints on lines, labels, instructions and data, with conditions, counts and log messages; stepping back and running backwards, over the last minute; registers (which you can change), BASIC's variables, memory and disassembly. What the program prints (`PRINT #8`) is in the Debug Console.

To install it from here: `npx @vscode/vsce package` in this folder, then *Install from VSIX…* in VS Code.
