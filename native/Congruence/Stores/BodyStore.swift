import Foundation
import Observation

/// Peso, medidas y alimentación: se guardan en `body.json` y viajan dentro de
/// `stats_data.body`.
@Observable
final class BodyStore {
    private(set) var document: BodyDocument

    /// Después de cada cambio hecho acá (no de los que llegan de la nube).
    @ObservationIgnored var onLocalChange: (() -> Void)?

    private let fileURL: URL
    @ObservationIgnored private lazy var writer = DiskWriter(url: fileURL)

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Congruence", isDirectory: true).appendingPathComponent("body.json")
        try? FileManager.default.createDirectory(at: self.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: self.fileURL),
           let v = try? JSONDecoder().decode(JSONValue.self, from: data), let doc = BodyDocument(json: v) {
            document = doc
        } else {
            document = .empty
        }
    }

    func backupFile(to carpeta: URL) {
        writer.flush()
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        try? FileManager.default.copyItem(at: fileURL, to: carpeta.appendingPathComponent(fileURL.lastPathComponent))
    }

    private func writeToDisk() {
        let copia = document.json
        writer.schedule { try? JSONEncoder().encode(copia) }
    }

    private func change(_ edit: (inout BodyDocument) -> Void) {
        var d = document
        edit(&d)
        guard d != document else { return }
        document = d
        writeToDisk()
        onLocalChange?()
    }

    /// Lo que llega de la nube, ya mezclado con lo de acá: se guarda y NO avisa.
    func adoptRemote(_ merged: BodyDocument) {
        guard merged != document else { return }
        document = merged
        writeToDisk()
    }

    func setWeight(_ kg: Double?, on day: String) { change { $0.setWeight(kg, on: day) } }
    func setMeasures(_ values: [String: Double], on day: String) { change { $0.setMeasures(values, on: day) } }
    func setFood(_ food: BodyDocument.Food, on day: String) { change { $0.setFood(food, on: day) } }
    func setGoal(_ key: String, _ value: Double?) { change { $0.setGoal(key, value) } }
}
