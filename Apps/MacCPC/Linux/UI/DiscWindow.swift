import CPCKit
import CGtk
import Foundation

/// What's on the discs: files to look at, copy out, and add.
@MainActor
final class DiscWindow {
    private struct File: Sendable, Equatable { var name: String, user: Int, size: Int, kind: String, load: Int?, entry: Int?, readOnly: Bool, hidden: Bool }
    private struct Info: Sendable { var format: String?, free: Int?, tracks = 0, protected = false }
    private var m: Machine { .shared }
    private var drive = 0, files: [File] = [], info = Info()

    private let table = Table(), title = WindowTitle("Discs"), views = Stack(), line = Label("", style: "dim-label").xalign(0).ellipsize(), none = StatusPage(title: "No files").compact()
    private let empty = StatusPage(icon: "media-floppy-symbolic", title: "Drive A’s empty")
    private let run = Button(icon: "media-playback-start-symbolic").tooltip("Run this file on the CPC"), copy = Button(icon: "document-save-symbolic").tooltip("Save a copy of this file"), eject = Button(icon: "media-eject-symbolic").tooltip("Take the disc out")
    private lazy var protected = CheckButton("Write-protected") { [unowned self] in if $0 != info.protected { _ = ask("protect", ["on": $0]) } }

    static func make() -> Window {
        let d = DiscWindow(), w = d.window()
        w.keep(d)
        return w
    }
    private var letter: String { drive == 0 ? "A" : "B" }
    private var chosen: [File] { table.selectedRows.sorted().filter(files.indices.contains).map { files[$0] } }

    private func window() -> Window {
        let hex = { (v: Int?) in v.map { String(format: "&%04X", $0) } ?? "" }
        table.column("Name", expand: true) { [unowned self] in files[$0].name + (files[$0].hidden ? "  (hidden)" : "") }
        table.column("Kind", width: 130) { [unowned self] in files[$0].kind }
        table.column("Size", width: 60, alignRight: true) { [unowned self] in "\((files[$0].size + 1023) / 1024)K" }
        table.column("Loads at", width: 84, monospace: true) { [unowned self] in hex(files[$0].load) }
        table.column("Starts at", width: 84, monospace: true) { [unowned self] in hex(files[$0].entry) }
        table.column("User", width: 60, alignRight: true) { [unowned self] in "\(files[$0].user)" }
        table.onSelectionChanged { [unowned self] _ in buttons() }
        table.onActivate { [unowned self] in read(files[$0]) }
        table.onContextClick { [unowned self] x, y in
            guard let f = chosen.first else { return }
            contextMenu(table, x, y, [("Run on the CPC", { self.run(f) }), ("Read It", { self.read(f) }), ("Copy to the Computer…", { self.extract(f) }), ("", nil), ("Delete", { _ = self.ask("delete", ["file": f.name, "user": f.user]) })])
        }
        let put = Box(.horizontal, spacing: 8) {
            Button("Put In a Disc…") { [unowned self] in m.insertDisc(drive) }.style("pill")
            Button("New Disc…") { [unowned self] in m.newDisc(drive) }.style("pill")
        }.align(horizontal: GTK_ALIGN_CENTER)
        adw_status_page_set_child(empty.opaque, put.widget)
        views.add(empty, name: "empty").add(Box(.vertical) {
            Overlay(ScrolledWindow(table).expand()) { none }
            Separator()
            Box(.horizontal, spacing: 12) { line.expand(horizontal: true); protected }.margin(10)
        }, name: "files")
        run.onClicked { [unowned self] in if let f = chosen.first { run(f) } }
        copy.onClicked { [unowned self] in extract(chosen) }
        eject.onClicked { [unowned self] in m.ejectDisc(drive) }
        let which = ToggleGroup(["Drive A", "Drive B"]) { [unowned self] in drive = $0; load() }
        let w = toolWindow("Discs", 720, 480, header: HeaderBar(title: title).start(which).end(eject).end(copy).end(run), views)
        w.minimumSize(width: 640, height: 400)
        w.track { [unowned self] in
            _ = (m.mediaNumber, m.isOn, m.discs)
            load()
        }
        views.onDropFiles { [unowned self] u, _, _ in drop(u) }
        return w
    }
    private func buttons() {
        let n = chosen.count
        run.isEnabled = n == 1
        copy.isEnabled = n > 0
        eject.isEnabled = m.discs[drive] != nil
    }

