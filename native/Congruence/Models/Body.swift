import Foundation

/// Lo que anotas tú del cuerpo: peso, medidas y alimentación. Viaja en
/// `stats_data.body`. Cada entrada lleva `at` (cuándo se tocó, en ms): al
/// mezclar dos dispositivos gana, entrada por entrada, la más reciente, y
/// borrar es una entrada marcada `deleted`, para que el borrado también viaje.
struct BodyDocument: Equatable {
    var raw: [String: JSONValue] = [:]

    static let empty = BodyDocument()

    init(raw: [String: JSONValue] = [:]) { self.raw = raw }

    init?(json: JSONValue?) {
        guard case .object(let o)? = json else { return nil }
        raw = o
    }

    var json: JSONValue { .object(raw) }

    /// Las medidas que se pueden anotar, en centímetros.
    static let measureKeys: [(key: String, label: String)] = [
        ("cintura", "Cintura"), ("pecho", "Pecho"), ("brazo", "Brazo"), ("muslo", "Muslo"), ("cadera", "Cadera"),
    ]

    // MARK: - Entradas

    private func entries(_ group: String) -> [String: [String: JSONValue]] {
        guard case .object(let g)? = raw[group] else { return [:] }
        var salida: [String: [String: JSONValue]] = [:]
        for (k, v) in g { if case .object(let o) = v { salida[k] = o } }
        return salida
    }

    private func live(_ group: String) -> [String: [String: JSONValue]] {
        entries(group).filter { $0.value["deleted"] != .bool(true) }
    }

    private mutating func put(_ group: String, _ key: String, _ entry: [String: JSONValue], at: Double) {
        var g: [String: JSONValue] = [:]
        if case .object(let actual)? = raw[group] { g = actual }
        var e = entry
        e["at"] = .number(at)
        g[key] = .object(e)
        raw[group] = .object(g)
    }

    private static func now() -> Double { (Date().timeIntervalSince1970 * 1000).rounded() }

    // MARK: - Peso

    struct Weight: Equatable, Identifiable {
        var day: String
        var kg: Double
        var id: String { day }
    }

    /// Del más viejo al más nuevo.
    var weights: [Weight] {
        live("weights").compactMap { k, e in e["kg"]?.doubleValue.map { Weight(day: k, kg: $0) } }
            .sorted { $0.day < $1.day }
    }

    mutating func setWeight(_ kg: Double?, on day: String, at: Double = BodyDocument.now()) {
        if let kg { put("weights", day, ["kg": .number(kg)], at: at) }
        else { put("weights", day, ["deleted": .bool(true)], at: at) }
    }

    /// La media de los pesos de los siete días que terminan en `day`.
    func smoothedWeight(on day: String) -> Double? {
        let desde = BodyEngine.shift(day, by: -6)
        let v = weights.filter { $0.day >= desde && $0.day <= day }.map(\.kg)
        return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
    }

    /// Cuánto cambió la media de siete días frente a la de hace `days` días.
    func weightChange(over days: Int, until day: String) -> Double? {
        guard let ahora = smoothedWeight(on: day),
              let antes = smoothedWeight(on: BodyEngine.shift(day, by: -days)) else { return nil }
        return ahora - antes
    }

    // MARK: - Medidas

    struct Measures: Equatable, Identifiable {
        var day: String
        var values: [String: Double]
        var id: String { day }
    }

    var measures: [Measures] {
        live("measures").map { k, e in
            var v: [String: Double] = [:]
            for (key, _) in Self.measureKeys { if let n = e[key]?.doubleValue { v[key] = n } }
            return Measures(day: k, values: v)
        }
        .filter { !$0.values.isEmpty }
        .sorted { $0.day < $1.day }
    }

    mutating func setMeasures(_ values: [String: Double], on day: String, at: Double = BodyDocument.now()) {
        if values.isEmpty { put("measures", day, ["deleted": .bool(true)], at: at) }
        else { put("measures", day, values.mapValues { JSONValue.number($0) }, at: at) }
    }

    // MARK: - Alimentación

    struct Food: Equatable {
        var protein: Double?
        var note: String?
        var isEmpty: Bool { protein == nil && (note ?? "").isEmpty }
    }

    func food(on day: String) -> Food {
        guard let e = live("food")[day] else { return Food() }
        return Food(protein: e["protein"]?.doubleValue, note: e["note"]?.stringValue)
    }

    mutating func setFood(_ food: Food, on day: String, at: Double = BodyDocument.now()) {
        var e: [String: JSONValue] = [:]
        if let p = food.protein { e["protein"] = .number(p) }
        if let n = food.note?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty { e["note"] = .string(n) }
        if e.isEmpty { e["deleted"] = .bool(true) }
        put("food", day, e, at: at)
    }

    // MARK: - Objetivos

    var weightGoal: Double? { live("goals")["weight"]?["value"]?.doubleValue }
    var proteinGoal: Double? { live("goals")["protein"]?["value"]?.doubleValue }

    mutating func setGoal(_ key: String, _ value: Double?, at: Double = BodyDocument.now()) {
        if let value { put("goals", key, ["value": .number(value)], at: at) }
        else { put("goals", key, ["deleted": .bool(true)], at: at) }
    }

    var isBlank: Bool { raw.isEmpty }

    // MARK: - Mezcla

    /// Entrada por entrada, gana la que se tocó más tarde. Lo que no es un
    /// grupo conocido se conserva (lo local primero).
    static func merged(local: BodyDocument, remote: BodyDocument) -> BodyDocument {
        var salida = remote.raw
        for (grupo, valor) in local.raw {
            guard case .object(let mio) = valor, case .object(let suyo)? = remote.raw[grupo] else {
                salida[grupo] = valor
                continue
            }
            var g = suyo
            for (k, e) in mio {
                let a = e.objectValue?["at"]?.doubleValue ?? 0
                let b = suyo[k]?.objectValue?["at"]?.doubleValue ?? -1
                if a >= b { g[k] = e }
            }
            salida[grupo] = .object(g)
        }
        return BodyDocument(raw: salida)
    }
}
