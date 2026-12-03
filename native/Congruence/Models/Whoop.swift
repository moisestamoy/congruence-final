import Foundation

/// Un entrenamiento que WHOOP registró.
struct WhoopWorkout: Equatable {
    var sport: String
    var minutes: Double
    var strain: Double?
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

/// Cómo se cumple un hábito con el cuerpo.
enum WhoopRule: Equatable {
    /// Dormiste al menos estas horas.
    case sleep(hours: Double)
    /// Te acostaste antes de esta hora (minutos desde la medianoche; 23:30 es 1410, 00:30 es 30).
    case bedtime(minutes: Int)
    /// WHOOP registró un entrenamiento ese día.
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
            if !day.workouts.isEmpty { return true }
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
