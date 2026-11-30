import Foundation

/// `TaskPriority` de la web: `null`, `"!"` o `"!!"`.
enum TaskPriority: String, CaseIterable, Hashable {
    case normal = ""
    case medium = "!"
    case high = "!!"

    var weight: Int {
        switch self {
        case .high: return 2
        case .medium: return 1
        case .normal: return 0
        }
    }

    var label: String {
        switch self {
        case .normal: return "Sin prioridad"
        case .medium: return "!"
        case .high: return "!!"
        }
    }
}

/// Qué tipo de tarea es, según cuánto mueve. Es lo que se elige al crearla y
/// lo que ordena la lista y el tablero: primero lo que da palanca, luego lo
/// que se hace sin pensar, al final lo secundario.
enum TaskTier: String, CaseIterable, Hashable {
    case key, easy, minor

    var label: String {
        switch self {
        case .key:   return "Prioritaria"
        case .easy:  return "No brain"
        case .minor: return "Secundaria"
        }
    }

    /// Lo que se lee debajo del nombre al elegir.
    var hint: String {
        switch self {
        case .key:   return "Lo que más palanca da"
        case .easy:  return "Rápida, sin pensar"
        case .minor: return "Puede esperar"
        }
    }

    var symbol: String {
        switch self {
        case .key:   return "bolt.fill"
        case .easy:  return "leaf.fill"
        case .minor: return "tray.fill"
        }
    }

    var hex: String {
        switch self {
        case .key:   return "#e05252"
        case .easy:  return "#4caf7d"
        case .minor: return "#7a8fa6"
        }
    }

    var weight: Int {
        switch self {
        case .key:   return 3
        case .easy:  return 2
        case .minor: return 1
        }
    }
}

/// Una prioridad de la semana o del mes: lo poco que mueve casi todo. No es
/// otra lista, es una marca sobre la tarea; se queda hasta que la terminas o
/// se la quitas.
enum TaskFocus: String, CaseIterable, Hashable {
    case week, month

    var label: String { self == .week ? "Semana" : "Mes" }
    var menuLabel: String { self == .week ? "Esta semana" : "Este mes" }
    /// Lo que se escribe al final de una línea para marcarla.
    var mark: String { self == .week ? "!s" : "!m" }

    /// "Llamar a Tom !s" → ("Llamar a Tom", .week).
    static func strip(_ text: String) -> (text: String, focus: TaskFocus?) {
        var elegido: TaskFocus?
        let palabras = text.split(separator: " ", omittingEmptySubsequences: false).filter { palabra in
            guard let f = allCases.first(where: { $0.mark == palabra.lowercased() }) else { return true }
            if elegido == nil { elegido = f }
            return false
        }
        guard elegido != nil else { return (text, nil) }
        return (palabras.joined(separator: " ").trimmingCharacters(in: .whitespaces), elegido)
    }

    private static let mondayCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        return cal
    }()

    /// Cuándo empezó el período que corre: el lunes, o el día 1.
    func periodStart(_ now: Date = Date()) -> Date {
        let cal = Self.mondayCalendar
        let parts: Set<Calendar.Component> = self == .week ? [.yearForWeekOfYear, .weekOfYear] : [.year, .month]
        return cal.date(from: cal.dateComponents(parts, from: now)) ?? now
    }
}

/// Las dos formas de ver las tareas.
enum TaskLayout: String, CaseIterable, Hashable {
    /// Como una nota: un título por grupo y una línea por tarea.
    case note
    case list, board

    var label: String {
        switch self {
        case .note:  return "Nota"
        case .list:  return "Lista"
        case .board: return "Tablero"
        }
    }

    var symbol: String {
        switch self {
        case .note:  return "text.alignleft"
        case .list:  return "list.bullet"
        case .board: return "rectangle.split.3x1"
        }
    }
}

/// Las tres columnas del tablero.
///
/// `completed` sigue siendo la verdad sobre si algo está hecho —es lo que
/// entiende la web—, y `inProgress` sólo separa lo empezado de lo que ni
/// arrancó. La web no conoce ese campo, pero tampoco lo pierde: su store
/// actualiza con `{...t, ...updates}`, así que lo que no entiende viaja
/// intacto de vuelta.
enum TaskColumn: String, CaseIterable, Hashable {
    case pending, doing, done

    var label: String {
        switch self {
        case .pending: return "Pendiente"
        case .doing:   return "En progreso"
        case .done:    return "Hecho"
        }
    }
}

/// Un paso dentro de una tarea grande.
struct Subtask: Identifiable, Hashable {
    var id: String
    var text: String
    var done: Bool

    init(text: String) {
        id = UUID().uuidString
        self.text = text
        done = false
    }

    init(id: String, text: String, done: Bool) {
        self.id = id
        self.text = text
        self.done = done
    }
}

