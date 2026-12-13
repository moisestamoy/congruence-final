import SwiftUI
import UserNotifications

/// Los avisos de Finanzas: por la noche, si el día quedó sin cerrar, y al
/// cruzar el 80 % o el 100 % del presupuesto.
///
/// El de la noche trae dos botones: "No gasté" cierra el día desde la
/// notificación, sin abrir la app; "Anotar" la abre con el gasto nuevo listo
/// para escribir.
enum FinanceReminder {
    static let enabledKey = "fin.reminder.enabled"
    /// Minutos desde medianoche.
    static let minutesKey = "fin.reminder.minutes"
    static let defaultMinutes = 21 * 60 + 30
    static let budgetKey = "fin.budgetAlerts.enabled"
    /// Lo deja puesto la notificación: Finanzas abre un gasto nuevo al verlo.
    static let addNowKey = "fin.addNow"
    static let subsKey = "fin.subs.enabled"
    static let weekKey = "fin.week.enabled"

    static let category = "fin-day"
    static let noSpendAction = "fin-no-spend"
    static let addAction = "fin-add"
    private static let prefix = "fin-day-"

    private static var defaults: UserDefaults { .standard }

    /// En el iPhone vienen encendidos: es donde se anota el día. En la Mac,
    /// el de la noche empieza apagado para no avisar dos veces lo mismo.
    static func registerDefaults() {
        #if os(iOS)
        let nocheDeEntrada = true
        #else
        let nocheDeEntrada = false
        #endif
        defaults.register(defaults: [enabledKey: nocheDeEntrada, budgetKey: true,
                                     minutesKey: defaultMinutes, subsKey: true, weekKey: true])
    }

    static var isEnabled: Bool { defaults.bool(forKey: enabledKey) }
    static var budgetOn: Bool { defaults.bool(forKey: budgetKey) }
    static var minutes: Int { defaults.integer(forKey: minutesKey) }
    static var subsOn: Bool { defaults.bool(forKey: subsKey) }
    static var weekOn: Bool { defaults.bool(forKey: weekKey) }

    /// Al abrir la app: los botones, quién recibe los toques y, si algún
    /// aviso está encendido, el permiso (solo pregunta la primera vez).
    @MainActor
    static func bootstrap(finances: FinanceStore) {
        registerDefaults()
        registerCategory()
        NotificationRouter.shared.finances = finances
        UNUserNotificationCenter.current().delegate = NotificationRouter.shared
        guard isEnabled || budgetOn || subsOn || weekOn else { return }
        Task { @MainActor in
            _ = await askPermission()
            reschedule(finances: finances)
            checkBudget(finances: finances)
        }
    }

    static func askPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// Los botones de la notificación de la noche.
    static func registerCategory() {
        let noGaste = UNNotificationAction(identifier: noSpendAction, title: "No gasté", options: [])
        let anotar = UNNotificationAction(identifier: addAction, title: "Anotar", options: [.foreground])
        let categoria = UNNotificationCategory(identifier: category, actions: [noGaste, anotar],
                                               intentIdentifiers: [], options: [])
        let centro = UNUserNotificationCenter.current()
        centro.getNotificationCategories { existentes in
            centro.setNotificationCategories(existentes.filter { $0.identifier != category }.union([categoria]))
        }
    }

    // MARK: Cierre del día

    private static var pendiente = false

    /// Para llamar en cada cambio: varias seguidas son una sola pasada.
    static func rescheduleSoon(finances: FinanceStore) {
        guard !pendiente else { return }
        pendiente = true
        DispatchQueue.main.async {
            pendiente = false
            MainActor.assumeIsolated {
                reschedule(finances: finances)
                checkBudget(finances: finances)
            }
        }
    }

    /// Los próximos siete días, uno por uno: hoy no hace falta si ya anotaste
    /// algo o lo cerraste.
    @MainActor
    static func reschedule(finances: FinanceStore, now: Date = Date()) {
        let centro = UNUserNotificationCenter.current()
        let cal = Calendar.current
        let dias = (-7..<8).compactMap { cal.date(byAdding: .day, value: $0, to: now) }
        centro.removePendingNotificationRequests(withIdentifiers: dias.map { prefix + FinDate.todayKey($0) })
        scheduleSubscriptions(finances: finances, now: now)
        scheduleWeek(now: now)
        guard isEnabled else { return }

        let inicio = finances.document.config.cycleStartYearMonth ?? ""
        let hora = minutes / 60, minuto = minutes % 60
        for offset in 0..<7 {
            guard let dia = cal.date(byAdding: .day, value: offset, to: now),
                  let cuando = cal.date(bySettingHour: hora, minute: minuto, second: 0, of: dia),
                  cuando > now
            else { continue }
            let clave = FinDate.todayKey(dia)
            guard String(clave.prefix(7)) >= inicio else { continue }
            if offset == 0 && finances.isDayAccounted(clave) { continue }

            let contenido = UNMutableNotificationContent()
            contenido.title = "¿Gastaste algo hoy?"
            contenido.body = "Anótalo ahora o cierra el día sin gastos."
            contenido.sound = .default
            contenido.categoryIdentifier = category
            contenido.userInfo = ["day": clave]
            let partes = cal.dateComponents([.year, .month, .day, .hour, .minute], from: cuando)
            centro.add(UNNotificationRequest(
                identifier: prefix + clave, content: contenido,
                trigger: UNCalendarNotificationTrigger(dateMatching: partes, repeats: false)))
        }
    }

