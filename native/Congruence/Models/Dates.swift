import Foundation

// Fechas y textos que usan los modelos y las vistas por igual. Estaban en el
// tema de Finanzas; viven acá para que la lógica compile sin la interfaz.

extension DateFormatter {
    /// Uno por formato, compartido: armar un `DateFormatter` es de lo más
    /// caro que hay y la planilla pedía dos por fila en cada redibujo. Los
    /// que devuelve son para leer; no se les cambia nada.
    static func es(_ format: String) -> DateFormatter {
        esLock.lock()
        defer { esLock.unlock() }
        if let f = esCache[format] { return f }
        let f = DateFormatter()
        f.locale = Locale(identifier: "es")
        f.dateFormat = format
        esCache[format] = f
        return f
    }
    private static var esCache: [String: DateFormatter] = [:]
    private static let esLock = NSLock()

    /// La hora corta en español ("14:05"), para "Sincronizado · …".
    static let esShortTime: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "es")
        f.timeStyle = .short
        return f
    }()
}

extension String {
    /// Mayúscula sólo en la primera letra. `capitalized` pone en mayúscula cada
    /// palabra y deja cosas como "22 De Septiembre De 2026".
    var sentenceCased: String {
        guard let f = first else { return self }
        return f.uppercased() + dropFirst()
    }
}

enum FinDate {
    static func date(_ key: String) -> Date {
        HabitDay.formatter.date(from: key) ?? Date()
    }

    static func todayKey(_ now: Date = Date()) -> String {
        HabitDay.formatter.string(from: now)
    }

    static func monthTitle(_ y: Int, _ m: Int) -> String {
        let d = FinanceEngine.calendar.date(from: DateComponents(year: y, month: m, day: 1))!
        return DateFormatter.es("LLLL yyyy").string(from: d).sentenceCased
    }
}
