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
    /// Cómo tiene que quedar el hábito, no "cámbialo": un toque hecho sobre
    /// un resumen viejo, o repetido, ya no desmarca lo que estaba marcado.
    /// `nil` en los toques guardados por una versión anterior.
    var done: Bool? = nil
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

    /// Un archivo por toque. Con una sola lista compartida, la app la leía y
    /// la vaciaba, y un toque que caía en el medio se perdía.
    private static var inboxFolder: URL? { folder?.appendingPathComponent("widget-inbox", isDirectory: true) }

    /// Deja un toque en la bandeja.
    static func enqueue(_ action: WidgetAction) {
        guard let dir = inboxFolder, let data = try? JSONEncoder().encode(action) else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // El milisegundo delante: al ordenar por nombre salen en el orden en que se tocaron.
        let nombre = String(format: "%015.0f-%@.json", Date().timeIntervalSince1970 * 1000, UUID().uuidString)
        try? data.write(to: dir.appendingPathComponent(nombre), options: .atomic)
    }

    /// Saca los toques pendientes, en orden. Cada archivo se borra al leerlo,
    /// así que uno que llegue mientras tanto queda para la próxima.
    static func drainInbox() -> [WidgetAction] {
        var out: [WidgetAction] = []
        // La lista única de versiones anteriores, por si quedó algo.
        if let url = inboxURL, let data = try? Data(contentsOf: url) {
            out += (try? JSONDecoder().decode([WidgetAction].self, from: data)) ?? []
            try? FileManager.default.removeItem(at: url)
        }
        guard let dir = inboxFolder,
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return out }
        for file in files.filter({ $0.pathExtension == "json" })
            .sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard let data = try? Data(contentsOf: file) else { continue }
            try? FileManager.default.removeItem(at: file)
            if let accion = try? JSONDecoder().decode(WidgetAction.self, from: data) { out.append(accion) }
        }
        return out
    }
}