    // MARK: Suscripciones y domingo

    /// Un día antes de cada suscripción de tus fijos, a las 10.
    @MainActor
    static func scheduleSubscriptions(finances: FinanceStore, now: Date = Date()) {
        let centro = UNUserNotificationCenter.current()
        let subs = subsOn ? FinanceEngine.subscriptions(doc: finances.document, now: now).filter(\.isFixed) : []
        let doc = finances.document
        let cal = Calendar.current
        var nuevos: [UNNotificationRequest] = []
        for s in subs {
            guard let dia = cal.date(byAdding: .day, value: -1, to: FinDate.date(s.next)),
                  let cuando = cal.date(bySettingHour: 10, minute: 0, second: 0, of: dia),
                  cuando > now, cuando < now.addingTimeInterval(40 * 86_400) else { continue }
            let contenido = UNMutableNotificationContent()
            contenido.title = "Mañana se cobra \(s.label)"
            let banco = s.account.flatMap { id in doc.config.accounts.first { $0.id == id }?.name }
            contenido.body = Money.format(s.amount, doc: doc) + (banco.map { " de \($0)" } ?? "")
                + ". Si ya no la usas, es el momento de darla de baja."
            contenido.sound = .default
            contenido.userInfo = ["section": AppSection.finances.rawValue]
            let partes = cal.dateComponents([.year, .month, .day, .hour, .minute], from: cuando)
            nuevos.append(UNNotificationRequest(identifier: "fin-sub-\(s.id)-\(s.next)", content: contenido,
                                                trigger: UNCalendarNotificationTrigger(dateMatching: partes, repeats: false)))
        }
        centro.getPendingNotificationRequests { pendientes in
            let viejos = pendientes.map(\.identifier).filter { $0.hasPrefix("fin-sub-") }
            centro.removePendingNotificationRequests(withIdentifiers: viejos)
            for n in nuevos { centro.add(n) }
        }
    }

    /// El domingo a las 19: la semana en tres líneas y una acción.
    static func scheduleWeek(now: Date = Date()) {
        let centro = UNUserNotificationCenter.current()
        let id = "fin-week"
        centro.removePendingNotificationRequests(withIdentifiers: [id])
        guard weekOn else { return }
        let contenido = UNMutableNotificationContent()
        contenido.title = "Tu semana en Finanzas"
        contenido.body = "Cuánto gastaste, dónde más y una sola cosa para la semana que viene."
        contenido.sound = .default
        contenido.userInfo = ["section": AppSection.finances.rawValue]
        centro.add(UNNotificationRequest(
            identifier: id, content: contenido,
            trigger: UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: 19, minute: 0, weekday: 1),
                                                   repeats: true)))
    }

    // MARK: Presupuesto

    /// Si cruzaste un nivel que todavía no se avisó, avisa una vez y lo anota
    /// en el documento, que viaja a tus otros equipos.
    @MainActor
    static func checkBudget(finances: FinanceStore, now: Date = Date()) {
        guard budgetOn else { return }
        let cruces = BudgetWatch.crossings(doc: finances.document, now: now)
        guard !cruces.isEmpty else { return }
        finances.markBudgetAlerts(cruces.flatMap(\.marks))
        for cruce in cruces {
            let contenido = UNMutableNotificationContent()
            contenido.title = cruce.title
            contenido.body = cruce.body
            contenido.sound = .default
            contenido.userInfo = ["section": AppSection.finances.rawValue]
            UNUserNotificationCenter.current().add(UNNotificationRequest(
                identifier: "fin-budget-" + cruce.id, content: contenido, trigger: nil))
        }
    }
}

