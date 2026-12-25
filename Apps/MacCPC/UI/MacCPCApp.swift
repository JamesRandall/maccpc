import SwiftUI

@main
struct MacCPCApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var machine = Machine.shared
    private let first = LaunchScreen.atLaunch

    var body: some Scene {
        Window(WelcomeScreen.title, id: "welcome") { WelcomeScreen().modifier(WindowActions()) }
            .windowResizability(.contentSize).windowStyle(.hiddenTitleBar)
            .defaultLaunchBehavior(first == .welcome ? .presented : .suppressed).restorationBehavior(.disabled)
            .windowBackgroundDragBehavior(.enabled)
        Window("MacCPC", id: "console") { ConsoleWindow().modifier(WindowActions()) }
            .defaultSize(width: 960, height: 732)
            .defaultLaunchBehavior(first == .console ? .presented : .suppressed).restorationBehavior(.disabled)
            .commands { MachineCommands(machine: machine) }
        Window("Game Library", id: "library") { GameLibraryView().modifier(WindowActions()) }
            .defaultSize(width: 980, height: 700).defaultLaunchBehavior(first == .library ? .presented : .suppressed).restorationBehavior(.disabled)
        Window("Debugger", id: "debugger") { DebuggerWindow() }.tool(1120, 780)
        Window("Graphics", id: "graphics") { GraphicsView() }.tool(960, 620)
        Window("BASIC", id: "basic") { BasicWindow() }.tool(860, 600)
        Window("Tape Deck", id: "tape") { TapeWindow() }.tool(470, 640)
        Window("Discs", id: "disc") { DiscWindow() }.tool(720, 480)
        Window("Print Centre", id: "printer") { PrintCentreWindow() }.tool(760, 720)
        Window("Hardware", id: "hardware") { HardwareView() }.windowResizability(.contentSize).tool(540, 600)
        Window("Connect an AI Agent", id: "mcp-setup") { MCPSetupView() }.windowResizability(.contentSize).tool(600, 500)
        Window("Activity Log", id: "mcp-log") { AgentLogView() }.tool(820, 520)
        Window("What’s New", id: "whats-new") { WhatsNewView() }.tool(520, 560)
        Settings { SettingsView() }
    }
}

private extension Scene {
    /// A window opened when it's wanted.
    func tool(_ w: CGFloat, _ h: CGFloat) -> some Scene {
        defaultSize(width: w, height: h).defaultLaunchBehavior(.suppressed).restorationBehavior(.disabled).commandsRemoved()
    }
}

/// Lets the rest of the app open windows.
struct WindowActions: ViewModifier {
    @Environment(\.openWindow) private var open
    @Environment(\.dismissWindow) private var dismiss
    func body(content: Content) -> some View {
        content.onAppear { Windows.adopt(open, dismiss) }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static var waiting: [URL] = []
    private static var isReady = false

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSWindow.allowsAutomaticWindowTabbing = false
        _ = Updates.shared
        WelcomeReturn.start()
        AppAgent.shared.start()
        // SwiftUI can leave out the first window when something else is in front.
        Task {
            try? await Task.sleep(for: .milliseconds(800))
            if !NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }) { Self.openFirst() }
        }
        if WhatsNew.shouldShowOnLaunch() { Task { try? await Task.sleep(for: .milliseconds(500)); Windows.open(.whatsNew) } }
        if AppSettings.isSelfTest, ProcessInfo.processInfo.environment["MACCPC_AGENT_SOCKET"] == nil { SelfTest.start() }
    }
    func application(_ a: NSApplication, open urls: [URL]) {
        Self.waiting = urls
        if Self.isReady { Self.ready() }
    }
    /// Windows can be opened now.
    static func ready() {
        isReady = true
        let u = waiting
        waiting = []
        guard let f = u.first(where: Machine.canOpen) else { return }
        Task {
            Machine.shared.open(f)
            Windows.dismiss?(id: Windows.ID.welcome.rawValue)
        }
    }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows v: Bool) -> Bool {
        if !v { Self.openFirst() }
        return !v
    }
    private static func openFirst() {
        Windows.open(LaunchScreen.preference == .library ? .library : LaunchScreen.preference == .console ? .console : .welcome)
    }
    func applicationWillTerminate(_ n: Notification) { Machine.shared.switchOff() }
}

