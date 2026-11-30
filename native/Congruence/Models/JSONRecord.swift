import Foundation

/// Un registro que ES su JSON original, con accesos tipados encima.
///
/// En Finanzas la web guarda campos que ni su propio tipo declara (`type` en los
/// gastos, `note` en los eventos) y un Atajo de iPhone escribe directo en la
/// base. Con este enfoque la app nativa no puede perder nada: lo que no toca,
/// viaja exactamente como llegó — mismas claves, mismos valores.
protocol JSONRecord: Codable, Hashable {
    var raw: [String: JSONValue] { get set }
    init(raw: [String: JSONValue])
}

extension JSONRecord {
    init(from decoder: Decoder) throws {
        self.init(raw: try [String: JSONValue](from: decoder))
    }

    func encode(to encoder: Encoder) throws {
        try raw.encode(to: encoder)
    }

    func string(_ key: String) -> String? { raw[key]?.stringValue }
    func double(_ key: String) -> Double? { raw[key]?.doubleValue }
    func bool(_ key: String) -> Bool? { raw[key]?.boolValue }

    /// `nil` borra la clave, igual que un campo `undefined` en la web.
    mutating func set(_ key: String, _ value: JSONValue?) {
        raw[key] = value
    }

    var json: JSONValue { .object(raw) }
}

extension JSONValue {
    var doubleValue: Double? {
        switch self {
        case .number(let n): return n
        case .string(let s): return Double(s)
        default: return nil
        }
    }

    var boolValue: Bool? { if case .bool(let b) = self { return b }; return nil }
    var arrayValue: [JSONValue]? { if case .array(let a) = self { return a }; return nil }

    static func from(_ value: Double?) -> JSONValue? { value.map(JSONValue.number) }
    static func from(_ value: String?) -> JSONValue? { value.map(JSONValue.string) }
    static func from(_ value: Bool?) -> JSONValue? { value.map(JSONValue.bool) }
}

extension Array where Element: JSONRecord {
    init(json: JSONValue?) {
        self = (json?.arrayValue ?? []).compactMap {
            guard case .object(let o) = $0 else { return nil }
            return Element(raw: o)
        }
    }

    var json: JSONValue { .array(map(\.json)) }
}

// MARK: - Listas ya armadas

/// La última lista tipada que se armó de cada clase, para no rearmarla en
/// cada lectura. Las tareas, las notas o los gastos se leen decenas de veces
/// por redibujo y casi siempre son las mismas.
///
/// Sólo acierta cuando el arreglo JSON es *el mismo* (mismo almacenamiento,
/// no uno parecido), así que nunca devuelve algo distinto de lo que daría
/// armarlo de nuevo.
enum RecordCache {
    private struct Entry {
        let source: [JSONValue]
        let base: UnsafeRawPointer?
        let value: Any
    }
    private static var entries: [ObjectIdentifier: Entry] = [:]
    private static let lock = NSLock()

    static func array<T: JSONRecord>(_ json: JSONValue?) -> [T] {
        guard case .array(let source)? = json, !source.isEmpty else { return [] }
        let base = source.withUnsafeBufferPointer { UnsafeRawPointer($0.baseAddress) }
        let key = ObjectIdentifier(T.self)
        lock.lock()
        if let e = entries[key], e.base == base, e.source.count == source.count,
           let listo = e.value as? [T] {
            lock.unlock()
            return listo
        }
        lock.unlock()
        let value = [T](json: json)
        lock.lock()
        // Se guarda `source`: mientras esté acá, esa dirección no se reusa.
        entries[key] = Entry(source: source, base: base, value: value)
        lock.unlock()
        return value
    }
}
