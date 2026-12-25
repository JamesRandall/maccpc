import AppKit
import CPCKit
import SwiftUI

/// A tape, disc or program of the user's own.
struct Game: Identifiable, Codable, Equatable {
    var id = UUID()
    var path: String
    var title: String
    /// What it is: tape, disc, snapshot, basic, binary or source.
    var kind = ""
    var added = Date()
    var lastPlayed: Date?
    var url: URL { URL(fileURLWithPath: path) }
    var exists: Bool { FileManager.default.fileExists(atPath: path) }
    var classic: Classic? { Classic.matching(title: title) }
    var kindName: String {
        switch kind {
        case "tape": "Tape"
        case "disc": "Disc"
        case "snapshot": "Snapshot"
        case "basic": "BASIC"
        case "binary", "source": "Machine code"
        default: ""
        }
    }
}

/// A program that comes with MacCPC.
struct Included: Identifiable {
    let file: String, title: String, detail: String, about: String, hue: Double
    var id: String { file }
    var url: URL? { AppSettings.resource("programs/\(file)") }
    static let all: [Included] = [
        .init(file: "Copper.asm", title: "Copper", detail: "Demo · machine code", about: "Colour bars, a scroller and a tune: what the screen and sound chips do when they’re pushed. Open it in the debugger to see how.", hue: 0.07),
        .init(file: "Meteors.asm", title: "Meteors", detail: "Game · machine code", about: "Dodge and shoot. Joystick, or the cursor keys and space.", hue: 0.62),
        .init(file: "Adder.bas", title: "Adder", detail: "Game · BASIC", about: "Eat, grow, and don’t bite yourself. Cursor keys or the joystick.", hue: 0.36),
        .init(file: "Invention.bas", title: "Invention", detail: "Music · BASIC", about: "Bach’s two-part Invention in C on the sound chip, with the notes drawn as they’re played.", hue: 0.8),
        .init(file: "Spirals.bas", title: "Spirals", detail: "Drawing · BASIC", about: "Curves from a spinning wheel, a new one each time.", hue: 0.52),
    ]
}

/// The user's games. It only knows about files they've shown it: nothing's
/// downloaded.
@MainActor @Observable
final class GameLibrary {
    static let shared = GameLibrary()
    private(set) var games: [Game] = []
    private(set) var adding = false
    @ObservationIgnored private let file = AppSettings.folder.appendingPathComponent("Library.json")
    @ObservationIgnored private let covers = AppSettings.folder("Covers")
    @ObservationIgnored private var coverCache: [UUID: NSImage] = [:]

    init() {
        if let d = try? Data(contentsOf: file), let g = try? JSONDecoder().decode([Game].self, from: d) { games = g }
    }
    private func save() { try? JSONEncoder().encode(games).write(to: file, options: .atomic) }

    /// "Roland_on_the_Ropes (UK) (1984) (Side A)" is Roland on the Ropes (Side A).
    nonisolated static func tidy(_ name: String) -> String {
        var s = name.replacingOccurrences(of: "_", with: " ")
        let disc = s.range(of: #"\((disc|disk|side|tape|part) ?([a-d]|\d+)\b[^)]*\)"#, options: [.regularExpression, .caseInsensitive]).map { String(s[$0]) }
        s = s.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
        // "Legend, The" is The Legend.
        s = s.replacingOccurrences(of: #"^(.*), (The|A|An)\b(.*)$"#, with: "$2 $1$3", options: .regularExpression)
        if s == s.lowercased(), !s.contains(" ") { s = s.replacingOccurrences(of: "-", with: " ") }
        if s == s.lowercased() { s = s.capitalized }
        s = s.trimmingCharacters(in: .whitespaces)
        return (s.isEmpty ? name : s) + (disc.map { " " + $0 } ?? "")
    }

    nonisolated private static func read(_ u: URL) -> Game? {
        guard let d = try? CPC.command("look", ["path": u.path]) as? [String: Any] else { return nil }
        return Game(path: u.path, title: tidy(u.deletingPathExtension().lastPathComponent), kind: d["kind"] as? String ?? "")
    }

    nonisolated private static func files(in urls: [URL]) -> [URL] {
        var found: [URL] = []
        for u in urls {
            var dir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: u.path, isDirectory: &dir) else { continue }
            if dir.boolValue {
                let e = FileManager.default.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
                // (In a folder, a WAV's as likely to be music, and source part of something bigger.)
                while let f = e?.nextObject() as? URL { if !["wav", "asm", "z80", "s"].contains(f.pathExtension.lowercased()) { found.append(f) } }
            } else { found.append(u) }
        }
        return found.filter { Machine.mediaTypes.contains($0.pathExtension.lowercased()) }
    }

    /// Adds files, or everything in folders.
    func add(_ urls: [URL]) async -> Int {
        adding = true
        defer { adding = false }
        let known = Set(games.map(\.path))
        let new = await Task.detached { Self.files(in: urls).filter { !known.contains($0.path) }.compactMap(Self.read) }.value
        games += new
        games.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        save()
        return new.count
    }

    func remove(_ g: Game) { games.removeAll { $0.id == g.id }; setCover(g, nil); save() }
    func rename(_ g: Game, _ title: String) { change(g.id) { $0.title = title } }
    private func change(_ id: UUID, _ f: (inout Game) -> Void) {
        guard let i = games.firstIndex(where: { $0.id == id }) else { return }
        f(&games[i])
        save()
    }

    func played(_ u: URL, kind: String) {
        // (What comes with the app has its own shelf.)
        guard !Included.all.contains(where: { $0.url == u }) else { return }
        if !games.contains(where: { $0.path == u.path }) {
            games.append(Game(path: u.path, title: Self.tidy(u.deletingPathExtension().lastPathComponent), kind: kind))
            games.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
        if let g = games.first(where: { $0.path == u.path }) { change(g.id) { $0.lastPlayed = .now } }
    }
    func title(for u: URL) -> String { games.first { $0.path == u.path }?.title ?? Self.tidy(u.deletingPathExtension().lastPathComponent) }
    func owned(_ c: Classic) -> Game? { games.first { $0.classic?.id == c.id && $0.exists } }
    var recent: [Game] { games.filter { $0.lastPlayed != nil && $0.exists }.sorted { $0.lastPlayed! > $1.lastPlayed! } }

    // MARK: Covers

    private func coverURL(_ g: Game) -> URL { covers.appendingPathComponent("\(g.id).png") }
    /// Their own picture, or one beside the file with its name (or "cover").
    func cover(_ g: Game) -> NSImage? {
        if let c = coverCache[g.id] { return c }
        let folder = g.url.deletingLastPathComponent(), name = g.url.deletingPathExtension().lastPathComponent
        let places = [coverURL(g)] + ["png", "jpg", "jpeg"].flatMap { [folder.appendingPathComponent("\(name).\($0)"), folder.appendingPathComponent("cover.\($0)")] }
        guard let i = places.lazy.compactMap({ NSImage(contentsOf: $0) }).first else { return nil }
        coverCache[g.id] = i
        return i
    }
    func setCover(_ g: Game, _ i: NSImage?) {
        coverCache[g.id] = i
        if let i, let t = i.tiffRepresentation, let png = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) { try? png.write(to: coverURL(g)) } else { try? FileManager.default.removeItem(at: coverURL(g)) }
        games = games
    }
}
