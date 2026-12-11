import Foundation

/// Los mismos seis ejes que la web (`IdentityAxis` en src/types/index.ts).
enum IdentityAxis: String, CaseIterable, Hashable {
    case physical, emotional, vision, standards, growth, environment

    var label: String {
        switch self {
        case .physical:    return "Físico"
        case .emotional:   return "Emocional"
        case .vision:      return "Visión"
        case .standards:   return "Disciplina"
        case .growth:      return "Crecimiento"
        case .environment: return "Entorno"
        }
    }
}

enum HabitKind: String, Codable, Hashable {
    case boolean
    case numeric
}

/// `rest` = descanso planificado, `emergency` = imprevisto. Un día en pausa no
/// cuenta ni a favor ni en contra: es la regla de gracia de la app.
enum LogStatus: String, Hashable {
    case completed, rest, emergency
}

struct HabitLog: Codable, Hashable {
    var date: String
    var completed: Bool
    var value: Double?
    var pauseReason: String?
    /// Guardado como vino: si la web usa un estado que la nativa no conoce, no
    /// se pierde al volver a escribir.
    var statusRaw: String?
    var extras: [String: JSONValue] = [:]

    var status: LogStatus? {
        get { statusRaw.flatMap(LogStatus.init(rawValue:)) }
        set { statusRaw = newValue?.rawValue }
    }

    var isPaused: Bool { status == .rest || status == .emergency }

    /// El motivo que deja un día de mínimos en los hábitos que pone en descanso.
    static let minimumReason = "Día de mínimos"
    var isMinimumPause: Bool { isPaused && pauseReason == HabitLog.minimumReason }

    init(date: String, completed: Bool, value: Double? = nil,
         status: LogStatus? = nil, pauseReason: String? = nil) {
        self.date = date
        self.completed = completed
        self.value = value
        self.statusRaw = status?.rawValue
        self.pauseReason = pauseReason
    }

    private static let known: Set<String> = ["date", "completed", "value", "status", "pauseReason"]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        date = try c.decodeIfPresent(String.self, forKey: AnyKey("date")) ?? ""
        completed = try c.decodeIfPresent(Bool.self, forKey: AnyKey("completed")) ?? false
        value = try? c.decodeIfPresent(Double.self, forKey: AnyKey("value"))
        statusRaw = try? c.decodeIfPresent(String.self, forKey: AnyKey("status"))
        pauseReason = try? c.decodeIfPresent(String.self, forKey: AnyKey("pauseReason"))
        extras = try c.extras(excluding: Self.known)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        try c.encode(date, forKey: AnyKey("date"))
        try c.encode(completed, forKey: AnyKey("completed"))
        try c.encodeIfPresent(value, forKey: AnyKey("value"))
        try c.encodeIfPresent(statusRaw, forKey: AnyKey("status"))
        try c.encodeIfPresent(pauseReason, forKey: AnyKey("pauseReason"))
        try c.encodeExtras(extras)
    }
}

