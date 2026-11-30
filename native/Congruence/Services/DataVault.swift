import Foundation

/// Tus datos fuera de la app: exportarlos a un archivo y volver a una copia
/// de seguridad.
///
/// Las copias ya se hacían solas —cada versión distinta que baja de la nube,
/// antes de entrar con la cuenta, antes de reiniciar finanzas, antes de
/// empezar de cero, y los archivos que no se pudieron leer—, pero no había
/// forma de verlas ni de usarlas sin abrir la carpeta a mano.
enum DataVault {
    enum Kind: String {
        case habits, tasks, finances, pillars, all

        var label: String {
            switch self {
            case .habits:   return "Hábitos"
            case .tasks:    return "Tareas y Diario"
            case .finances: return "Finanzas"
            case .pillars:  return "Pilares"
            case .all:      return "Todo"
            }
        }
    }

    struct Backup: Identifiable, Hashable {
        let url: URL
        let kind: Kind
        let date: Date
        /// Por qué existe: "antes de reiniciar", "no se pudo leer"…
        let reason: String?
        var id: String { url.path }

        var title: String {
            reason.map { "\(kind.label) · \($0)" } ?? kind.label
        }
    }

    enum VaultError: LocalizedError {
        case unreadable
        var errorDescription: String? { "No se pudo leer esta copia." }
    }