/// Cada cuánto vuelve una tarea al completarla.
enum TaskRepeat: String, CaseIterable {
    case daily, weekly, monthly

    var label: String {
        switch self {
        case .daily:   return "Cada día"
        case .weekly:  return "Cada semana"
        case .monthly: return "Cada mes"
        }
    }

    /// La fecha siguiente. Si la tarea venía atrasada, la próxima no nace
    /// atrasada: se cuenta desde hoy.
    func next(after deadline: String?, today: Date = HabitDay.current()) -> String {
        let cal = Calendar.current
        let base = deadline.map(FinDate.date) ?? today
        let paso: DateComponents = switch self {
        case .daily:   DateComponents(day: 1)
        case .weekly:  DateComponents(day: 7)
        case .monthly: DateComponents(month: 1)
        }
        var proxima = cal.date(byAdding: paso, to: base) ?? base
        while HabitDay.key(proxima) < HabitDay.key(today) {
            proxima = cal.date(byAdding: paso, to: proxima) ?? proxima
        }
        return HabitDay.key(proxima)
    }
}

/// Una tarea. Se llama `TodoTask` y no `Task` porque `Task` ya existe en Swift
/// (el de la concurrencia) y chocaría en todos lados.
struct TodoTask: JSONRecord, Identifiable {
    var raw: [String: JSONValue]
    init(raw: [String: JSONValue]) { self.raw = raw }

    init(text: String, priority: TaskPriority, deadline: String?, groupId: String?) {
        raw = [:]
        id = UUID().uuidString
        self.text = text
        self.priority = priority
        self.deadline = deadline
        self.groupId = groupId
        completed = false
        set("completedAt", .null)
        set("createdAt", .number(Date().timeIntervalSince1970 * 1000))
    }

    var id: String { get { string("id") ?? "" } set { set("id", .string(newValue)) } }
    var text: String { get { string("text") ?? "" } set { set("text", .string(newValue)) } }

    var priority: TaskPriority {
        get { TaskPriority(rawValue: string("priority") ?? "") ?? .normal }
        set { set("priority", newValue == .normal ? .null : .string(newValue.rawValue)) }
    }
    var deadline: String? {
        get { string("deadline") }
        set { set("deadline", newValue.map(JSONValue.string) ?? .null) }
    }
    var groupId: String? {
        get { string("groupId") }
        set { set("groupId", newValue.map(JSONValue.string) ?? .null) }
    }
    var completed: Bool { get { bool("completed") ?? false } set { set("completed", .bool(newValue)) } }
    /// Milisegundos, como `Date.now()` en la web.
    var completedAt: Double? {
        get { double("completedAt") }
        set { set("completedAt", newValue.map(JSONValue.number) ?? .null) }
    }
    var createdAt: Double { double("createdAt") ?? 0 }

    /// Prioritaria, no brain o secundaria. `nil` es "por clasificar": las que
    /// vienen de antes, de la web o del diario. Una `!!` de antes cuenta como
    /// prioritaria. Al elegir, `priority` se ajusta para que la web la vea
    /// igual: prioritaria es `!!`, lo demás va sin marca.
    var tier: TaskTier? {
        get {
            if let t = string("tier").flatMap(TaskTier.init) { return t }
            return priority == .high ? .key : nil
        }
        set {
            set("tier", newValue.map { .string($0.rawValue) } ?? .null)
            if let newValue { priority = newValue == .key ? .high : .normal }
        }
    }

    /// Una prioritaria que lleva más de 3 días creada sin terminarse: cuántos.
    /// Una prioridad que no avanza es una señal, no un dato.
    func staleDays(now: Date = Date()) -> Int? {
        guard tier == .key, !completed, createdAt > 0 else { return nil }
        let dias = Int((now.timeIntervalSince1970 * 1000 - createdAt) / 86_400_000)
        return dias > 3 ? dias : nil
    }

    /// Prioridad de la semana o del mes. Campo propio de la app nativa; la
    /// web no lo conoce pero lo conserva.
    var focus: TaskFocus? {
        get { string("focus").flatMap(TaskFocus.init) }
        set { set("focus", newValue.map { .string($0.rawValue) } ?? .null) }
    }

    /// Para ordenar: lo sin clasificar va después de todo.
    var tierWeight: Int { tier?.weight ?? 0 }

    /// Si vuelve sola al completarla. Campo propio de la app nativa; la web
    /// lo conserva al editar pero no crea la siguiente.
    var repeats: TaskRepeat? {
        get { string("repeat").flatMap(TaskRepeat.init) }
        set { set("repeat", newValue.map { .string($0.rawValue) } ?? .null) }
    }

    /// La tarea que nació al completar ésta, para poder deshacerla.
    var nextId: String? {
        get { string("nextId") }
        set { set("nextId", newValue.map(JSONValue.string) ?? .null) }
    }

