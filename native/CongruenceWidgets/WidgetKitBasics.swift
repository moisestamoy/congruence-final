import SwiftUI
import WidgetKit
import AppIntents

// MARK: - Línea de tiempo

struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

/// Todos los widgets leen el mismo resumen. La app avisa cuando cambia; por
/// si no está abierta, se vuelve a leer a las 5 AM, que es cuando cambia el día.
struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: Date(), snapshot: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(SnapshotEntry(date: Date(), snapshot: context.isPreview ? .sample : WidgetShared.read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let ahora = Date()
        let cal = Calendar.current
        var proxima = cal.date(bySettingHour: 5, minute: 1, second: 0, of: ahora) ?? ahora
        if proxima <= ahora { proxima = cal.date(byAdding: .day, value: 1, to: proxima) ?? ahora }
        // También cada media hora: en el iPhone un toque queda en la bandeja
        // hasta que la app abre, y el resumen puede haber cambiado desde otro equipo.
        let media = ahora.addingTimeInterval(1800)
        completion(Timeline(entries: [SnapshotEntry(date: ahora, snapshot: WidgetShared.read())],
                            policy: .after(min(proxima, media))))
    }
}

extension WidgetSnapshot {
    /// Lo que se ve en la galería de widgets, antes de tener datos.
    static let sample = WidgetSnapshot(
        day: WidgetShared.today(), percent: 60, level: 1, streak: 4,
        habits: [
            .init(id: "1", title: "Entrenar", icon: "💪", color: "#fbbf24", done: true, isDiary: false),
            .init(id: "2", title: "Alimentación", icon: "🥑", color: "#34d399", done: true, isDiary: false),
            .init(id: "3", title: "Lectura", icon: "📚", color: "#818cf8", done: false, isDiary: false),
            .init(id: "4", title: "Nota diaria", icon: "📓", color: "#818cf8", done: false, isDiary: true),
        ],
        week: .init(done: 3, total: 8, title: "Semana", items: [
            .init(id: "a", text: "Proyecciones del mes", group: "Trabajo", color: "#a56ad4"),
            .init(id: "b", text: "Definir el rol de operaciones", group: "Equipo", color: "#3b82c4"),
            .init(id: "c", text: "Medir la asistencia", group: "Ventas", color: "#4caf7d"),
        ]),
        month: .init(done: 1, total: 3, title: "Mes", items: []),
        money: .init(amount: "€49", detail: "Quedan €1.470", over: false, progress: 0.06, footer: "Día 1 de 31"))
}

// MARK: - Colores

extension Color {
    init(hex: String) {
        var n: UInt64 = 0
        Scanner(string: hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))).scanHexInt64(&n)
        self.init(.sRGB, red: Double((n >> 16) & 0xff) / 255, green: Double((n >> 8) & 0xff) / 255,
                  blue: Double(n & 0xff) / 255, opacity: 1)
    }
}

enum WidgetPalette {
    /// El color del nivel, el mismo de la app.
    static func level(_ level: Int) -> Color {
        switch level {
        case 2:  return Color(hex: "#06b6d4")
        case 3:  return Color(hex: "#d946ef")
        case 4:  return Color(hex: "#fbbf24")
        case 5:  return Color(hex: "#38bdf8")
        case 6:  return Color(hex: "#e2e8f0")
        default: return Color(hex: "#2dd4bf")
        }
    }

    static let income = Color(hex: "#34d399")
    static let expense = Color(hex: "#fb7185")
}

/// El fondo de todos: negro profundo con el resplandor del nivel arriba, o
/// el cielo suave en claro. Crece con el día.
struct WidgetBackdrop: View {
    let level: Int
    let percent: Int
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let color = WidgetPalette.level(level)
        let fuerza = 0.10 + 0.22 * Double(max(0, min(100, percent))) / 100
        ZStack {
            scheme == .dark ? Color(hex: "#0c0e0d") : Color(hex: "#f7fafc")
            RadialGradient(colors: [color.opacity(scheme == .dark ? fuerza : fuerza * 0.9), .clear],
                           center: .topLeading, startRadius: 0, endRadius: 220)
        }
    }
}