struct MachineCommands: Commands {
    @Bindable var machine: Machine
    @State private var settings = AppSettings.shared
    @Environment(\.openWindow) private var open
    @Environment(\.dismissWindow) private var dismiss

    var body: some Commands {
        // (The menus are there even when no window is.)
        let _ = Windows.adopt(open, dismiss)
        CommandGroup(replacing: .appInfo) {
            Button("About MacCPC") { AboutPanel.show() }
            Button("Check for Updates…") { Updates.shared.check() }.disabled(!Updates.shared.isAvailable)
        }
        CommandGroup(replacing: .newItem) {
            Button("Open…") { machine.openFile() }.keyboardShortcut("o")
            Menu("Open Recent") {
                RecentItems(machine: machine)
                Divider()
                Button("Clear Menu") { settings.recent = [] }.disabled(settings.recent.isEmpty)
            }
            Button("Game Library") { Windows.open(.library) }.keyboardShortcut("l")
            Divider()
            Button("Put In a Tape…") { machine.insertTape() }.keyboardShortcut("t").disabled(!machine.isOn)
            Button("Put a Disc in Drive A…") { machine.insertDisc(0) }.disabled(!machine.isOn)
            Button("Put a Disc in Drive B…") { machine.insertDisc(1) }.disabled(!machine.isOn)
            Button("New Disc…") { machine.newDisc(0) }.keyboardShortcut("n", modifiers: [.command, .shift]).disabled(!machine.isOn)
            Menu("Eject") {
                Button("Tape") { machine.deck("eject") }.disabled(machine.tape == nil)
                Button("Drive A") { machine.ejectDisc(0) }.disabled(machine.discs[0] == nil)
                Button("Drive B") { machine.ejectDisc(1) }.disabled(machine.discs[1] == nil)
            }.disabled(!machine.isOn)
        }
        CommandGroup(replacing: .saveItem) {
            Button("Quick Save") { machine.quickSave() }.keyboardShortcut("s").disabled(!machine.isOn)
            Button("Quick Load") { machine.quickLoad() }.keyboardShortcut("s", modifiers: [.command, .option]).disabled(!machine.isOn)
            Menu("States") { StateItems(machine: machine) }.disabled(!machine.isOn)
            Divider()
            Button("Save Screenshot") { machine.screenshot() }.keyboardShortcut("s", modifiers: [.command, .shift]).disabled(!machine.isOn)
            Button("Copy Screenshot") { machine.copyScreenshot() }.keyboardShortcut("c", modifiers: [.command, .shift]).disabled(!machine.isOn)
            Button(machine.recording == nil ? "Record Movie" : "Stop Recording") { machine.toggleRecording() }.keyboardShortcut("r", modifiers: [.command, .shift]).disabled(!machine.isOn)
        }
        CommandGroup(replacing: .pasteboard) {
            Button("Cut") { NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil) }.keyboardShortcut("x")
            // (On the CPC's window: the words on the screen, and typing.)
            Button("Copy") { NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil) }.keyboardShortcut("c")
            Button("Paste") { NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil) }.keyboardShortcut("v")
            Button("Select All") { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }.keyboardShortcut("a")
            Divider()
            Button("Stop Typing") { machine.stopTyping() }.disabled(!machine.isOn)
        }
        CommandGroup(before: .toolbar) {
            DisplayItems()
            Divider()
            Button("Actual Size") { size(1) }.keyboardShortcut("1").disabled(!machine.isOn)
            Button("Double Size") { size(2) }.keyboardShortcut("2").disabled(!machine.isOn)
            Button("Triple Size") { size(3) }.keyboardShortcut("3").disabled(!machine.isOn)
            Divider()
        }
        CommandMenu("Machine") {
            Button(machine.paused ? "Resume" : "Pause") { machine.togglePause() }.keyboardShortcut("p").disabled(!machine.isOn)
            Toggle("Full Speed", isOn: Binding(get: { machine.fullSpeed }, set: { _ in machine.toggleSpeed() })).keyboardShortcut("f", modifiers: [.command, .shift]).disabled(!machine.isOn)
            Divider()
            Button("Back 5 Seconds") { machine.rewind(5) }.keyboardShortcut("[").disabled(!machine.isOn || !settings.rewindEnabled)
            Button("Rewind…") { Windows.open(.console); machine.showingTimeline = true }.keyboardShortcut("[", modifiers: [.command, .option]).disabled(!machine.isOn || !settings.rewindEnabled)
            Divider()
            Button("Reset") { machine.reset() }.keyboardShortcut("r").disabled(!machine.isOn)
            Button("Power Cycle") { machine.powerCycle() }.keyboardShortcut("r", modifiers: [.command, .option]).disabled(!machine.isOn)
            Divider()
            Button("Tape Deck") { Windows.open(.tape) }.keyboardShortcut("t", modifiers: [.command, .option])
            Button("Discs") { Windows.open(.disc) }.keyboardShortcut("d", modifiers: [.command, .option])
            Button("Print Centre") { Windows.open(.printer) }.keyboardShortcut("p", modifiers: [.command, .option])
            Button("Hardware") { Windows.open(.hardware) }.keyboardShortcut("h", modifiers: [.command, .shift])
            Divider()
            Toggle("Joystick on the Keyboard", isOn: Binding(get: { settings.keyboardJoystick }, set: { settings.keyboardJoystick = $0; InputCenter.shared.releaseKeys() })).keyboardShortcut("j")
            Toggle("Load Tapes at Full Speed", isOn: Binding(get: { settings.fastTape }, set: { settings.fastTape = $0; machine.optionsChanged() }))
            Toggle("Mute", isOn: Binding(get: { settings.muted }, set: { settings.muted = $0; machine.applyVolume() })).keyboardShortcut("m", modifiers: [.command, .option])
        }
        CommandMenu("Debug") {
            Button("Debugger") { Windows.open(.debugger) }.keyboardShortcut("d").disabled(!machine.isOn)
            Button("BASIC") { Windows.open(.basic) }.keyboardShortcut("b").disabled(!machine.isOn)
            Button("Graphics") { Windows.open(.graphics) }.keyboardShortcut("d", modifiers: [.command, .shift]).disabled(!machine.isOn)
            Divider()
            Group {
                Button("Step Over") { machine.debugger.step("over") }.keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF6FunctionKey)!)), modifiers: [])
                Button("Step Into") { machine.debugger.step("into") }.keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF7FunctionKey)!)), modifiers: [])
                Button("Step Out") { machine.debugger.step("out") }.keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF8FunctionKey)!)), modifiers: [])
                Button("Next Frame") { machine.debugger.step("frame") }.keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF9FunctionKey)!)), modifiers: [])
                Divider()
                Button("Step Back") { machine.debugger.goBack("back") }.keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF7FunctionKey)!)), modifiers: .shift)
                Button("Run Backwards to Breakpoint") { machine.debugger.goBack("reverse_continue") }.keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF5FunctionKey)!)), modifiers: .shift)
                Divider()
                Button("Load Symbols…") { machine.debugger.loadSymbols() }
            }.disabled(!machine.isOn)
        }
        CommandMenu("MCP") {
            Button("Connect an AI Agent…") { Windows.open(.agentSetup) }
            Button("Activity Log") { Windows.open(.agentLog) }
        }
        CommandGroup(replacing: .help) {
            Button("What’s New in MacCPC") { Windows.open(.whatsNew) }
        }
    }

    /// The window at so many times 384 x 272.
    private func size(_ n: CGFloat) {
        guard let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("console") == true }), let v = w.contentView else { return }
        let extra = w.frame.height - w.contentLayoutRect.height
        _ = v
        w.setContentSize(NSSize(width: 384 * n, height: 272 * n + extra))
    }
}

@MainActor
enum AboutPanel {
    static func show() {
        let centred = NSMutableParagraphStyle()
        centred.alignment = .center
        let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .paragraphStyle: centred, .foregroundColor: NSColor.secondaryLabelColor]
        let t = NSMutableAttributedString(string: "An Amstrad CPC 464 emulator, free under the GPL.\n\nThe CPC’s ROMs are © 1984 Amstrad Consumer Electronics plc\nand Locomotive Software Ltd, and aren’t covered by the GPL.\nThanks to CPCWiki, and to everyone who worked out\nhow the machine really behaves.\n\n", attributes: a)
        t.append(NSAttributedString(string: "jamesdrandall.com", attributes: a.merging([.link: URL(string: "https://jamesdrandall.com")!]) { $1 }))
        NSApp.orderFrontStandardAboutPanel(options: [.credits: t])
        NSApp.activate()
    }
}
