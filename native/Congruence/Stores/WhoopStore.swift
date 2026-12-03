import Foundation
import Observation

/// Lo que llega de WHOOP, tal como lo deja la nube en `stats_data.whoop`.
/// Solo lectura: la app nunca escribe estos datos.
@Observable
final class WhoopStore {
    private(set) var days: [String: WhoopDay] = [:]
    private(set) var updatedAt: Date?
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private var raw: JSONValue?

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Congruence", isDirectory: true).appendingPathComponent("whoop.json")
        if let d = try? Data(contentsOf: self.fileURL), let v = try? JSONDecoder().decode(JSONValue.self, from: d) {
            raw = v
            read(v)
        }
    }

    var isConnected: Bool { !days.isEmpty }

    func day(_ key: String) -> WhoopDay? { days[key] }

    private func read(_ v: JSONValue) {
        days = WhoopDay.days(in: v)
        if case .object(let o) = v { updatedAt = WhoopDay.date(o["updatedAt"]) }
    }

    /// Lo que trajo la nube. Si es lo mismo que ya había, no pasa nada.
    func adopt(_ whoop: JSONValue?) {
        guard let whoop, whoop != raw else { return }
        raw = whoop
        read(whoop)
        if let d = try? JSONEncoder().encode(whoop) {
            try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: fileURL, options: .atomic)
        }
        onChange?()
    }
}
