import CPCKit
import SwiftUI

/// What's on the discs: files to look at, copy out, and add.
struct DiscWindow: View {
    struct File: Identifiable, Hashable {
        var name: String, user: Int, size: Int, kind: String, load: Int?, entry: Int?, readOnly: Bool, hidden: Bool
        var id: String { "\(user):\(name)" }
    }
    @State private var machine = Machine.shared
    @State private var drive = 0
    @State private var files: [File] = []
    @State private var info: JSON = [:]
    @State private var selection: Set<String> = []
    @State private var error: String?
    @State private var reading: (name: String, text: String)?

    private var chosen: [File] { files.filter { selection.contains($0.id) } }

    var body: some View {
        Group {
            if machine.discs[drive] == nil {
                ContentUnavailableView {
                    Label("Drive \(drive == 0 ? "A" : "B")’s empty", systemImage: "opticaldiscdrive")
                } description: { Text(machine.isOn ? "Drag a disc image here, or start with a new disc." : "Switch the CPC on first.") } actions: {
                    Button("Put In a Disc…") { machine.insertDisc(drive) }
                    Button("New Disc…") { machine.newDisc(drive) }
                }.disabled(!machine.isOn)
            } else {
                VStack(spacing: 0) {
                    Table(files, selection: $selection) {
                        TableColumn("Name") { f in Label(f.name, systemImage: icon(f)).foregroundStyle(f.hidden ? .secondary : .primary) }.width(min: 140, ideal: 190)
                        TableColumn("Kind") { f in Text(f.kind).foregroundStyle(.secondary) }.width(min: 70, ideal: 110)
                        TableColumn("Size") { f in Text("\((f.size + 1023) / 1024)K").monospacedDigit().foregroundStyle(.secondary) }.width(44)
                        TableColumn("Loads at") { f in Text(f.load.map { String(format: "&%04X", $0) } ?? "").monospaced().foregroundStyle(.secondary) }.width(62)
                        TableColumn("Starts at") { f in Text(f.entry.map { String(format: "&%04X", $0) } ?? "").monospaced().foregroundStyle(.secondary) }.width(62)
                        TableColumn("User") { f in Text("\(f.user)").monospacedDigit().foregroundStyle(.secondary) }.width(34)
                    }
                    .contextMenu(forSelectionType: String.self) { ids in
                        if let f = files.first(where: { ids.contains($0.id) }) {
                            Button("Run on the CPC") { run(f) }
                            Button("Read It") { read(f) }
                            Button("Copy to the Mac…") { extract(f) }
                            Divider()
                            Button("Delete", role: .destructive) { delete(f) }
                        }
                    } primaryAction: { ids in if let f = files.first(where: { ids.contains($0.id) }) { read(f) } }
                    .overlay { if files.isEmpty { ContentUnavailableView("No files", systemImage: "doc", description: Text((info["free"] as? Int) == nil ? "This disc’s in a form of its own, as some games’ are." : "Drag files here to put them on it.")) } }
                    Divider()
                    HStack {
                        Text([info["format"] as? String, (info["free"] as? Int).map { "\($0)K free" }, "\(info["tracks"] ?? 0) tracks"].compactMap(\.self).joined(separator: " · ")).foregroundStyle(.secondary)
                        Spacer()
                        Toggle("Write-protected", isOn: Binding(get: { info["protected"] as? Bool ?? false }, set: { ask("protect", ["on": $0]) }))
                    }.font(.callout).padding(10)
                }
            }
        }
        .frame(minWidth: 620, minHeight: 380)
        .navigationTitle("Discs")
        .navigationSubtitle(machine.discs[drive]?.title ?? "")
        .toolbar {
            ToolbarItem(placement: .principal) { Picker("Drive", selection: $drive) { Text("Drive A").tag(0); Text("Drive B").tag(1) }.pickerStyle(.segmented) }
            ToolbarItemGroup {
                Button { if let f = chosen.first { run(f) } } label: { Label("Run", systemImage: "play") }.disabled(chosen.count != 1).help("Run this file on the CPC")
                Button { for f in chosen { extract(f) } } label: { Label("Copy to the Mac…", systemImage: "square.and.arrow.up") }.disabled(chosen.isEmpty).help("Save a copy of this file")
                Button { machine.ejectDisc(drive) } label: { Label("Eject", systemImage: "eject") }.disabled(machine.discs[drive] == nil).help("Take the disc out")
            }
        }
        .dropDestination(for: URL.self) { u, _ in return drop(u) }
        .sheet(isPresented: Binding(get: { reading != nil }, set: { if !$0 { reading = nil } })) { TextSheet(title: reading?.name ?? "", text: reading?.text ?? "") }
        .alert("Discs", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("OK") {} } message: { Text(error ?? "") }
        .task(id: "\(machine.mediaNumber) \(drive) \(machine.isOn)") { await load() }
    }

    private func load() async {
        let d = drive
        guard let h = machine.host, let v = try? await h.answer({ s in Box(s.object("disc", ["drive": d])) }).value else { (files, info) = ([], [:]); return }
        info = v
        files = (v["files"] as? [JSON] ?? []).map {
            File(name: $0["name"] as? String ?? "", user: $0["user"] as? Int ?? 0, size: $0["size"] as? Int ?? 0, kind: $0["kind"] as? String ?? "", load: $0["load"] as? Int, entry: $0["entry"] as? Int,
                 readOnly: $0["readOnly"] as? Bool ?? false, hidden: $0["hidden"] as? Bool ?? false)
        }
        selection = selection.filter { s in files.contains { $0.id == s } }
    }
    @discardableResult
    private func ask(_ what: String, _ a: JSON = [:]) -> Any? {
        do {
            guard let h = machine.host else { return nil }
            let d = drive
            let r = try h.ask { try $0.command("disc", a.merging(["do": what, "drive": d]) { x, _ in x }) }
            Task { await load() }
            return r
        } catch { self.error = error.localizedDescription; return nil }
    }
    private func icon(_ f: File) -> String {
        if f.kind.contains("BASIC") { return "text.alignleft" }
        return f.kind == "Data" ? "doc" : "cpu"
    }
    private func run(_ f: File) { machine.type("\(drive == 1 ? "|b\n" : "")run\"\(f.name.lowercased())\n"); Windows.open(.console) }
    private func read(_ f: File) {
        guard f.kind.contains("BASIC") || f.kind == "Data" || f.kind.contains("Text") || f.kind.contains("ASCII") else { return error = "“\(f.name)” is code: run it, or copy it to the Mac." }
        if let r = ask("extract", ["file": f.name, "user": f.user, "text": true]) as? JSON { reading = (f.name, r["text"] as? String ?? "") }
    }
    private func extract(_ f: File) {
        let p = NSSavePanel()
        p.nameFieldStringValue = f.name
        guard p.runModal() == .OK, let u = p.url else { return }
        ask("extract", ["file": f.name, "user": f.user, "to": u.path])
    }
    private func delete(_ f: File) { ask("delete", ["file": f.name, "user": f.user]) }
    private func drop(_ urls: [URL]) -> Bool {
        for u in urls {
            if Machine.discTypes.contains(u.pathExtension.lowercased()) { machine.insert(u, drive: drive) } else if machine.discs[drive] != nil {
                ask("add", ["from": u.path, "tokenise": true])
            } else { return false }
        }
        return true
    }
}

struct TextSheet: View {
    let title: String, text: String
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.bold())
            ScrollView { Text(text).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(8) }
                .background(Color(nsColor: .textBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 6))
            HStack {
                Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(18).frame(width: 640, height: 480)
    }
}
