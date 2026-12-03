import Foundation

/// Las cuentas de la página Cuerpo, sobre lo que midió WHOOP. Sin interfaz:
/// se prueba con días fabricados.
struct BodyEngine {
    let days: [String: WhoopDay]
    /// El día de hoy, "2026-12-03".
    let today: String
    var timeZone: TimeZone = .current

    /// Con menos días de cada lado, un cruce no dice nada y no se muestra.
    static let minimoPorLado = 10

    // MARK: - Fechas

    private static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    static func date(_ key: String) -> Date? {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return utc.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }

    static func key(_ date: Date) -> String {
        let c = utc.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func shift(_ key: String, by n: Int) -> String {
        guard let d = date(key), let r = utc.date(byAdding: .day, value: n, to: d) else { return key }
        return self.key(r)
    }

    /// 1 = lunes … 7 = domingo.
    static func weekday(_ key: String) -> Int {
        guard let d = date(key) else { return 1 }
        return (utc.component(.weekday, from: d) + 5) % 7 + 1
    }

    /// Los `n` días seguidos que terminan en `end`, del más viejo al más nuevo.
    func keys(last n: Int, endingAt end: String? = nil) -> [String] {
        let fin = end ?? today
        return (0..<max(n, 0)).reversed().map { Self.shift(fin, by: -$0) }
    }

    // MARK: - Métricas

    enum Metric: String, CaseIterable, Identifiable {
        case recovery, sleep, hrv, rhr, strain
        var id: String { rawValue }

        var label: String {
            switch self {
            case .recovery: return "Recuperación"
            case .sleep:    return "Sueño"
            case .hrv:      return "VFC"
            case .rhr:      return "Pulso en reposo"
            case .strain:   return "Esfuerzo"
            }
        }

        var unit: String {
            switch self {
            case .recovery: return "%"
            case .sleep:    return "h"
            case .hrv:      return "ms"
            case .rhr:      return "ppm"
            case .strain:   return ""
            }
        }

        /// En el pulso en reposo, bajar es mejorar.
        var higherIsBetter: Bool { self != .rhr }

        func value(_ d: WhoopDay) -> Double? {
            switch self {
            case .recovery: return d.recovery
            case .sleep:    return d.sleepHours
            case .hrv:      return d.hrv
            case .rhr:      return d.rhr
            case .strain:   return d.strain
            }
        }

        func text(_ v: Double) -> String {
            switch self {
            case .sleep, .strain:
                return String(format: "%.1f", v).replacingOccurrences(of: ".", with: ",")
            default:
                return "\(Int(v.rounded()))"
            }
        }
    }

    struct Point: Equatable, Identifiable {
        var key: String
        var value: Double?
        var id: String { key }
    }

    func series(_ m: Metric, last n: Int) -> [Point] {
        keys(last: n).map { Point(key: $0, value: days[$0].flatMap(m.value)) }
    }

    static func mean(_ v: [Double]) -> Double? { v.isEmpty ? nil : v.reduce(0, +) / Double(v.count) }

    struct Trend: Equatable {
        var mean: Double?
        /// La media del periodo anterior, del mismo largo.
        var previous: Double?
        var count: Int
        var delta: Double? {
            guard let mean, let previous else { return nil }
            return mean - previous
        }
    }

    /// La media de los últimos `n` días frente a los `n` anteriores. La
    /// comparación solo sale si el periodo anterior tiene al menos tres datos.
    func trend(_ m: Metric, last n: Int) -> Trend {
        let ahora = keys(last: n).compactMap { days[$0].flatMap(m.value) }
        let antes = keys(last: n, endingAt: Self.shift(today, by: -n)).compactMap { days[$0].flatMap(m.value) }
        return Trend(mean: Self.mean(ahora), previous: antes.count >= 3 ? Self.mean(antes) : nil, count: ahora.count)
    }

    // MARK: - Sueño

    struct Sleep: Equatable {
        var nights: [Point]
        var mean: Double?
        /// Minutos desde la medianoche (0..<1440).
        var bedtime: Int?
        var wake: Int?
        /// Cuánto se mueve tu hora de acostarte, en minutos (desviación típica).
        var regularity: Int?
        /// Horas que te faltaron en los últimos siete días frente al objetivo.
        /// Dormir de más una noche no borra lo que faltó en otra.
        var debt: Double?
        /// 1 = lunes … 7 = domingo, por el día en que despiertas.
        var bestWeekday: Int?
        var worstWeekday: Int?
        var nightsOnGoal: Int
        var nightsCounted: Int
    }

    private func minutes(_ date: Date) -> Int {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    func sleep(last n: Int, goal: Double) -> Sleep {
        let claves = keys(last: n)
        let noches = claves.map { Point(key: $0, value: days[$0]?.sleepHours) }
        let horas = noches.compactMap(\.value)

        let acostado = claves.compactMap { days[$0]?.bedtime }.map { WhoopRule.nightMinutes(minutes($0)) }
        let despierto = claves.compactMap { days[$0]?.wake }.map { minutes($0) }
        let mediaAcostado = Self.mean(acostado.map(Double.init))
        var regularidad: Int?
        if acostado.count >= 5, let m = mediaAcostado {
            let varianza = acostado.map { pow(Double($0) - m, 2) }.reduce(0, +) / Double(acostado.count)
            regularidad = Int(varianza.squareRoot().rounded())
        }

        let semana = keys(last: 7).compactMap { days[$0]?.sleepHours }
        let deuda = semana.isEmpty ? nil : semana.map { max(0, goal - $0) }.reduce(0, +)

        // Por día de la semana, con al menos dos noches de cada uno.
        var porDia: [Int: [Double]] = [:]
        for p in noches { if let v = p.value { porDia[Self.weekday(p.key), default: []].append(v) } }
        let medias = porDia.filter { $0.value.count >= 2 }.compactMapValues(Self.mean)
        let ordenados = medias.sorted { ($0.value, $0.key) < ($1.value, $1.key) }

        return Sleep(nights: noches, mean: Self.mean(horas),
                     bedtime: mediaAcostado.map { Int($0.rounded()) % 1440 },
                     wake: Self.mean(despierto.map(Double.init)).map { Int($0.rounded()) },
                     regularity: regularidad, debt: deuda,
                     bestWeekday: ordenados.count >= 2 ? ordenados.last?.key : nil,
                     worstWeekday: ordenados.count >= 2 ? ordenados.first?.key : nil,
                     nightsOnGoal: horas.filter { $0 >= goal }.count, nightsCounted: horas.count)
    }

    static let weekdayNames = ["lunes", "martes", "miércoles", "jueves", "viernes", "sábado", "domingo"]
    static func weekdayName(_ n: Int) -> String { weekdayNames[(max(1, min(7, n))) - 1] }

    // MARK: - Entrenamientos

    struct Week: Equatable, Identifiable {
        /// El lunes.
        var start: String
        var sessions: Int
        var minutes: Double
        /// Días distintos en que hubo al menos un entrenamiento.
        var activeDays: Int
        var id: String { start }
    }

    /// Las últimas `n` semanas, de lunes a domingo, la actual al final.
    func workoutWeeks(_ n: Int) -> [Week] {
        let lunes = Self.shift(today, by: -(Self.weekday(today) - 1))
        return (0..<max(n, 0)).reversed().map { atras in
            let inicio = Self.shift(lunes, by: -7 * atras)
            let dias = (0..<7).map { Self.shift(inicio, by: $0) }.compactMap { days[$0] }
            let sesiones = dias.flatMap(\.workouts).filter(\.isTraining)
            return Week(start: inicio, sessions: sesiones.count, minutes: sesiones.map(\.minutes).reduce(0, +),
                        activeDays: dias.filter { $0.workouts.contains(where: \.isTraining) }.count)
        }
    }

    struct Session: Equatable, Identifiable {
        var key: String
        var index: Int
        var workout: WhoopWorkout
        var id: String { "\(key)#\(index)" }
    }

    /// Las últimas sesiones, la más reciente primero.
    func recentWorkouts(limit: Int) -> [Session] {
        var salida: [Session] = []
        for key in days.keys.sorted(by: >) where key <= today {
            for (i, w) in (days[key]?.workouts ?? []).enumerated() {
                salida.append(Session(key: key, index: i, workout: w))
                if salida.count >= limit { return salida }
            }
        }
        return salida
    }

    struct SportTotal: Equatable, Identifiable {
        var sport: String
        var sessions: Int
        var minutes: Double
        var id: String { sport }
    }

    func sports(last n: Int) -> [SportTotal] {
        var porDeporte: [String: SportTotal] = [:]
        for w in keys(last: n).flatMap({ days[$0]?.workouts ?? [] }) {
            var t = porDeporte[w.sport] ?? SportTotal(sport: w.sport, sessions: 0, minutes: 0)
            t.sessions += 1; t.minutes += w.minutes
            porDeporte[w.sport] = t
        }
        return porDeporte.values.sorted { ($0.sessions, $0.sport) > ($1.sessions, $1.sport) }
    }

    /// "weightlifting_msk" → "Pesas". Lo que no conoce, lo deja legible.
    static func sportName(_ raw: String) -> String {
        let conocidos: [String: String] = [
            "weightlifting": "Pesas", "weightlifting_msk": "Pesas", "powerlifting": "Pesas",
            "functional-fitness": "Funcional", "functional_fitness": "Funcional", "hiit": "HIIT",
            "running": "Correr", "walking": "Caminar", "cycling": "Bici", "swimming": "Nadar",
            "soccer": "Fútbol", "padel": "Pádel", "tennis": "Tenis", "yoga": "Yoga", "boxing": "Boxeo",
            "activity": "Actividad", "stairmaster": "Escaladora", "spin": "Spinning", "ultimate": "Ultimate", "hiking-rucking": "Senderismo", "basketball": "Básquet",
        ]
        let k = raw.lowercased()
        if let n = conocidos[k] { return n }
        if k.isEmpty || Int(k) != nil { return "Entrenamiento" }
        let limpio = k.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        return limpio.prefix(1).uppercased() + limpio.dropFirst()
    }

    // MARK: - Qué te mueve la aguja

    /// "Cuando X, tu recuperación es A; cuando no, B". Siempre con los días.
    struct Insight: Equatable, Identifiable {
        var id: String
        var title: String
        var yesLabel: String
        var yes: Double
        var yesDays: Int
        var noLabel: String
        var no: Double
        var noDays: Int
        var metric: Metric
        var difference: Double { yes - no }
    }

    private func insight(id: String, title: String, yesLabel: String, noLabel: String, metric: Metric = .recovery,
                         yes: [Double], no: [Double]) -> Insight? {
        guard yes.count >= Self.minimoPorLado, no.count >= Self.minimoPorLado,
              let a = Self.mean(yes), let b = Self.mean(no) else { return nil }
        return Insight(id: id, title: title, yesLabel: yesLabel, yes: a, yesDays: yes.count,
                       noLabel: noLabel, no: b, noDays: no.count, metric: metric)
    }

    /// Los cruces que ya tienen datos suficientes, el de mayor diferencia primero.
    func insights(habits: [Habit] = [], sleepGoal: Double = 7) -> [Insight] {
        var salida: [Insight] = []
        let claves = days.keys.filter { $0 <= today }.sorted()

        // Hora de acostarte, frente a tu hora habitual (la mediana).
        let noches: [(Int, Double)] = claves.compactMap { k in
            guard let d = days[k], let b = d.bedtime, let r = d.recovery else { return nil }
            return (WhoopRule.nightMinutes(minutes(b)), r)
        }
        if noches.count >= Self.minimoPorLado * 2 {
            let orden = noches.map(\.0).sorted()
            let mediana = orden[orden.count / 2]
            let hora = WhoopRule.text(minutes: mediana % 1440)
            if let i = insight(id: "bedtime", title: "Acostarte antes de las \(hora)",
                               yesLabel: "Antes", noLabel: "Después",
                               yes: noches.filter { $0.0 < mediana }.map(\.1),
                               no: noches.filter { $0.0 >= mediana }.map(\.1)) { salida.append(i) }
        }

        // Dormir tu objetivo.
        let sueno: [(Double, Double)] = claves.compactMap { k in
            guard let d = days[k], let h = d.sleepHours, let r = d.recovery else { return nil }
            return (h, r)
        }
        let horasObjetivo = WhoopReading.hours(sleepGoal)
        if let i = insight(id: "sleep", title: "Dormir \(horasObjetivo) o más",
                           yesLabel: "\(horasObjetivo) o más", noLabel: "Menos",
                           yes: sueno.filter { $0.0 >= sleepGoal }.map(\.1),
                           no: sueno.filter { $0.0 < sleepGoal }.map(\.1)) { salida.append(i) }

        // Entrenar, y la recuperación del día siguiente.
        var trasEntrenar: [Double] = [], trasDescanso: [Double] = []
        for k in claves {
            guard let d = days[k], let r = days[Self.shift(k, by: 1)]?.recovery else { continue }
            if d.workouts.contains(where: \.isTraining) { trasEntrenar.append(r) } else if d.strain != nil { trasDescanso.append(r) }
        }
        if let i = insight(id: "workout", title: "El día después de entrenar",
                           yesLabel: "Tras entrenar", noLabel: "Tras descansar",
                           yes: trasEntrenar, no: trasDescanso) { salida.append(i) }

        // Cada hábito tuyo, y la recuperación del día siguiente. Solo cuenta
        // desde la primera marca: antes el hábito no existía.
        for h in habits where !h.isArchived && !h.isWhoop {
            guard let primero = h.logs.keys.min() else { continue }
            var hecho: [Double] = [], noHecho: [Double] = []
            for k in claves where k >= primero {
                guard let r = days[Self.shift(k, by: 1)]?.recovery else { continue }
                if let log = h.logs[k], log.status != nil && !log.completed { continue }   // pausas fuera
                if h.logs[k]?.completed == true { hecho.append(r) } else { noHecho.append(r) }
            }
            if let i = insight(id: "habit-\(h.id)", title: "El día después de \(h.title)",
                               yesLabel: "Hecho", noLabel: "Sin hacer", yes: hecho, no: noHecho) { salida.append(i) }
        }

        return salida.sorted { abs($0.difference) > abs($1.difference) }
    }
}
