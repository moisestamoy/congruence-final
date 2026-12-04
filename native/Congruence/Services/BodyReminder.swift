import SwiftUI
import UserNotifications

/// Los dos avisos de Cuerpo: por la mañana, cómo llegas; por la noche, que
/// toca ir cerrando.
///
/// El de la mañana no tiene hora fija: sale cuando WHOOP manda la recuperación
/// del día, y solo una vez. El de la noche se programa para los próximos siete
/// días, media hora antes de tu hora de acostarte.
enum BodyReminder {
    static let briefKey = "body.brief.enabled"
    static let bedtimeKey = "body.bedtime.enabled"
    private static let lastBriefKey = "body.brief.lastDay"
    private static let prefix = "body-bedtime-"
    /// Pasada esta hora ya no es un aviso de la mañana.
    private static let limiteMañana = 14

    private static var defaults: UserDefaults { .standard }
    static var briefOn: Bool { defaults.bool(forKey: briefKey) }
    static var bedtimeOn: Bool { defaults.bool(forKey: bedtimeKey) }

    static func askPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// Tu hora de acostarte: la del hábito que se cumple acostándote a tiempo
    /// y, si no hay, tu media de los últimos 30 días.
    static func bedtime(whoop: WhoopStore, habits: HabitStore) -> Int? {
        for h in habits.habits where !h.isArchived {
            if case .bedtime(let m)? = h.whoopRule { return m % 1440 }
        }
        return BodyEngine(days: whoop.days, today: HabitDay.key(HabitDay.current())).sleep(last: 30, goal: 7).bedtime
    }

    /// Para llamar cuando llegan datos de WHOOP, al abrir y al cambiar de día.
    @MainActor
    static func refresh(whoop: WhoopStore, habits: HabitStore, now: Date = Date()) {
        morning(whoop: whoop, now: now)
        evening(whoop: whoop, habits: habits, now: now)
    }

    @MainActor
    private static func morning(whoop: WhoopStore, now: Date) {
        guard briefOn else { return }
        let hoy = HabitDay.key(now)   // el día de calendario: WHOOP cuenta la noche en el día que despiertas
        guard defaults.string(forKey: lastBriefKey) != hoy,
              let aviso = WhoopReading(day: hoy, in: whoop.days)?.brief else { return }
        // Se anota aunque sea tarde: abrir la app a las seis de la tarde no
        // debe traer el aviso de la mañana.
        defaults.set(hoy, forKey: lastBriefKey)
        guard Calendar.current.component(.hour, from: now) < limiteMañana else { return }

        let contenido = UNMutableNotificationContent()
        contenido.title = aviso.title
        contenido.body = aviso.body
        contenido.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "body-brief-" + hoy, content: contenido, trigger: nil))
    }

    @MainActor
    private static func evening(whoop: WhoopStore, habits: HabitStore, now: Date) {
        let centro = UNUserNotificationCenter.current()
        let cal = Calendar.current
        let dias = (-2..<9).compactMap { cal.date(byAdding: .day, value: $0, to: now) }
        centro.removePendingNotificationRequests(withIdentifiers: dias.map { prefix + HabitDay.key($0) })
        guard bedtimeOn, let hora = bedtime(whoop: whoop, habits: habits) else { return }

        let aviso = WhoopReading.windDown(bedtime: hora)
        for offset in 0..<7 {
            guard let dia = cal.date(byAdding: .day, value: offset, to: now),
                  let cuando = cal.date(bySettingHour: aviso / 60, minute: aviso % 60, second: 0, of: dia),
                  cuando > now else { continue }
            let contenido = UNMutableNotificationContent()
            contenido.title = "En media hora, a la cama"
            contenido.body = "Tu hora es \(WhoopRule.text(minutes: hora)). Ve cerrando el día."
            contenido.sound = .default
            let partes = cal.dateComponents([.year, .month, .day, .hour, .minute], from: cuando)
            centro.add(UNNotificationRequest(
                identifier: prefix + HabitDay.key(dia), content: contenido,
                trigger: UNCalendarNotificationTrigger(dateMatching: partes, repeats: false)))
        }
    }
}

/// La hoja de los avisos de Cuerpo.
struct BodyReminderSheet: View {
    @Environment(WhoopStore.self) private var whoop
    @Environment(HabitStore.self) private var habits
    @Environment(\.dismiss) private var dismiss
    @AppStorage(BodyReminder.briefKey) private var brief = false
    @AppStorage(BodyReminder.bedtimeKey) private var bedtime = false
    @State private var denied = false

    private static var deniedText: String {
        #if os(macOS)
        "macOS no dio permiso. Se activa en Configuración del Sistema → Notificaciones → Congruence."
        #else
        "El iPhone no dio permiso. Se activa en Ajustes → Notificaciones → Congruence."
        #endif
    }

    private func interruptor(_ titulo: String, _ detalle: String, _ valor: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(titulo, isOn: Binding(
                get: { valor.wrappedValue },
                set: { quiere in
                    guard quiere else {
                        valor.wrappedValue = false
                        BodyReminder.refresh(whoop: whoop, habits: habits)
                        return
                    }
                    Task { @MainActor in
                        let ok = await BodyReminder.askPermission()
                        valor.wrappedValue = ok
                        denied = !ok
                        BodyReminder.refresh(whoop: whoop, habits: habits)
                    }
                }
            ))
            .toggleStyle(.switch)
            .tint(Palette.accent)
            Text(detalle)
                .font(.system(size: 11)).foregroundStyle(Palette.textFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    var body: some View {
        let hora = BodyReminder.bedtime(whoop: whoop, habits: habits)
        VStack(alignment: .leading, spacing: 20) {
            Text("Avisos de Cuerpo").font(.system(size: 20, weight: .bold)).foregroundStyle(Palette.text)
            interruptor("Cómo llegas, por la mañana",
                        "Cuando WHOOP manda tu recuperación: el número, el sueño y una línea. Una vez al día, y solo antes de las 14:00.",
                        $brief)
            interruptor("Hora de ir cerrando",
                        hora.map { "Media hora antes de tu hora de acostarte: hoy sería a las \(WhoopRule.text(minutes: WhoopReading.windDown(bedtime: $0)))." }
                            ?? "Media hora antes de tu hora de acostarte. Todavía no hay noches suficientes para saber cuál es.",
                        $bedtime)
            if denied {
                Text(Self.deniedText)
                    .font(.system(size: 11)).foregroundStyle(Palette.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Listo") { dismiss() }
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Palette.accent)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.pressable)
            }
        }
        .padding(26)
        .sheetWidth(400)
        .background(Palette.base)
    }
}
