import SwiftUI

@main
struct CongruenceApp: App {
    @State private var store: HabitStore
    @State private var finances: FinanceStore
    @State private var tasks: DiaryStore
    @State private var pillars: PillarStore
    @State private var whoop: WhoopStore
    @State private var bodyStore: BodyStore
    @State private var auth: AuthService
    @State private var sync: SyncService

    @AppStorage("section") private var sectionRaw = AppSection.habits.rawValue
    @Environment(\.scenePhase) private var scenePhase

    init() {
        BrandFont.register()
        let arranque = Perf.now()
        Perf.watchStalls()
        defer { Perf.note("arranque: stores listos", since: arranque) }
        let store = HabitStore()
        let finances = FinanceStore()
        let tasks = DiaryStore()
        let pillars = PillarStore()
        let whoop = WhoopStore()
        let bodyStore = BodyStore()
        // Los hábitos que se cumplen con el cuerpo se ponen al día cuando llega un dato nuevo.
        store.whoopDays = { [weak whoop] in whoop?.days ?? [:] }
        whoop.onChange = { [weak store, weak whoop] in
            store?.syncWhoop()
            if let store, let whoop { MainActor.assumeIsolated { BodyReminder.refresh(whoop: whoop, habits: store) } }
        }
        let auth = AuthService()
        // Escribir en el Diario cumple su hábito: los dos stores se avisan.
        store.diaryDays = { [weak tasks] in tasks?.diaryDays() ?? [] }
        tasks.onNotesChange = { [weak store] in store?.syncDiary() }
        // Marcar desde un widget, la barra de menú u otro dispositivo también
        // quita el recordatorio de hoy.
        // Día nuevo con la app abierta: el Diario puede cumplir su hábito y
        // los recordatorios se corren un día.
        DayClock.shared.onChange = { [weak store, weak whoop] in
            guard let store else { return }
            store.syncDiary()
            MainActor.assumeIsolated {
                HabitReminder.reschedule(habits: store)
                if let whoop { BodyReminder.refresh(whoop: whoop, habits: store) }
                if let finances = NotificationRouter.shared.finances {
                    FinanceReminder.reschedule(finances: finances)
                }
            }
        }
        store.onMarksChange = { [weak store] in
            if let store { HabitReminder.rescheduleSoon(habits: store) }
        }
        // Anotar, cerrar el día o bajar un gasto del Atajo: el aviso de la
        // noche se corre y el presupuesto se vuelve a mirar.
        finances.onDocumentChange = { [weak finances] in
            if let finances { FinanceReminder.rescheduleSoon(finances: finances) }
        }
        MainActor.assumeIsolated { FinanceReminder.bootstrap(finances: finances) }
        _store = State(initialValue: store)
        _finances = State(initialValue: finances)
        _tasks = State(initialValue: tasks)
        _pillars = State(initialValue: pillars)
        _whoop = State(initialValue: whoop)
        _bodyStore = State(initialValue: bodyStore)
        _auth = State(initialValue: auth)
        let sync = SyncService(habits: store, finances: finances, tasks: tasks, pillars: pillars, auth: auth)
        sync.whoop = whoop
        sync.body = bodyStore
        _sync = State(initialValue: sync)
        // Después de enganchar la sincronización: si esto marca días del
        // Diario, el cambio queda anotado para subir. Antes corría primero y
        // esas marcas se guardaban acá pero nunca llegaban a la nube.
        store.syncDiary()
        store.syncWhoop()
    }

    @AppStorage(AppTheme.storageKey) private var themeRaw = AppTheme.system.rawValue

    var body: some Scene {
        WindowGroup {
            RootView()
                // Antes de los .environment: así recibe los stores.
                .background(WidgetSync())
                .environment(store)
                .environment(finances)
                .environment(tasks)
                .environment(pillars)
                .environment(whoop)
                .environment(bodyStore)
                .environment(auth)
                .environment(sync)
                // Sistema, Oscuro o Marco negro: se elige en Configuración.
                .background(AppBackground())
                .preferredColorScheme(AppTheme(rawValue: themeRaw)?.windowScheme)
                // Un widget abre la app en su sección, en la ventana que ya está.
                .onOpenURL { WidgetBridge.open($0) }
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                .task {
                    #if os(macOS)
                    // ⌘⇧Espacio desde cualquier app: una línea al diario de hoy.
                    QuickCapture.shared.install(store: tasks, finances: finances)
                    #endif
                    await sync.refresh()
                    HabitReminder.reschedule(habits: store)
                    BodyReminder.refresh(whoop: whoop, habits: store)
                }
                #if os(macOS)
                // En la Mac `scenePhase` casi no cambia: volver a la ventana
                // desde otra app no lo mueve, y lo borrado en otro lado seguía
                // en pantalla hasta reabrir. Se baja al volver y cada minuto.
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    DayClock.shared.check()
                    Task { await sync.refresh() }
                }
                // Un solo reloj por ventana. Como `Timer.publish` en el cuerpo de
                // la app se volvía a crear en cada redibujo (cada cambio de
                // sección), el minuto nunca era un minuto.
                .task {
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(60))
                        // Red de seguridad del cambio de día: si la Mac durmió
                        // justo en el corte, se nota a más tardar en un minuto.
                        DayClock.shared.check()
                        guard !Task.isCancelled, NSApplication.shared.isActive else { continue }
                        await sync.refresh()
                    }
                }
                #endif
                // Igual que la web al volver a la pestaña: al volver a la app, baja.
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        DayClock.shared.check()
                        Task { await sync.refresh() }
                        HabitReminder.reschedule(habits: store)
                    }
                }
        }
        .commands {
            #if os(macOS)
            // ⌘, donde lo busca cualquiera que use una Mac.
            CommandGroup(replacing: .appSettings) {
                Button("Configuración…") {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) {
                        sectionRaw = AppSection.settings.rawValue
                    }
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            #endif
            // ⌘1 a ⌘5: cambiar de sección sin buscar la barra con el ratón.
            CommandMenu("Ir a") {
                ForEach(Array(AppSection.main.enumerated()), id: \.element) { i, section in
                    Button(section.label) {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) {
                            sectionRaw = section.rawValue
                        }
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                }
            }
        }
        #if os(macOS)
        .defaultSize(width: 1280, height: 820)
        // Una barra de título baja y sin el nombre: sólo los semáforos y el
        // botón de la barra lateral.
        .windowToolbarStyle(.unifiedCompact(showsTitle: false))
        .windowResizability(.contentMinSize)
        #endif

        #if os(macOS)
        // En la barra de menú: el porcentaje del día a la vista, y la app viva
        // aunque cierres la ventana, que es lo que mantiene el atajo de captura.
        MenuBarExtra {
            MenuBarContent().environment(store).environment(finances).environment(tasks)
        } label: {
            MenuBarLabel().environment(store)
        }
        // Un panel y no un menú: así caben las listas y los campos de escribir.
        .menuBarExtraStyle(.window)
        #endif
    }
}