/// Recibe los toques en las notificaciones. Sin esto, los botones de la
/// noche no harían nada y los avisos de presupuesto no se verían con la app
/// abierta, que es justo cuando acabas de anotar el gasto.
final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationRouter()
    weak var finances: FinanceStore?

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // Los de presupuesto se ven aunque estés en la app; el resto, como
        // antes: con la app abierta no hacen falta.
        if notification.request.identifier.hasPrefix("fin-budget-") {
            completionHandler([.banner, .sound, .list])
        } else {
            completionHandler([])
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let accion = response.actionIdentifier
        let esCierre = response.notification.request.content.categoryIdentifier == FinanceReminder.category
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                if esCierre, accion == FinanceReminder.noSpendAction, let dia = info["day"] as? String {
                    if let finances = self?.finances, !finances.isDayAccounted(dia) {
                        finances.closeDayWithoutSpending(dia)
                    }
                } else if esCierre {
                    // "Anotar" o un toque en la notificación: Finanzas, con el gasto abierto.
                    UserDefaults.standard.set(AppSection.finances.rawValue, forKey: "section")
                    UserDefaults.standard.set(true, forKey: FinanceReminder.addNowKey)
                } else if let seccion = info["section"] as? String {
                    UserDefaults.standard.set(seccion, forKey: "section")
                }
            }
            completionHandler()
        }
    }
}

/// La hoja de los avisos de Finanzas: la noche (y a qué hora) y el presupuesto.
struct FinanceReminderSheet: View {
    @Environment(FinanceStore.self) private var finances
    @Environment(\.dismiss) private var dismiss
    @AppStorage(FinanceReminder.enabledKey) private var enabled = false
    @AppStorage(FinanceReminder.minutesKey) private var minutes = FinanceReminder.defaultMinutes
    @AppStorage(FinanceReminder.budgetKey) private var budgetOn = true
    @AppStorage(FinanceReminder.subsKey) private var subsOn = true
    @AppStorage(FinanceReminder.weekKey) private var weekOn = true
    @State private var denied = false

    private static var deniedText: String {
        #if os(macOS)
        "macOS no dio permiso. Se activa en Configuración del Sistema → Notificaciones → Congruence."
        #else
        "El iPhone no dio permiso. Se activa en Ajustes → Notificaciones → Congruence."
        #endif
    }

    private var time: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60,
                                      second: 0, of: Date()) ?? Date()
            },
            set: { nueva in
                let c = Calendar.current.dateComponents([.hour, .minute], from: nueva)
                minutes = (c.hour ?? 21) * 60 + (c.minute ?? 30)
                FinanceReminder.reschedule(finances: finances)
            }
        )
    }

    /// Encender pide permiso; si no lo dan, el interruptor vuelve a apagarse.
    private func toggle(_ quiere: Bool, set: @escaping (Bool) -> Void) {
        guard quiere else { set(false); FinanceReminder.reschedule(finances: finances); return }
        Task { @MainActor in
            let ok = await FinanceReminder.askPermission()
            set(ok)
            denied = !ok
            FinanceReminder.reschedule(finances: finances)
            FinanceReminder.checkBudget(finances: finances)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Avisos").font(.system(size: 20, weight: .bold)).foregroundStyle(Palette.text)

            VStack(alignment: .leading, spacing: 8) {
                Toggle("¿Gastaste algo hoy?", isOn: Binding(get: { enabled },
                                                           set: { v in toggle(v) { enabled = $0 } }))
                Text("Por la noche, solo si el día sigue sin cerrar. Desde la notificación puedes decir \"No gasté\" o anotar.")
                    .font(.system(size: 11)).foregroundStyle(Palette.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
                if enabled {
                    DatePicker("A las", selection: time, displayedComponents: .hourAndMinute)
                        .transition(.opacity)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Presupuesto al 80 % y al 100 %", isOn: Binding(get: { budgetOn },
                                                                      set: { v in toggle(v) { budgetOn = $0 } }))
                Text("Del total del mes y de cada categoría con límite. Una vez por nivel y por mes.")
                    .font(.system(size: 11)).foregroundStyle(Palette.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Suscripciones, un día antes", isOn: Binding(get: { subsOn },
                                                                   set: { v in toggle(v) { subsOn = $0 } }))
                Text("A las 10 del día anterior a cada cobro de tus fijos que sea una suscripción.")
                    .font(.system(size: 11)).foregroundStyle(Palette.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Revisión del domingo", isOn: Binding(get: { weekOn },
                                                            set: { v in toggle(v) { weekOn = $0 } }))
                Text("Los domingos a las 19: tu semana en tres líneas y una acción.")
                    .font(.system(size: 11)).foregroundStyle(Palette.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }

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
            }
            .buttonStyle(.pressable)
        }
        .toggleStyle(.switch)
        .tint(Palette.accent)
        .padding(26)
        .sheetWidth(400)
        .background(Palette.base)
        .animation(.smooth(duration: 0.25), value: enabled)
    }
}