    private func load() {
        let d = drive
        title.subtitle = m.discs[d]?.title ?? ""
        views.visible = m.discs[d] == nil ? "empty" : "files"
        empty.title = "Drive \(letter)’s empty"
        empty.detail = m.isOn ? "Drag a disc image here, or start with a new disc." : "Switch the CPC on first."
        empty.isEnabled = m.isOn
        Task { @MainActor in
            let r = try? await m.host?.answer { s -> ([File], Info) in
                let v = s.object("disc", ["drive": d])
                return ((v["files"] as? [JSON] ?? []).map {
                    File(name: $0["name"] as? String ?? "", user: $0["user"] as? Int ?? 0, size: $0["size"] as? Int ?? 0, kind: $0["kind"] as? String ?? "", load: $0["load"] as? Int, entry: $0["entry"] as? Int,
                         readOnly: $0["readOnly"] as? Bool ?? false, hidden: $0["hidden"] as? Bool ?? false)
                }, Info(format: v["format"] as? String, free: v["free"] as? Int, tracks: v["tracks"] as? Int ?? 0, protected: v["protected"] as? Bool ?? false))
            }
            guard d == drive else { return }
            let old = files
            (files, info) = r ?? ([], Info())
            if files != old { table.reload(count: files.count) }
            none.isVisible = files.isEmpty
            none.detail = info.free == nil ? "This disc’s in a form of its own, as some games’ are." : "Drag files here to put them on it."
            line.text = [info.format, info.free.map { "\($0)K free" }, "\(info.tracks) tracks"].compactMap(\.self).joined(separator: " · ")
            protected.isOn = info.protected
            buttons()
        }
    }
    private func ask(_ what: String, _ a: JSON = [:]) -> Any? {
        do {
            guard let h = m.host else { return nil }
            let d = drive
            let r = try h.ask { try $0.command("disc", a.merging(["do": what, "drive": d]) { x, _ in x }) }
            load()
            return r
        } catch { Ask.tell("Discs", error.localizedDescription); load(); return nil }
    }
    private func run(_ f: File) { m.type("\(drive == 1 ? "|b\n" : "")run\"\(f.name.lowercased())\n"); Windows.open(.console) }
    private func read(_ f: File) {
        guard f.kind.contains("BASIC") || f.kind == "Data" || f.kind.contains("Text") || f.kind.contains("ASCII") else { return Ask.tell("Discs", "“\(f.name)” is code: run it, or copy it to the computer.") }
        if let r = ask("extract", ["file": f.name, "user": f.user, "text": true]) as? JSON { TextDialog.show(f.name, r["text"] as? String ?? "", over: Windows.existing(.disc)) }
    }
    private func extract(_ f: File) { Platform.save(as: f.name) { [self] u in _ = ask("extract", ["file": f.name, "user": f.user, "to": u.path]) } }
    /// One after another.
    private func extract(_ l: [File]) {
        guard let f = l.first else { return }
        FileDialogs.save(FileKind(), suggestedName: f.name, title: nil) { [self] u in
            if let u { _ = ask("extract", ["file": f.name, "user": f.user, "to": u.path]) }
            extract(Array(l.dropFirst()))
        }
    }
    private func drop(_ urls: [URL]) -> Bool {
        for u in urls {
            if Machine.discTypes.contains(u.pathExtension.lowercased()) { m.insert(u, drive: drive) } else if m.discs[drive] != nil {
                _ = ask("add", ["from": u.path, "tokenise": true])
            } else { return false }
        }
        return true
    }
}

/// A file, to read.
@MainActor
enum TextDialog {
    static func show(_ title: String, _ text: String, over w: Window?) {
        let t = TextView(text: text, monospace: true).margins(10), copy = Button("Copy") { Clipboard.setText(text) }
        let d = Dialog(title: title, content: ToolbarView(content: ScrolledWindow(t).expand().style("view")).top(HeaderBar().start(copy)), width: 640, height: 480)
        d.present(over: w)
    }
}