    /// Empezada pero no terminada. Sólo tiene sentido si no está completada.
    var inProgress: Bool {
        get { bool("inProgress") ?? false }
        set { set("inProgress", .bool(newValue)) }
    }

    /// El texto largo de la tarjeta: lo que escribes al abrirla.
    var notes: String {
        get { string("notes") ?? "" }
        set { set("notes", newValue.isEmpty ? .null : .string(newValue)) }
    }

    /// La nota del diario de la que salió, si salió de una. El puente entre
    /// diario y tareas existía en un solo sentido: escribías algo, se volvía
    /// tarea, y la tarea ya no recordaba de dónde venía.
    var fromNote: String? {
        get { string("fromNote") }
        set { set("fromNote", newValue.map(JSONValue.string) ?? .null) }
    }

    /// Los pasos de una tarea que en realidad son varias. "Propuesta nueva
    /// Anto" es una tarjeta y seis pasos; sin esto, o se escriben seis
    /// tarjetas que llenan la columna o una que no dice por dónde vas.
    var subtasks: [Subtask] {
        get {
            guard case let .array(items)? = raw["subtasks"] else { return [] }
            return items.compactMap { item in
                guard case let .object(o) = item,
                      case let .string(id)? = o["id"],
                      case let .string(text)? = o["text"] else { return nil }
                var done = false
                if case let .bool(b)? = o["done"] { done = b }
                return Subtask(id: id, text: text, done: done)
            }
        }
        set {
            set("subtasks", newValue.isEmpty ? .null : .array(newValue.map {
                .object(["id": .string($0.id), "text": .string($0.text), "done": .bool($0.done)])
            }))
        }
    }

    /// Posición elegida a mano dentro de su columna del tablero. Sólo existe
    /// si arrastraste algo: hasta entonces la columna se ordena por prioridad.
    /// La web no lo conoce pero no lo pierde.
    var sort: Double? {
        get { double("sort") }
        set { set("sort", newValue.map(JSONValue.number) ?? .null) }
    }

    /// El lugar de la línea dentro de su grupo en la vista Nota. Es propio de
    /// esa vista: `sort` es del tablero y ordena columnas enteras.
    var noteOrder: Double? {
        get { double("noteOrder") }
        set { set("noteOrder", newValue.map(JSONValue.number) ?? .null) }
    }

    var column: TaskColumn {
        if completed { return .done }
        return inProgress ? .doing : .pending
    }
}

struct TaskGroup: JSONRecord, Identifiable {
    var raw: [String: JSONValue]
    init(raw: [String: JSONValue]) { self.raw = raw }

    init(name: String, color: String) {
        raw = [:]
        id = UUID().uuidString
        self.name = name
        self.color = color
    }

    var id: String { get { string("id") ?? "" } set { set("id", .string(newValue)) } }
    var name: String { get { string("name") ?? "" } set { set("name", .string(newValue)) } }
    var color: String { get { string("color") ?? "#3aada8" } set { set("color", .string(newValue)) } }
}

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

/// Exactamente lo que guarda la columna `tasks_data`.
struct TasksDocument: JSONRecord {
    var raw: [String: JSONValue]
    init(raw: [String: JSONValue]) { self.raw = raw }

    var tasks: [TodoTask] {
        get { RecordCache.array(raw["tasks"]) }
        set { raw["tasks"] = newValue.json }
    }
    var groups: [TaskGroup] {
        get { RecordCache.array(raw["groups"]) }
        set { raw["groups"] = newValue.json }
    }
    var notes: [DiaryNote] {
        get { RecordCache.array(raw["notes"]) }
        set { raw["notes"] = newValue.json }
    }
    var soundEnabled: Bool {
        get { bool("soundEnabled") ?? true }
        set { set("soundEnabled", .bool(newValue)) }
    }

    /// Los grupos con los que arranca la web.
    static let defaultGroups: [(String, String, String)] = [
        ("personal", "Personal", "#3aada8"),
        ("trabajo", "Trabajo", "#5b8dd9"),
        ("salud", "Salud", "#8fbb5a"),
        ("proyectos", "Proyectos", "#c8920a")
    ]

    static let groupPalette = [
        "#e05252", "#e07d3c", "#c8920a", "#8fbb5a", "#4caf7d",
        "#3aada8", "#5b8dd9", "#7c6fcd", "#d95b8a", "#7a8fa6"
    ]

    static var empty: TasksDocument {
        var doc = TasksDocument(raw: [:])
        doc.tasks = []
        doc.groups = defaultGroups.map { id, name, color in
            var g = TaskGroup(name: name, color: color)
            g.id = id
            return g
        }
        doc.notes = []
        doc.soundEnabled = true
        return doc
    }
}
