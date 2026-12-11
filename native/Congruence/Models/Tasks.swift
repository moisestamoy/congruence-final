import Foundation

/// `TaskPriority` de la web: `null`, `"!"` o `"!!"`. En la app nativa sólo
/// se distingue "importante" o no; lo que vino con `!!` se respeta.
enum TaskPriority: String, CaseIterable, Hashable {
    case normal = ""
    case medium = "!"
    case high = "!!"
}

/// Una tarea. Se llama `TodoTask` y no `Task` porque `Task` ya existe en Swift
/// (el de la concurrencia) y chocaría en todos lados.
///
/// Es su JSON original: lo que la app no usa (`inProgress`, `tier`, `sort`,
/// `fromNote`… de la versión anterior) viaja intacto.
struct TodoTask: JSONRecord, Identifiable {
    var raw: [String: JSONValue]
    init(raw: [String: JSONValue]) { self.raw = raw }

    init(text: String, deadline: String? = nil, time: String? = nil,
         groupId: String? = nil, important: Bool = false, someday: Bool = false) {
        raw = [:]
        id = UUID().uuidString
        self.text = text
        self.deadline = deadline
        self.groupId = groupId
        self.important = important
        completed = false
        set("completedAt", .null)
        set("createdAt", .number(Date().timeIntervalSince1970 * 1000))
        self.time = time
        self.someday = someday
    }

    var id: String { get { string("id") ?? "" } set { set("id", .string(newValue)) } }
    var text: String { get { string("text") ?? "" } set { set("text", .string(newValue)) } }

    var priority: TaskPriority {
        get { TaskPriority(rawValue: string("priority") ?? "") ?? .normal }
        set { set("priority", newValue == .normal ? .null : .string(newValue.rawValue)) }
    }

    /// Importante: lo que la web marca con `!` o `!!`, o lo que la versión
    /// anterior llamaba "prioritaria".
    var important: Bool {
        get { priority != .normal || string("tier") == "key" }
        set {
            priority = newValue ? (priority == .normal ? .medium : priority) : .normal
            if !newValue, string("tier") == "key" { set("tier", .null) }
        }
    }

    /// AAAA-MM-DD, como en la web.
    var deadline: String? {
        get { string("deadline").flatMap { $0.isEmpty ? nil : $0 } }
        set { set("deadline", newValue.map(JSONValue.string) ?? .null) }
    }
    /// "HH:mm". Campo propio de la app nativa; la web lo conserva.
    var time: String? {
        get { string("time").flatMap { $0.isEmpty ? nil : $0 } }
        set { set("time", newValue.map(JSONValue.string)) }
    }
    /// "Algún día": sin fecha a propósito, aparte de lo que todavía no se
    /// fechó.
    var someday: Bool {
        get { bool("someday") ?? false }
        set { set("someday", newValue ? .bool(true) : nil) }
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

    /// El texto largo: lo que escribes al abrirla.
    var notes: String {
        get { string("notes") ?? "" }
        set { set("notes", newValue.isEmpty ? nil : .string(newValue)) }
    }

    /// El hábito en el que se convirtió, si se convirtió en uno.
    var habitId: String? {
        get { string("habitId") }
        set { set("habitId", newValue.map(JSONValue.string)) }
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

    /// Los colores que toman los grupos nuevos, en orden.
    static let palette = ["#3aada8", "#818cf8", "#f472b6", "#f59e0b", "#34d399", "#60a5fa", "#f87171"]

    var id: String { get { string("id") ?? "" } set { set("id", .string(newValue)) } }
    var name: String { get { string("name") ?? "" } set { set("name", .string(newValue)) } }
    var color: String { get { string("color") ?? "#3aada8" } set { set("color", .string(newValue)) } }
}

extension DiaryDocument {
    var tasks: [TodoTask] {
        get { RecordCache.array(raw["tasks"]) }
        set { raw["tasks"] = newValue.json }
    }
    var groups: [TaskGroup] {
        get { RecordCache.array(raw["groups"]) }
        set { raw["groups"] = newValue.json }
    }
}

/// Dónde cae una tarea abierta según su fecha. Es lo que ordena la lista:
/// cambia la fecha y la tarea se mueve sola de grupo.
enum TaskBucket: Int, CaseIterable, Identifiable {
    case overdue, today, tomorrow, week, later, undated, someday

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .overdue:  return "Atrasadas"
        case .today:    return "Hoy"
        case .tomorrow: return "Mañana"
        case .week:     return "Próximos 7 días"
        case .later:    return "Más adelante"
        case .undated:  return "Sin fecha"
        case .someday:  return "Algún día"
        }
    }

    static func of(_ task: TodoTask, today: Date = HabitDay.current(),
                   calendar: Calendar = .current) -> TaskBucket {
        if task.someday { return .someday }
        guard let d = task.deadline else { return .undated }
        let hoy = HabitDay.key(today)
        if d < hoy { return .overdue }
        if d == hoy { return .today }
        let base = calendar.startOfDay(for: today)
        func key(_ n: Int) -> String { HabitDay.key(calendar.date(byAdding: .day, value: n, to: base)!) }
        if d == key(1) { return .tomorrow }
        if d <= key(7) { return .week }
        return .later
    }
}

/// Cómo se nombra una fecha en una fila: "Hoy", "Mañana", "Viernes",
/// "15 dic", "Venció ayer".
enum TaskDateLabel {
    static func text(_ key: String, today: Date = HabitDay.current(),
                     calendar: Calendar = .current) -> String {
        let base = calendar.startOfDay(for: today)
        let fecha = calendar.startOfDay(for: FinDate.date(key))
        let dias = calendar.dateComponents([.day], from: base, to: fecha).day ?? 0
        switch dias {
        case 0: return "Hoy"
        case 1: return "Mañana"
        case -1: return "Venció ayer"
        case ..<(-1): return "Venció hace \(-dias) días"
        case 2...6: return DateFormatter.es("EEEE").string(from: fecha).sentenceCased
        default:
            let mismoAño = calendar.component(.year, from: fecha) == calendar.component(.year, from: base)
            return DateFormatter.es(mismoAño ? "d MMM" : "d MMM yyyy").string(from: fecha)
                .replacingOccurrences(of: ".", with: "")
        }
    }
}
