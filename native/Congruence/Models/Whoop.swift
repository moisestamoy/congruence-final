import Foundation

/// Un entrenamiento que WHOOP registró.
struct WhoopWorkout: Equatable {
    var sport: String
    var minutes: Double
    var strain: Double?

    /// Una caminata la registra WHOOP como actividad, pero no es entrenar.
    var isTraining: Bool { sport.lowercased() != "walking" }
}

/// Lo que WHOOP midió de un día. El sueño y la recuperación son los de la
/// noche que termina ese día; el esfuerzo y los entrenamientos, los del día.
struct WhoopDay: Equatable {
    var recovery: Double?
    var sleepHours: Double?
    var sleepPerformance: Double?
    var sleepEfficiency: Double?
    var hrv: Double?
    var rhr: Double?
    var strain: Double?
    var bedtime: Date?
    var wake: Date?
    var workouts: [WhoopWorkout] = []

    private static let conFraccion: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    private static let sinFraccion = ISO8601DateFormatter()

    static func date(_ v: JSONValue?) -> Date? {
        guard let s = v?.stringValue else { return nil }
        return conFraccion.date(from: s) ?? sinFraccion.date(from: s)
    }

    init() {}

    init(json: JSONValue) {
        guard case .object(let o) = json else { return }
        recovery = o["recovery"]?.doubleValue
        sleepHours = o["sleepHours"]?.doubleValue
        sleepPerformance = o["sleepPerformance"]?.doubleValue
        sleepEfficiency = o["sleepEfficiency"]?.doubleValue
        hrv = o["hrv"]?.doubleValue
        rhr = o["rhr"]?.doubleValue
        strain = o["strain"]?.doubleValue
        bedtime = Self.date(o["bedtime"])
        wake = Self.date(o["wake"])
        if case .array(let lista)? = o["workouts"] {
            workouts = lista.compactMap { item in
                guard case .object(let w) = item else { return nil }
                return WhoopWorkout(sport: w["sport"]?.stringValue ?? "", minutes: w["minutes"]?.doubleValue ?? 0,
                                    strain: w["strain"]?.doubleValue)
            }
        }
    }

    /// Los días de `stats_data.whoop`, por fecha.
    static func days(in whoop: JSONValue?) -> [String: WhoopDay] {
        guard case .object(let raiz)? = whoop, case .object(let dias)? = raiz["days"] else { return [:] }
        return dias.mapValues(WhoopDay.init(json:))
    }
}

/// La lectura del día para la tarjeta de Hoy: tres números y una frase.
struct WhoopReading: Equatable {
    /// Las zonas de WHOOP: verde desde 67, amarillo desde 34, rojo por debajo.
    enum Zone: Equatable { case green, yellow, red }

    var recovery: Int?
    var sleepHours: Double?
    var hrv: Int?
    var phrase = ""

    var zone: Zone? {
        guard let r = recovery else { return nil }
        return r >= 67 ? .green : (r >= 34 ? .yellow : .red)
    }

    /// "6,3 h"
    static func hours(_ h: Double) -> String {
        // "6 h", no "6,0 h".
        let t = String(format: "%.1f", h)
        return (t.hasSuffix(".0") ? String(t.dropLast(2)) : t.replacingOccurrences(of: ".", with: ",")) + " h"
    }

    /// "1 h 10 min", "40 min"
    static func span(minutes m: Int) -> String {
        m >= 60 ? (m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min") : "\(m) min"
    }

    /// La media de sueño de los 30 días anteriores a `key`. Con menos de
    /// siete noches no hay media que valga.
    static func usualSleep(before key: String, in days: [String: WhoopDay]) -> Double? {
        let previas = days.keys.filter { $0 < key }.sorted().suffix(30).compactMap { days[$0]?.sleepHours }
        guard previas.count >= 7 else { return nil }
        return previas.reduce(0, +) / Double(previas.count)
    }

    /// `nil` si WHOOP todavía no midió nada de ese día.
    init?(day key: String, in days: [String: WhoopDay]) {
        guard let d = days[key], d.recovery != nil || d.sleepHours != nil else { return nil }
        recovery = d.recovery.map { Int($0.rounded()) }
        sleepHours = d.sleepHours
        hrv = d.hrv.map { Int($0.rounded()) }

        var partes: [String] = []
        if let h = d.sleepHours, let media = Self.usualSleep(before: key, in: days) {
            // De diez en diez: la diferencia no es más precisa que eso.
            let dif = Int(((h - media) * 60 / 10).rounded()) * 10
            if dif == 0 { partes.append("Dormiste lo de siempre.") }
            else { partes.append("Dormiste \(Self.span(minutes: abs(dif))) \(dif < 0 ? "menos" : "más") que tu media.") }
        }
        switch zone {
        case .green?:  partes.append("El cuerpo está para empujar.")
        case .yellow?: partes.append("Día normal: haz lo tuyo.")
        case .red?:    partes.append("Cuerpo cansado: hoy vale lo mínimo.")
        case nil:      break
        }
        phrase = partes.joined(separator: " ")
    }
}

extension WhoopReading {
    /// El titular del día según la recuperación.
    var headline: String {
        switch zone {
        case .green?:  return "Listo para empujar"
        case .yellow?: return "Día para sostener"
        case .red?:    return "Día de mínimos"
        case nil:      return "Sin recuperación todavía"
        }
    }

