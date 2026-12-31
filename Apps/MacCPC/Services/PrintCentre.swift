import CPCKit
import Foundation
import Observation

/// Everything the CPC has printed, on paper.
@MainActor @Observable
final class PrintCentre {
    static let shared = PrintCentre()
    private(set) var bytes: [UInt8] = []
    private(set) var pages = Printout([])
    var settings = PrintSettings() { didSet { lay() } }
    @ObservationIgnored private var laying = false
    /// The CPC's own characters.
    @ObservationIgnored let font: [UInt8] = {
        guard let u = AppSettings.resource("roms/cpc464.rom"), let d = try? Data(contentsOf: u) else { return [] }
        return Array(d[(0x3800 + 256)..<0x4000])
    }()

    func print(_ b: [UInt8]) {
        bytes += b
        bytes.removeFirst(max(0, bytes.count - 4_000_000))
        guard !laying else { return }
        laying = true
        Task { try? await Task.sleep(for: .milliseconds(120)); laying = false; lay() }
    }
    private func lay() { pages = Printout(bytes, settings: settings) }
    func clear() { bytes = []; lay() }

    var pdf: Data { pages.pdf(font: font, title: "Printed by MacCPC") }
    func exportPDF() {
        Platform.save(as: "Printout.pdf") { [self] u in
            do { try pdf.write(to: u) } catch { Machine.shared.error = error.localizedDescription }
        }
    }
}