/// Mismo formato que `Habit` en la web. Todo campo desconocido va a `extras`
/// y se devuelve intacto: la nativa nunca borra algo que no entiende.
struct Habit: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var subtitle: String?
    var type: HabitKind
    var goal: Double
    var unit: String?
    var color: String
    var icon: String?
    var identityAxisRaw: String?
    var logs: [String: HabitLog]
    var archived: Bool?
    var isDemo: Bool?
    var extras: [String: JSONValue] = [:]
    /// Marcas que no se pudieron leer (una fecha que no es texto, por
    /// ejemplo), tal cual vinieron. Antes una sola marca rota hacía descartar
    /// todo el historial del hábito, y la siguiente subida lo borraba de la
    /// nube. Ahora se guardan y se devuelven intactas.
    var unreadableLogs: [String: JSONValue] = [:]
    /// `logs` entero cuando no vino como un objeto.
    var unreadableLogsValue: JSONValue?

    var identityAxis: IdentityAxis? {
        get { identityAxisRaw.flatMap(IdentityAxis.init(rawValue:)) }
        set { identityAxisRaw = newValue?.rawValue }
    }

    var isArchived: Bool { archived == true }

    /// Cuántas veces por semana hay que cumplirlo. `nil` es todos los días,
    /// que es como se comportaron siempre.
    ///
    /// Vive en `extras`, así que la web lo conserva sin conocerlo: su store
    /// actualiza con `{...h, ...updates}` y los campos que no entiende viajan
    /// intactos. Eso sí: la web no lo interpreta, así que allá el hábito se
    /// sigue pidiendo todos los días.
    var weeklyTarget: Int? {
        get {
            guard case let .number(n)? = extras["weeklyTarget"], n >= 1, n <= 6 else { return nil }
            return Int(n)
        }
        set {
            if let newValue, (1...6).contains(newValue) {
                extras["weeklyTarget"] = .number(Double(newValue))
            } else {
                extras.removeValue(forKey: "weeklyTarget")
            }
        }
    }

    var isDaily: Bool { weeklyTarget == nil }

    /// Se pide aun en un día de mínimos. Vive en `extras`, como la frecuencia.
    var isEssential: Bool { extras["essential"] == .bool(true) }

    /// El día desde el que existe (`yyyy-MM-dd`). Los hábitos de antes no lo
    /// tienen y se comportan como siempre. Vive en `extras`: la web lo
    /// conserva sin conocerlo.
    var since: String? {
        get { extras["since"]?.stringValue }
        set {
            if let newValue { extras["since"] = .string(newValue) }
            else { extras.removeValue(forKey: "since") }
        }
    }

    /// Se cumple solo al escribir en el Diario. `diarySince` es el día desde
    /// el que cuenta: las notas viejas no fabrican historial hacia atrás.
    var isDiary: Bool { extras["source"]?.stringValue == "diary" }

    var diarySince: String? { extras["diarySince"]?.stringValue }

    mutating func setDiary(_ on: Bool, since day: String) {
        if on {
            extras["source"] = .string("diary")
            if diarySince == nil { extras["diarySince"] = .string(day) }
        } else {
            extras.removeValue(forKey: "source")
            extras.removeValue(forKey: "diarySince")
        }
    }

    /// El pilar al que sirve, si es la acción mínima de alguno. Mismo campo
    /// `pillar` que la web; vive en `extras` como la frecuencia.
    var pillar: PillarId? {
        get { extras["pillar"]?.stringValue.flatMap(PillarId.init(rawValue:)) }
        set {
            if let newValue { extras["pillar"] = .string(newValue.rawValue) }
            else { extras.removeValue(forKey: "pillar") }
        }
    }

    init(id: String, title: String, subtitle: String?, type: HabitKind, goal: Double,
         unit: String?, color: String, icon: String?, identityAxis: IdentityAxis?,
         logs: [String: HabitLog], isDemo: Bool?, archived: Bool? = nil) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.type = type
        self.goal = goal
        self.unit = unit
        self.color = color
        self.icon = icon
        self.identityAxisRaw = identityAxis?.rawValue
        self.logs = logs
        self.isDemo = isDemo
        self.archived = archived
    }

    private static let known: Set<String> = [
        "id", "title", "subtitle", "type", "goal", "unit", "color", "icon",
        "identityAxis", "logs", "archived", "isDemo"
    ]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        if let texto = try? c.decode(String.self, forKey: AnyKey("id")) {
            id = texto
        } else if let n = try? c.decode(Double.self, forKey: AnyKey("id")) {
            // Un id numérico se lee igual: mejor eso que frenar toda la bajada.
            id = n == n.rounded() ? String(Int(n)) : String(n)
        } else {
            id = try c.decode(String.self, forKey: AnyKey("id"))
        }
        title = (try? c.decodeIfPresent(String.self, forKey: AnyKey("title"))) ?? ""
        subtitle = try? c.decodeIfPresent(String.self, forKey: AnyKey("subtitle"))
        type = (try? c.decodeIfPresent(HabitKind.self, forKey: AnyKey("type"))) ?? .boolean
        goal = (try? c.decodeIfPresent(Double.self, forKey: AnyKey("goal"))) ?? 1
        unit = try? c.decodeIfPresent(String.self, forKey: AnyKey("unit"))
        color = (try? c.decodeIfPresent(String.self, forKey: AnyKey("color"))) ?? "#22d3ee"
        icon = try? c.decodeIfPresent(String.self, forKey: AnyKey("icon"))
        identityAxisRaw = try? c.decodeIfPresent(String.self, forKey: AnyKey("identityAxis"))
        // Marca por marca: una rota no se lleva puestas a las demás.
        var leidas: [String: HabitLog] = [:]
        if let dentro = try? c.nestedContainer(keyedBy: AnyKey.self, forKey: AnyKey("logs")) {
            for key in dentro.allKeys {
                if let log = try? dentro.decode(HabitLog.self, forKey: key) {
                    leidas[key.stringValue] = log
                } else if let crudo = try? dentro.decode(JSONValue.self, forKey: key) {
                    unreadableLogs[key.stringValue] = crudo
                }
            }
        } else if let crudo = try? c.decodeIfPresent(JSONValue.self, forKey: AnyKey("logs")), crudo != .null {
            unreadableLogsValue = crudo
        }
        logs = leidas
        archived = try? c.decodeIfPresent(Bool.self, forKey: AnyKey("archived"))
        isDemo = try? c.decodeIfPresent(Bool.self, forKey: AnyKey("isDemo"))
        extras = try c.extras(excluding: Self.known)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        try c.encode(id, forKey: AnyKey("id"))
        try c.encode(title, forKey: AnyKey("title"))
        try c.encodeIfPresent(subtitle, forKey: AnyKey("subtitle"))
        try c.encode(type, forKey: AnyKey("type"))
        try c.encode(goal, forKey: AnyKey("goal"))
        try c.encodeIfPresent(unit, forKey: AnyKey("unit"))
        try c.encode(color, forKey: AnyKey("color"))
        try c.encodeIfPresent(icon, forKey: AnyKey("icon"))
        try c.encodeIfPresent(identityAxisRaw, forKey: AnyKey("identityAxis"))
        if logs.isEmpty, unreadableLogs.isEmpty, let crudo = unreadableLogsValue {
            try c.encode(crudo, forKey: AnyKey("logs"))
        } else {
            var dentro = c.nestedContainer(keyedBy: AnyKey.self, forKey: AnyKey("logs"))
            for (dia, log) in logs { try dentro.encode(log, forKey: AnyKey(dia)) }
            for (dia, crudo) in unreadableLogs where logs[dia] == nil {
                try dentro.encode(crudo, forKey: AnyKey(dia))
            }
        }
        try c.encodeIfPresent(archived, forKey: AnyKey("archived"))
        try c.encodeIfPresent(isDemo, forKey: AnyKey("isDemo"))
        try c.encodeExtras(extras)
    }

    func log(on day: String) -> HabitLog? { logs[day] }

    func progress(on day: String) -> Double {
        guard let log = logs[day] else { return 0 }
        switch type {
        case .boolean:
            return log.completed ? 1 : 0
        case .numeric:
            guard goal > 0 else { return log.completed ? 1 : 0 }
            return min((log.value ?? 0) / goal, 1)
        }
    }
}