    static var folder: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Congruence/backups", isDirectory: true)
    }

    // MARK: - Listar

    /// Todas las copias, la más reciente primero.
    static func list(in dir: URL = folder) -> [Backup] {
        let fm = FileManager.default
        let claves: [URLResourceKey] = [.contentModificationDateKey, .isDirectoryKey]
        let urls = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: claves,
                                                options: [.skipsHiddenFiles])) ?? []
        return urls.compactMap { url -> Backup? in
            let valores = try? url.resourceValues(forKeys: Set(claves))
            let fecha = valores?.contentModificationDate ?? .distantPast
            let nombre = url.lastPathComponent
            if valores?.isDirectory == true {
                let motivo: String
                if nombre.hasPrefix("antes-de-entrar") { motivo = "antes de entrar con la cuenta" }
                else if nombre.hasPrefix("antes-de-empezar-de-cero") { motivo = "antes de empezar de cero" }
                else if nombre.hasPrefix("antes-de-restaurar") { motivo = "antes de restaurar otra copia" }
                else { return nil }
                return Backup(url: url, kind: .all, date: fecha, reason: motivo)
            }
            guard url.pathExtension == "json" else { return nil }
            if nombre.hasPrefix("corrupt-") {
                guard let kind = kind(ofFile: nombre) else { return nil }
                return Backup(url: url, kind: kind, date: fecha, reason: "archivo que no se pudo leer")
            }
            if nombre.hasPrefix("finances-antes-de-reiniciar-") {
                return Backup(url: url, kind: .finances, date: fecha, reason: "antes de reiniciar")
            }
            if nombre.hasPrefix("habits-") { return Backup(url: url, kind: .habits, date: fecha, reason: nil) }
            if nombre.hasPrefix("tasks-") { return Backup(url: url, kind: .tasks, date: fecha, reason: nil) }
            if nombre.hasPrefix("finances-") { return Backup(url: url, kind: .finances, date: fecha, reason: nil) }
            if nombre.hasPrefix("stats-") { return Backup(url: url, kind: .pillars, date: fecha, reason: nil) }
            return nil
        }
        .sorted { $0.date > $1.date }
    }

    /// De qué documento es un archivo suelto, por cómo termina su nombre.
    private static func kind(ofFile nombre: String) -> Kind? {
        if nombre.hasSuffix("habits.json") { return .habits }
        if nombre.hasSuffix("tasks.json") { return .tasks }
        if nombre.hasSuffix("finances.json") { return .finances }
        if nombre.hasSuffix("pillars.json") { return .pillars }
        return nil
    }

    // MARK: - Leer una copia

    static func readHabits(_ url: URL) throws -> HabitsDocument {
        let data = try Data(contentsOf: url)
        if let doc = try? JSONDecoder().decode(HabitsDocument.self, from: data) { return doc }
        // Formato anterior: sólo el arreglo de hábitos.
        if let lista = try? JSONDecoder().decode([Habit].self, from: data) { return HabitsDocument(habits: lista) }
        throw VaultError.unreadable
    }

    static func readTasks(_ url: URL) throws -> TasksDocument {
        guard let doc = try? JSONDecoder().decode(TasksDocument.self, from: Data(contentsOf: url)) else {
            throw VaultError.unreadable
        }
        return doc
    }

    static func readFinances(_ url: URL) throws -> FinancesDocument {
        guard let doc = try? JSONDecoder().decode(FinancesDocument.self, from: Data(contentsOf: url)) else {
            throw VaultError.unreadable
        }
        return doc
    }

    /// Los pilares llegan de dos formas: el archivo local `pillars.json`, o
    /// la copia de `stats_data` de la nube, donde van dentro de `pillars`.
    static func readPillars(_ url: URL) throws -> PillarsDocument {
        guard let data = try? Data(contentsOf: url) else { throw VaultError.unreadable }
        if let stats = try? JSONDecoder().decode([String: JSONValue].self, from: data),
           let dentro = stats["pillars"],
           let json = try? JSONEncoder().encode(dentro),
           let doc = try? JSONDecoder().decode(PillarsDocument.self, from: json) {
            return doc
        }
        if let doc = try? JSONDecoder().decode(PillarsDocument.self, from: data) { return doc }
        throw VaultError.unreadable
    }

    // MARK: - Restaurar

    /// Vuelve a una copia. Antes guarda cómo está todo ahora en
    /// `antes-de-restaurar-…`, así restaurar también se puede deshacer.
    ///
    /// Primero se lee todo y recién después se cambia algo: una copia a medio
    /// leer no deja la app con un documento sí y otro no.
    static func restore(_ backup: Backup, habits: HabitStore, tasks: TaskStore,
                        finances: FinanceStore, pillars: PillarStore) throws {
        var h: HabitsDocument?
        var t: TasksDocument?
        var f: FinancesDocument?
        var p: PillarsDocument?

        switch backup.kind {
        case .habits:   h = try readHabits(backup.url)
        case .tasks:    t = try readTasks(backup.url)
        case .finances: f = try readFinances(backup.url)
        case .pillars:  p = try readPillars(backup.url)
        case .all:
            let fm = FileManager.default
            func archivo(_ nombre: String) -> URL? {
                let url = backup.url.appendingPathComponent(nombre)
                return fm.fileExists(atPath: url.path) ? url : nil
            }
            if let u = archivo("habits.json") { h = try readHabits(u) }
            if let u = archivo("tasks.json") { t = try readTasks(u) }
            if let u = archivo("finances.json") { f = try readFinances(u) }
            if let u = archivo("pillars.json") { p = try readPillars(u) }
            if h == nil && t == nil && f == nil && p == nil { throw VaultError.unreadable }
        }

        snapshot(habits: habits, tasks: tasks, finances: finances, pillars: pillars)
        if let h { habits.restore(h) }
        if let t { tasks.restore(t) }
        if let f { finances.restore(f) }
        if let p { pillars.restore(p) }
    }

    /// Copia los cuatro archivos locales, tal cual están.
    @discardableResult
    static func snapshot(habits: HabitStore, tasks: TaskStore,
                         finances: FinanceStore, pillars: PillarStore) -> URL {
        let carpeta = folder.appendingPathComponent("antes-de-restaurar-\(stamp())", isDirectory: true)
        try? FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true)
        habits.backupFile(to: carpeta)
        tasks.backupFile(to: carpeta)
        finances.backupFile(to: carpeta)
        pillars.backupFile(to: carpeta)
        return carpeta
    }

    // MARK: - Exportar

    /// Todo en un solo JSON, con los mismos nombres que usa la nube.
    static func export(habits: HabitsDocument, tasks: TasksDocument,
                       finances: FinancesDocument, pillars: PillarsDocument) -> Data? {
        func objeto<T: Encodable>(_ valor: T) -> Any {
            guard let data = try? JSONEncoder().encode(valor),
                  let json = try? JSONSerialization.jsonObject(with: data) else { return NSNull() }
            return json
        }
        let todo: [String: Any] = [
            "app": "Congruence",
            "exportedAt": ISO8601DateFormatter().string(from: Date()),
            "habits_data": objeto(habits),
            "tasks_data": objeto(tasks),
            "finances_data": objeto(finances),
            "pillars": objeto(pillars)
        ]
        return try? JSONSerialization.data(withJSONObject: todo, options: [.prettyPrinted, .sortedKeys])
    }

    static func exportFileName() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return "Congruence-\(f.string(from: Date())).json"
    }

    private static func stamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }
}
