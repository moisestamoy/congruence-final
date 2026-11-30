import SwiftUI
import WidgetKit
import AppIntents

@main
struct CongruenceWidgets: WidgetBundle {
    var body: some Widget {
        RingWidget()
        TodayWidget()
        WeekWidget()
        MoneyWidget()
        WriteWidget()
    }
}

private enum Deep {
    static let habits = URL(string: "congruence://habits")!
    static let diary = URL(string: "congruence://diary")!
    static let week = URL(string: "congruence://tasks/semana")!
    static let finances = URL(string: "congruence://finances")!
}

// MARK: - Anillo

struct RingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CongruenceRing", provider: SnapshotProvider()) { entry in
            RingWidgetView(snap: entry.snapshot)
                .congruenceBackground(entry.snapshot)
                .widgetURL(Deep.habits)
        }
        .configurationDisplayName("Anillo")
        .description("Tu día de un vistazo: cuánto llevas cumplido y tu racha.")
        #if os(iOS)
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryInline])
        #else
        .supportedFamilies([.systemSmall])
        #endif
    }
}

private struct RingWidgetView: View {
    let snap: WidgetSnapshot
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        #if os(iOS)
        case .accessoryCircular:
            ZStack {
                Circle().stroke(Color.primary.opacity(0.25), lineWidth: 5)
                Circle().trim(from: 0, to: max(Double(snap.percent) / 100, 0.001))
                    .stroke(Color.primary, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(snap.percent)").font(.system(size: 15, weight: .bold, design: .rounded))
            }
            .padding(3)
        case .accessoryInline:
            Text("Congruence · \(snap.percent)%")
        #endif
        default:
            VStack(spacing: 8) {
                RingView(percent: snap.percent, level: snap.level, lineWidth: 6.5)
                MicroLabel(text: snap.streak > 0
                           ? "Racha · \(snap.streak) día\(snap.streak == 1 ? "" : "s")"
                           : "Estabilidad")
            }
        }
    }
}

