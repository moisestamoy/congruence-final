import Foundation

/// Lo que se hace con lo que se escribió, para que no quede en desahogo.
struct NoteLanding: Equatable {
    enum Kind: String { case step, release, takeaway }
    var kind: Kind
    var text: String

    /// La línea que se lee al pie de la nota.
    var line: String {
        switch kind {
        case .step:     return "Paso: \(text)"
        case .release:  return "Soltado"
        case .takeaway: return text
        }
    }

    var symbol: String {
        switch kind {
        case .step:     return "arrow.right"
        case .release:  return "wind"
        case .takeaway: return "quote.opening"
        }
    }
}

/// Una nota del diario.
struct DiaryNote: JSONRecord, Identifiable {
    var raw: [String: JSONValue]
    init(raw: [String: JSONValue]) { self.raw = raw }

    /// `on` permite fechar la nota en el día que estés mirando, no en hoy.
    init(title: String, content: String, on day: Date = Date()) {
        raw = [:]
        let now = Self.stamp(for: day)
        id = UUID().uuidString
        self.title = title
        self.content = content
        set("createdAt", .number(now))
        set("updatedAt", .number(now))
    }

    var id: String { get { string("id") ?? "" } set { set("id", .string(newValue)) } }
    var title: String { get { string("title") ?? "" } set { set("title", .string(newValue)) } }
    var content: String { get { string("content") ?? "" } set { set("content", .string(newValue)) } }
    var createdAt: Double { double("createdAt") ?? 0 }
    var updatedAt: Double { get { double("updatedAt") ?? 0 } set { set("updatedAt", .number(newValue)) } }

    var date: Date { Date(timeIntervalSince1970: createdAt / 1000) }

    /// El día al que pertenece, con el mismo corte de las 5 de la mañana que
    /// los hábitos: lo escrito a la una de la madrugada es todavía de ayer.
    /// Antes se agrupaba por fecha de calendario, y esa nota aparecía en un
    /// día que no había empezado y le marcaba el hábito del Diario a mañana.
    var dayDate: Date { HabitDay.current(date) }
    var day: String { HabitDay.key(dayDate) }

    /// En qué aterrizó lo escrito. Campo propio de la app nativa.
    var landing: NoteLanding? {
        get {
            guard let o = raw["landing"]?.objectValue,
                  let kind = o["kind"]?.stringValue.flatMap(NoteLanding.Kind.init) else { return nil }
            return NoteLanding(kind: kind, text: o["text"]?.stringValue ?? "")
        }
        set {
            if let newValue {
                raw["landing"] = .object(["kind": .string(newValue.kind.rawValue), "text": .string(newValue.text)])
            } else {
                raw.removeValue(forKey: "landing")
            }
        }
    }

    /// Si escribes en un día pasado, la nota se fecha a mediodía de ese día;
    /// si es hoy, lleva la hora real. Así una nota de ayer queda en ayer sin
    /// inventar una hora exacta que nadie vivió.
    private static func stamp(for day: Date) -> Double {
        let cal = Calendar.current
        // "Hoy" es el día del calendario o el día de hábitos en curso (de
        // madrugada el Diario sigue en ayer): en los dos casos, la hora real.
        if cal.isDateInToday(day) || HabitDay.key(day) == HabitDay.key(HabitDay.current()) {
            return Date().timeIntervalSince1970 * 1000
        }
        let noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
        return noon.timeIntervalSince1970 * 1000
    }
}

/// Lo que guarda la columna `tasks_data`. El nombre viene de cuando el Diario
/// compartía documento con las tareas: la app ya no las muestra ni las toca,
/// pero lo que haya en `tasks` y `groups` viaja intacto en `raw`.
struct DiaryDocument: JSONRecord {
    var raw: [String: JSONValue]
    init(raw: [String: JSONValue]) { self.raw = raw }

    var notes: [DiaryNote] {
        get { RecordCache.array(raw["notes"]) }
        set { raw["notes"] = newValue.json }
    }
    var soundEnabled: Bool {
        get { bool("soundEnabled") ?? true }
        set { set("soundEnabled", .bool(newValue)) }
    }

    static var empty: DiaryDocument {
        var doc = DiaryDocument(raw: [:])
        // La web espera encontrar las dos listas, aunque estén vacías.
        doc.raw["tasks"] = .array([])
        doc.raw["groups"] = .array([])
        doc.notes = []
        doc.soundEnabled = true
        return doc
    }
}