// MARK: - El día de hábitos arranca a las 5 AM

enum HabitDay {
    static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Antes de las 5 AM sigues en el día anterior — igual que `getHabitDay()` en la web.
    static func current(_ now: Date = Date()) -> Date {
        let hour = Calendar.current.component(.hour, from: now)
        return hour < 5 ? Calendar.current.date(byAdding: .day, value: -1, to: now)! : now
    }

    static func key(_ date: Date) -> String { formatter.string(from: date) }

    static func adding(_ days: Int, to date: Date) -> Date {
        Calendar.current.date(byAdding: .day, value: days, to: date)!
    }
}

// MARK: - Modo foco

/// Pocos hábitos que se cumplen valen más que muchos que no. Mira los
/// últimos 30 días y propone archivar los que casi nunca salen, dejando
/// siempre al menos tres. Archivar no borra nada: se restauran desde
/// Configuración tal como estaban.
enum FocusMode {
    struct Suggestion: Identifiable, Equatable {
        let habit: Habit
        /// De 0 a 1: lo cumplido frente a lo que pedía.
        let rate: Double
        var id: String { habit.id }
    }

    static let window = 30
    /// Por debajo de esto, el hábito casi no está pasando.
    static let threshold = 0.2
    /// Menos de esto es muy nuevo para juzgarlo.
    static let minimumAge = 14
    static let keep = 3

    /// Lo cumplido entre lo pedido en los últimos 30 días, sin contar hoy (que
    /// todavía no termina) ni los días en pausa. `nil` si es muy nuevo.
    static func rate(_ h: Habit, today: Date) -> Double? {
        let ayer = HabitDay.adding(-1, to: today)
        let desde = HabitDay.adding(-window, to: today)
        let inicio = h.since ?? h.logs.keys.min()
        guard let inicio else { return nil }
        let edad = Calendar.current.dateComponents([.day], from: HabitDay.formatter.date(from: inicio) ?? today,
                                                   to: today).day ?? 0
        guard edad >= minimumAge else { return nil }
        var dias = 0, hechos = 0
        var d = desde
        while d <= ayer {
            let k = HabitDay.key(d)
            if k >= inicio {
                let log = h.log(on: k)
                if log?.isPaused != true {
                    dias += 1
                    if log?.completed == true { hechos += 1 }
                }
            }
            d = HabitDay.adding(1, to: d)
        }
        guard dias > 0 else { return nil }
        let pedido = h.weeklyTarget.map { Double(dias) * Double($0) / 7 } ?? Double(dias)
        return min(1, Double(hechos) / max(1, pedido))
    }

    /// Los que conviene archivar, el más flojo primero. Los esenciales del
    /// día de mínimos no se tocan: ya dijiste que son lo básico.
    static func suggestions(_ habits: [Habit], today: Date) -> [Suggestion] {
        let activos = habits.filter { !$0.isArchived }
        guard activos.count > keep else { return [] }
        let flojos = activos
            .filter { !$0.isEssential }
            .compactMap { h in rate(h, today: today).map { Suggestion(habit: h, rate: $0) } }
            .filter { $0.rate < threshold }
            .sorted { $0.rate < $1.rate }
        return Array(flojos.prefix(activos.count - keep))
    }
}