/// Los tres aros. En monocromo (el escritorio con una ventana delante, la
/// pantalla de bloqueo) se leen por opacidad, sin depender del color.
struct RingView: View {
    let percent: Int
    let level: Int
    var lineWidth: CGFloat = 7
    var showsNumber = true

    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        let p = Double(max(0, min(100, percent))) / 100
        let color = mode == .fullColor ? WidgetPalette.level(level) : Color.primary
        GeometryReader { geo in
            let lado = min(geo.size.width, geo.size.height)
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    let d = lado - CGFloat(i) * lineWidth * 2.9 - lineWidth
                    ZStack {
                        Circle().stroke(Color.primary.opacity(0.09), lineWidth: lineWidth)
                        Circle()
                            .trim(from: 0, to: max(p, 0.001))
                            .stroke(color.opacity([0.35, 0.65, 1][i]),
                                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: max(d, 4), height: max(d, 4))
                }
                if showsNumber {
                    Text("\(percent)%")
                        .font(.system(size: max(11, lado * 0.15), weight: .black, design: .rounded))
                        .foregroundStyle(color)
                        .minimumScaleFactor(0.6)
                        .contentTransition(.numericText(value: Double(percent)))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .widgetAccentable()
    }
}

struct MicroLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 9, weight: .bold))
            .tracking(1.2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }
}

// MARK: - Toques

/// Marca o desmarca un hábito desde el widget. El cambio se ve al instante
/// (se ajusta el resumen) y queda en la bandeja para que la app lo aplique.
struct ToggleHabitIntent: AppIntent {
    static var title: LocalizedStringResource = "Marcar hábito"
    static var isDiscoverable = false

    @Parameter(title: "Hábito") var habitId: String

    init() {}
    init(habitId: String) { self.habitId = habitId }

    func perform() async throws -> some IntentResult {
        var snap = WidgetShared.read()
        var queda: Bool?
        if let i = snap.habits.firstIndex(where: { $0.id == habitId }) {
            snap.habits[i].done.toggle()
            queda = snap.habits[i].done
            let total = snap.habits.count
            snap.percent = total == 0 ? 0 : Int((Double(snap.habits.filter(\.done).count) / Double(total) * 100).rounded())
            WidgetShared.write(snap)
        }
        WidgetShared.enqueue(WidgetAction(kind: .habit, id: habitId, day: snap.day, done: queda))
        WidgetBell.ring()
        return .result()
    }
}

/// Tacha una prioridad de la semana o del mes.
struct CompleteTaskIntent: AppIntent {
    static var title: LocalizedStringResource = "Completar prioridad"
    static var isDiscoverable = false

    @Parameter(title: "Tarea") var taskId: String

    init() {}
    init(taskId: String) { self.taskId = taskId }

    func perform() async throws -> some IntentResult {
        var snap = WidgetShared.read()
        for campo in [\WidgetSnapshot.week, \WidgetSnapshot.month] {
            if snap[keyPath: campo].items.contains(where: { $0.id == taskId }) {
                snap[keyPath: campo].items.removeAll { $0.id == taskId }
                snap[keyPath: campo].done += 1
            }
        }
        WidgetShared.write(snap)
        WidgetShared.enqueue(WidgetAction(kind: .task, id: taskId, day: snap.day, done: true))
        WidgetBell.ring()
        return .result()
    }
}

/// Avisa a la app de que hay algo en la bandeja. En la Mac la app vive en la
/// barra de menú y lo atiende ya; en el iPhone lo hace al abrirse.
enum WidgetBell {
    static func ring() {
        #if os(macOS)
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name(WidgetShared.inboxNotification), object: nil, userInfo: nil,
            deliverImmediately: true)
        #endif
    }
}

extension View {
    /// El fondo del widget, con la forma que pide cada sistema.
    func congruenceBackground(_ snap: WidgetSnapshot) -> some View {
        containerBackground(for: .widget) { WidgetBackdrop(level: snap.level, percent: snap.percent) }
    }
}