    /// El aviso de la mañana. Sin recuperación medida no hay nada que avisar.
    var brief: (title: String, body: String)? {
        guard let r = recovery else { return nil }
        var datos: [String] = []
        if let h = sleepHours { datos.append("Sueño \(Self.hours(h))") }
        if let v = hrv { datos.append("VFC \(v) ms") }
        let cuerpo = [datos.joined(separator: " · "), phrase].filter { !$0.isEmpty }.joined(separator: "\n")
        return ("Recuperación \(r) % · \(headline)", cuerpo)
    }

    /// Cuándo avisar de que toca cerrar el día: media hora antes de la hora
    /// de acostarte. Minutos desde medianoche.
    static func windDown(bedtime: Int) -> Int { ((bedtime - 30) % 1440 + 1440) % 1440 }
}

/// Cómo se cumple un hábito con el cuerpo.
enum WhoopRule: Equatable {
    /// Dormiste al menos estas horas.
    case sleep(hours: Double)
    /// Te acostaste antes de esta hora (minutos desde la medianoche; 23:30 es 1410, 00:30 es 30).
    case bedtime(minutes: Int)
    /// WHOOP registró un entrenamiento ese día (las caminatas no cuentan).
    case workout

    var label: String {
        switch self {
        case .sleep:   return "Sueño"
        case .bedtime: return "Hora de acostarte"
        case .workout: return "Entrenamiento"
        }
    }

    /// Una hora de la tarde o la noche cuenta para esa noche; una de la
    /// madrugada, para la misma noche pero ya pasada la medianoche.
    static func nightMinutes(_ m: Int) -> Int { m < 12 * 60 ? m + 24 * 60 : m }

    /// "23:30" → 1410. `nil` si no es una hora.
    static func minutes(from text: String) -> Int? {
        let partes = text.trimmingCharacters(in: .whitespaces).split(whereSeparator: { $0 == ":" || $0 == "." || $0 == "h" })
        guard let h = partes.first.flatMap({ Int($0) }), (0...23).contains(h) else { return nil }
        let m = partes.count > 1 ? Int(partes[1]) ?? -1 : 0
        guard (0...59).contains(m) else { return nil }
        return h * 60 + m
    }

    static func text(minutes m: Int) -> String { String(format: "%02d:%02d", m / 60, m % 60) }

    /// Si ese día la cumple. `nil` cuando WHOOP todavía no tiene el dato: sin
    /// dato no se marca ni se desmarca nada.
    func met(_ day: WhoopDay, timeZone: TimeZone = .current) -> Bool? {
        switch self {
        case .sleep(let horas):
            return day.sleepHours.map { $0 >= horas }
        case .bedtime(let limite):
            guard let acostado = day.bedtime else { return nil }
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = timeZone
            let c = cal.dateComponents([.hour, .minute], from: acostado)
            let m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            return Self.nightMinutes(m) <= Self.nightMinutes(limite)
        case .workout:
            // Con el esfuerzo del día ya puntuado y ningún entrenamiento, no hubo.
            if day.workouts.contains(where: \.isTraining) { return true }
            return day.strain == nil ? nil : false
        }
    }
}

extension Habit {
    /// Se cumple solo con lo que mide WHOOP.
    var whoopRule: WhoopRule? {
        guard extras["source"]?.stringValue == "whoop" else { return nil }
        switch extras["whoopRule"]?.stringValue {
        case "sleep":   return .sleep(hours: extras["whoopValue"]?.doubleValue ?? 7)
        case "bedtime": return .bedtime(minutes: Int(extras["whoopValue"]?.doubleValue ?? 1410))
        case "workout": return .workout
        default:        return nil
        }
    }

    var isWhoop: Bool { whoopRule != nil }

    /// El día desde el que cuenta: lo anterior no fabrica historial.
    var whoopSince: String? { extras["whoopSince"]?.stringValue }

    mutating func setWhoop(_ rule: WhoopRule?, since day: String) {
        guard let rule else {
            if extras["source"]?.stringValue == "whoop" { extras.removeValue(forKey: "source") }
            extras.removeValue(forKey: "whoopRule")
            extras.removeValue(forKey: "whoopValue")
            extras.removeValue(forKey: "whoopSince")
            return
        }
        extras["source"] = .string("whoop")
        extras.removeValue(forKey: "diarySince")
        switch rule {
        case .sleep(let h):
            extras["whoopRule"] = .string("sleep"); extras["whoopValue"] = .number(h)
        case .bedtime(let m):
            extras["whoopRule"] = .string("bedtime"); extras["whoopValue"] = .number(Double(m))
        case .workout:
            extras["whoopRule"] = .string("workout"); extras.removeValue(forKey: "whoopValue")
        }
        if whoopSince == nil { extras["whoopSince"] = .string(day) }
    }
}
