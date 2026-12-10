import Foundation
import Observation

@Observable
final class DiaryStore {
    private(set) var document: DiaryDocument

    @ObservationIgnored var onLocalChange: (() -> Void)?
    /// Cambió algo en el Diario: el hábito de escribir se pone al día.
    @ObservationIgnored var onNotesChange: (() -> Void)?

    private let fileURL: URL
    @ObservationIgnored private lazy var writer = DiskWriter(url: fileURL)

    /// El archivo local existía pero no se pudo leer. Mientras siga así este
    /// documento no se sube; la primera bajada con éxito lo repone.
    private(set) var isUntrusted = false
    /// La nube no tiene este documento: no hay nada que reponer ni que pisar.
    func trustLocal() { isUntrusted = false }

    /// Cuándo se escribió este documento en el disco por última vez. Es lo que
    /// el primer login compara contra la nube para decidir quién manda.
    var lastLocalWrite: Date? {
        writer.flush()
        return (try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.modificationDate] as? Date
    }

    /// Copia el archivo tal como está a `carpeta`. Se usa antes de entrar con
    /// la cuenta: si la nube va a ganar, lo local no se pierde.
    func backupFile(to carpeta: URL) {
        writer.flush()
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        try? FileManager.default.copyItem(
            at: fileURL, to: carpeta.appendingPathComponent(fileURL.lastPathComponent))
    }

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? DiaryStore.defaultFileURL()
        if let data = try? Data(contentsOf: self.fileURL),
           let doc = try? JSONDecoder().decode(DiaryDocument.self, from: data) {
            document = doc
        } else {
            document = .empty
            // Estaba pero no se entendió: se aparta en vez de pisarlo.
            if FileManager.default.fileExists(atPath: self.fileURL.path) {
                StoreRecovery.quarantine(self.fileURL)
                isUntrusted = true
            }
        }
    }

    private static func defaultFileURL() -> URL {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Congruence", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("tasks.json")
    }

    private func writeToDisk() {
        let copia = document
        writer.schedule { try? JSONEncoder().encode(copia) }
    }

    func commit() {
        writeToDisk()
        onLocalChange?()
    }

    func adoptRemote(_ remote: DiaryDocument) {
        // Llegó algo distinto: lo anotado para deshacer ya no vale.
        if remote != document { UndoCenter.shared.clear(self) }
        document = remote
        isUntrusted = false
        writeToDisk()
        onNotesChange?()
    }

    // MARK: - Deshacer y restaurar

    /// Anota cómo volver a `antes`. Al deshacer se anota el camino de vuelta,
    /// así ⇧⌘Z rehace.
    private func registerUndo(_ name: String, restoring antes: DiaryDocument) {
        UndoCenter.shared.register(self, name: name) { store in
            let actual = store.document
            store.document = antes
            store.commit()
            store.registerUndo(name, restoring: actual)
            store.onNotesChange?()
        }
    }

    /// Reemplaza todo por una copia guardada. Cuenta como cambio local: se
    /// guarda y se sube.
    func restore(_ doc: DiaryDocument) {
        UndoCenter.shared.clear(self)
        document = doc
        isUntrusted = false
        commit()
        onNotesChange?()
    }

    /// Un cambio cualquiera al documento, guardado, subido y con deshacer si
    /// lleva nombre. Lo usan las tareas.
    func edit(_ name: String?, _ change: (inout DiaryDocument) -> Void) {
        let antes = document
        change(&document)
        guard document != antes else { return }
        commit()
        if let name { registerUndo(name, restoring: antes) }
    }

    func toggleSound() {
        document.soundEnabled.toggle()
        commit()
    }

    // MARK: - Diario

    /// Las notas nuevas van arriba, como en la web.
    func addNote(title: String, content: String, on day: Date = Date()) {
        var notes = document.notes
        notes.insert(DiaryNote(title: title, content: content, on: day), at: 0)
        notes.sort { $0.createdAt > $1.createdAt }
        document.notes = notes
        commit()
        onNotesChange?()
    }

    /// Los días con una nota de verdad: una frase, no dos palabras sueltas.
    func diaryDays(minChars: Int = 25) -> Set<String> {
        Set(document.notes
            .filter { $0.content.trimmingCharacters(in: .whitespacesAndNewlines).count >= minChars }
            .map(\.day))
    }

    /// En qué terminó una nota: un paso, soltarlo, o una frase que te llevas.
    func setLanding(_ landing: NoteLanding?, for id: String?) {
        guard let id, let i = document.notes.firstIndex(where: { $0.id == id }) else { return }
        document.notes[i].landing = landing
        commit()
    }

    /// La nota que se acaba de terminar de escribir, para que en la lista
    /// aparezca asentándose como tinta. No se guarda.
    private(set) var settled: (id: String, at: Date)?

    func markSettled(_ id: String?) {
        guard let id else { return }
        settled = (id, Date())
    }

    /// Las notas de un día, la última primero.
    func notes(on day: Date) -> [DiaryNote] {
        let key = HabitDay.key(day)
        return document.notes
            .filter { $0.day == key }
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// Los días que tienen alguna nota, del más reciente al más viejo. Sirve
    /// para saltar al día anterior con algo escrito en vez de ir de a uno.
    func daysWithNotes() -> [Date] {
        var vistos = Set<String>()
        return document.notes
            .sorted { $0.createdAt > $1.createdAt }
            .compactMap { vistos.insert($0.day).inserted ? $0.dayDate : nil }
    }

    func updateNote(_ id: String, title: String, content: String) {
        var notes = document.notes
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[i].title = title
        notes[i].content = content
        notes[i].updatedAt = Date().timeIntervalSince1970 * 1000
        document.notes = notes
        commit()
        onNotesChange?()
    }

    func removeNote(_ id: String) {
        let antes = document
        document.notes.removeAll { $0.id == id }
        commit()
        registerUndo("Borrar nota", restoring: antes)
        onNotesChange?()
    }
}