// MARK: - Hoy

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CongruenceToday", provider: SnapshotProvider()) { entry in
            TodayWidgetView(snap: entry.snapshot)
                .congruenceBackground(entry.snapshot)
                .widgetURL(Deep.habits)
        }
        .configurationDisplayName("Hoy")
        .description("Tus hábitos del día. Se marcan desde aquí.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

private struct TodayWidgetView: View {
    let snap: WidgetSnapshot
    @Environment(\.widgetFamily) private var family

    private var limit: Int { family == .systemLarge ? 8 : 4 }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            RingView(percent: snap.percent, level: snap.level, lineWidth: family == .systemLarge ? 8 : 7)
                .frame(width: family == .systemLarge ? 120 : 96)
                .frame(maxHeight: family == .systemLarge ? 120 : .infinity)

            VStack(alignment: .leading, spacing: 4) {
                if snap.habits.isEmpty {
                    Text("Crea tu primer hábito en Congruence.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(snap.habits.prefix(limit)) { habit in HabitRow(habit: habit) }
                    if snap.habits.count > limit {
                        Text("+\(snap.habits.count - limit) más")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 8)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct HabitRow: View {
    let habit: WidgetSnapshot.Habit
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        if habit.isDiary {
            // No se marca: se cumple escribiendo.
            Link(destination: URL(string: "congruence://diary")!) { label }
        } else {
            Button(intent: ToggleHabitIntent(habitId: habit.id)) { label }
                .buttonStyle(.plain)
        }
    }

    private var label: some View {
        let color = mode == .fullColor ? Color(hex: habit.color) : Color.primary
        return HStack(spacing: 7) {
            ZStack {
                Circle().stroke(habit.done ? color : Color.primary.opacity(0.3), lineWidth: 1.5)
                if habit.done { Circle().fill(color).padding(3) }
            }
            .frame(width: 15, height: 15)
            Text(habit.title.capitalized(with: Locale(identifier: "es")))
                .font(.system(size: 12, weight: habit.done ? .semibold : .medium))
                .foregroundStyle(habit.done ? color : Color.primary.opacity(0.85))
                .lineLimit(1)
            Spacer(minLength: 0)
            if habit.isDiary && !habit.done {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(habit.done ? color.opacity(0.16) : Color.primary.opacity(0.06)))
        .contentShape(Rectangle())
    }
}

// MARK: - Semana

struct WeekWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CongruenceWeek", provider: SnapshotProvider()) { entry in
            WeekWidgetView(snap: entry.snapshot)
                .congruenceBackground(entry.snapshot)
                .widgetURL(Deep.week)
        }
        .configurationDisplayName("Semana")
        .description("Tus prioridades de la semana y cuánto llevas. Se tachan desde aquí.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

private struct WeekWidgetView: View {
    let snap: WidgetSnapshot
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        let foco = snap.week
        let limit = family == .systemLarge ? 9 : 3
        let accent = mode == .fullColor ? WidgetPalette.level(snap.level) : Color.primary
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                MicroLabel(text: "Semana")
                Spacer()
                if foco.total > 0 {
                    Text("\(foco.done) de \(foco.total)")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.09))
                    Capsule().fill(accent)
                        .frame(width: foco.total == 0 ? 0 : geo.size.width * CGFloat(foco.done) / CGFloat(foco.total))
                }
            }
            .frame(height: 3)
            .widgetAccentable()

            if foco.items.isEmpty {
                Text(foco.total > 0 ? "Todo lo de la semana está hecho." : "Marca una tarea con !s para verla aquí.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxHeight: .infinity, alignment: .center)
            } else {
                ForEach(foco.items.prefix(limit)) { item in
                    HStack(spacing: 7) {
                        Button(intent: CompleteTaskIntent(taskId: item.id)) {
                            Circle().stroke(Color.primary.opacity(0.35), lineWidth: 1.5)
                                .frame(width: 14, height: 14)
                                .frame(width: 20, height: 20)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Text(item.text)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if !item.group.isEmpty {
                            Text(item.group)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(mode == .fullColor ? Color(hex: item.color) : .secondary)
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: - Hoy puedes gastar

struct MoneyWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CongruenceMoney", provider: SnapshotProvider()) { entry in
            MoneyWidgetView(snap: entry.snapshot)
                .congruenceBackground(entry.snapshot)
                .widgetURL(Deep.finances)
        }
        .configurationDisplayName("Hoy puedes gastar")
        .description("Lo que te queda para hoy sin salirte del presupuesto del mes.")
        #if os(iOS)
        .supportedFamilies([.systemSmall, .accessoryRectangular])
        #else
        .supportedFamilies([.systemSmall])
        #endif
    }
}

private struct MoneyWidgetView: View {
    let snap: WidgetSnapshot
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        let m = snap.money
        let color = mode == .fullColor ? (m.over ? WidgetPalette.expense : WidgetPalette.income) : Color.primary
        switch family {
        #if os(iOS)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text(m.over ? "Hoy te pasaste" : "Hoy puedes gastar").font(.system(size: 11))
                Text(m.startsOn == nil ? m.amount : "Desde el \(m.startsOn ?? "")")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        #endif
        default:
            VStack(alignment: .leading, spacing: 0) {
                MicroLabel(text: m.over ? "Hoy te pasaste" : "Hoy puedes gastar")
                Spacer(minLength: 6)
                if let inicio = m.startsOn {
                    Text("Empiezas el")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                    Text(inicio)
                        .font(.system(size: 19, weight: .bold))
                        .minimumScaleFactor(0.6)
                        .lineLimit(2)
                } else if m.amount.isEmpty {
                    Text("Prepara tu mes en Finanzas.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                } else {
                    Text(m.amount)
                        .font(.system(size: 36, weight: .black, design: .rounded))
                        .foregroundStyle(color)
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                        .widgetAccentable()
                    Text(m.detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.09))
                        Capsule().fill(color).frame(width: geo.size.width * CGFloat(min(max(m.progress, 0), 1)))
                    }
                }
                .frame(height: 3)
                Text(m.footer)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .padding(.top, 5)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Escribir

/// Sólo la pregunta. Sin racha ni contador: en el Diario no va nada que se
/// parezca a una obligación.
struct WriteWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CongruenceWrite", provider: SnapshotProvider()) { entry in
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(WidgetPalette.level(entry.snapshot.level))
                    .widgetAccentable()
                Spacer(minLength: 6)
                Text("¿Qué está ocupando espacio en tu cabeza?")
                    .font(.system(size: 16, design: .serif))
                    .lineSpacing(2)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 6)
                MicroLabel(text: "Diario")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .congruenceBackground(entry.snapshot)
            .widgetURL(Deep.diary)
        }
        .configurationDisplayName("Escribir")
        .description("Un toque y estás escribiendo en tu Diario.")
        .supportedFamilies([.systemSmall])
    }
}
