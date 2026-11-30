import Foundation

// Este archivo existe dos veces, igual en las dos: aquí y en
// CongruenceWidgets/. La app escribe el resumen y los widgets lo leen; son
// dos programas distintos y sólo comparten esta forma y una carpeta.

/// Lo que los widgets necesitan saber del día, ya calculado por la app.
struct WidgetSnapshot: Codable, Equatable {
    struct Habit: Codable, Equatable, Identifiable {
        var id: String
        var title: String
        var icon: String
        var color: String
        var done: Bool
        /// Se cumple escribiendo: el widget no lo marca, abre el Diario.
        var isDiary: Bool
    }

    struct Priority: Codable, Equatable, Identifiable {
        var id: String
        var text: String
        var group: String
        var color: String
    }

    struct Focus: Codable, Equatable {
        var done = 0
        var total = 0
        var title = ""
        var items: [Priority] = []
    }

    struct Money: Codable, Equatable {
        /// "€49", ya con la moneda.
        var amount = ""
        var detail = ""
        var over = false
        /// Cuánto va del mes, de 0 a 1.
        var progress = 0.0
        var footer = ""
        /// Si el ciclo todavía no empezó: "1 de diciembre".
        var startsOn: String?
    }

    /// El día de hábitos al que corresponde (cambia a las 5 AM).
    var day = ""
    var percent = 0
    var level = 1
    var streak = 0
    var habits: [Habit] = []
    var week = Focus()
    var month = Focus()
    var money = Money()

    static let empty = WidgetSnapshot()
}

/// Un toque hecho en un widget, a la espera de que la app lo aplique.
struct WidgetAction: Codable, Equatable {
    enum Kind: String, Codable { case habit, task }
    var kind: Kind
    var id: String
    var day: String
}

enum WidgetShared {
    /// En la Mac el grupo lleva el equipo delante y no pide registro; en el
    /// iPhone tiene que empezar con "group.".
    static var groupID: String {
        #if os(macOS)
        "AW4K9XQWPG.com.moisestamoy.congruence"
        #else
        "group.com.moisestamoy.congruence"
        #endif
    }

    static let inboxNotification = "com.moisestamoy.congruence.widgetInbox"

    static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)
    }

    private static var snapshotURL: URL? { folder?.appendingPathComponent("widget-snapshot.json") }
    private static var inboxURL: URL? { folder?.appendingPathComponent("widget-inbox.json") }

    /// El día de hábitos de ahora: antes de las 5 AM sigue siendo ayer.
    static func today(_ now: Date = Date()) -> String {
        let cal = Calendar.current
        let d = cal.component(.hour, from: now) < 5 ? cal.date(byAdding: .day, value: -1, to: now)! : now
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    static func read() -> WidgetSnapshot {
        guard let url = snapshotURL, let data = try? Data(contentsOf: url),
              var snap = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else { return .empty }
        // Un resumen de ayer: los hábitos vuelven a empezar.
        if snap.day != today() {
            snap.day = today()
            snap.percent = 0
            snap.habits = snap.habits.map { var h = $0; h.done = false; return h }
        }
        return snap
    }

    static func write(_ snap: WidgetSnapshot) {
        guard let url = snapshotURL, let data = try? JSONEncoder().encode(snap) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func readInbox() -> [WidgetAction] {
        guard let url = inboxURL, let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([WidgetAction].self, from: data)) ?? []
    }

    static func writeInbox(_ actions: [WidgetAction]) {
        guard let url = inboxURL else { return }
        if actions.isEmpty { try? FileManager.default.removeItem(at: url); return }
        if let data = try? JSONEncoder().encode(actions) { try? data.write(to: url, options: .atomic) }
    }
}
