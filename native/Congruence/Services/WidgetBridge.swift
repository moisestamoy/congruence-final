import SwiftUI
import WidgetKit

/// El puente con los widgets: arma el resumen del día, lo deja en la carpeta
/// compartida y aplica lo que se tocó desde un widget.
enum WidgetBridge {
    @MainActor
    static func snapshot(habits: HabitStore, tasks: TaskStore, finances: FinanceStore) -> WidgetSnapshot {
        let hoy = HabitDay.key(HabitDay.current())
        var snap = WidgetSnapshot()
        snap.day = hoy
        snap.percent = max(0, habits.congruence(on: hoy))
        snap.streak = habits.streak()
        snap.level = habits.level(for: snap.streak)
        snap.habits = habits.document.habits.filter { !$0.isArchived }.map {
            .init(id: $0.id, title: $0.title, icon: $0.icon ?? "", color: $0.color,
                  done: $0.log(on: hoy)?.completed == true, isDiary: $0.isDiary)
        }
        snap.week = focus(.week, tasks: tasks)
        snap.month = focus(.month, tasks: tasks)
        snap.money = money(finances.document)
        return snap
    }

    @MainActor
    private static func focus(_ foco: TaskFocus, tasks: TaskStore) -> WidgetSnapshot.Focus {
        let cuenta = tasks.focusCount(foco)
        let items = tasks.noteLines().filter { $0.focus == foco }.prefix(12).map { t -> WidgetSnapshot.Priority in
            let g = tasks.group(t.groupId)
            return .init(id: t.id, text: t.text, group: g?.name ?? "", color: g?.color ?? "#8b918f")
        }
        return .init(done: cuenta.done, total: cuenta.total, title: foco.label, items: Array(items))
    }

    private static func money(_ doc: FinancesDocument) -> WidgetSnapshot.Money {
        var m = WidgetSnapshot.Money()
        let c = FinanceEngine.calendar.dateComponents([.year, .month, .day], from: Date())
        let dias = FinanceEngine.daysIn(c.year!, c.month!)
        if let inicio = FinanceEngine.pendingStart(doc: doc) {
            let d = FinanceEngine.calendar.date(from: DateComponents(year: inicio.year, month: inicio.month, day: 1))!
            m.startsOn = DateFormatter.es("d 'de' MMMM").string(from: d)
            m.footer = "Hasta entonces no se descuenta nada"
            return m
        }
        guard let a = FinanceEngine.allowance(doc: doc) else { return m }
        m.over = a.today < 0
        m.amount = Money.format(abs(a.today), doc: doc)
        m.detail = "Quedan \(Money.format(max(0, a.remaining), doc: doc))"
        m.progress = Double(c.day!) / Double(dias)
        m.footer = "Día \(c.day!) de \(dias)"
        return m
    }

    private static var lastPublished: WidgetSnapshot?

    @MainActor
    static func publish(_ snap: WidgetSnapshot) {
        // Lo mismo que ya se publicó: nada que escribir ni que recargar.
        guard snap != lastPublished else { return }
        lastPublished = snap
        WidgetShared.write(snap)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Lo que se tocó en un widget mientras la app no miraba.
    @MainActor
    static func drainInbox(habits: HabitStore, tasks: TaskStore) {
        let pendientes = WidgetShared.drainInbox()
        guard !pendientes.isEmpty else { return }
        for accion in pendientes {
            switch accion.kind {
            case .habit:
                guard let h = habits.document.habits.first(where: { $0.id == accion.id }), !h.isDiary else { continue }
                let hecho = h.log(on: accion.day)?.completed == true
                // El toque dice cómo tiene que quedar. Si ya está así (lo
                // marcaste en otro lado, o el widget mostraba algo viejo), no
                // se toca: antes se invertía y desmarcaba lo hecho.
                if let queda = accion.done, queda == hecho { continue }
                if h.type == .numeric {
                    habits.setValue(hecho ? 0 : h.goal, for: h.id, on: accion.day)
                } else {
                    habits.toggle(h.id, on: accion.day)
                }
            case .task:
                if tasks.document.tasks.contains(where: { $0.id == accion.id && !$0.completed }) {
                    tasks.toggleTask(accion.id)
                }
            }
        }
    }

    /// `congruence://habits`, `…/diary`, `…/tasks/semana`, `…/finances`.
    static func open(_ url: URL) {
        guard url.scheme == "congruence" else { return }
        let destino: AppSection
        switch url.host {
        case "diary":
            destino = .diary
            UserDefaults.standard.set(true, forKey: "diary.writeNow")
        case "tasks":
            destino = .tasks
            if let tab = url.pathComponents.dropFirst().first {
                UserDefaults.standard.set(tab, forKey: "tasks.pendingTab")
            }
        case "finances": destino = .finances
        default:         destino = .habits
        }
        UserDefaults.standard.set(destino.rawValue, forKey: "section")
    }
}

/// Invisible: mira los datos y, cuando el resumen cambia, lo publica.
struct WidgetSync: View {
    @Environment(HabitStore.self) private var habits
    @Environment(TaskStore.self) private var tasks
    @Environment(FinanceStore.self) private var finances
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        // Depende del día: si cambia con la app abierta, se vuelve a dibujar.
        let _ = DayClock.shared.stamp
        let snap = WidgetBridge.snapshot(habits: habits, tasks: tasks, finances: finances)
        Color.clear
            // Se publica cuando el resumen deja de cambiar un segundo: escribir
            // una nota no reescribe el archivo ni recarga los widgets letra
            // por letra. Cada cambio nuevo cancela la espera anterior.
            .task(id: snap) {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                WidgetBridge.publish(snap)
            }
            .onChange(of: scenePhase, initial: true) { _, fase in
                if fase == .active { WidgetBridge.drainInbox(habits: habits, tasks: tasks) }
                // Al irse la app no se espera: lo último queda publicado.
                else { WidgetBridge.publish(snap) }
            }
            #if os(macOS)
            // Un toque en un widget del escritorio: la app lo aplica ya.
            .onReceive(DistributedNotificationCenter.default().publisher(
                for: Notification.Name(WidgetShared.inboxNotification))) { _ in
                WidgetBridge.drainInbox(habits: habits, tasks: tasks)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                WidgetBridge.drainInbox(habits: habits, tasks: tasks)
            }
            #endif
    }
}
