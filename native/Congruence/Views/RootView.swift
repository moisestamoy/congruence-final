import SwiftUI
#if os(macOS)
import AppKit
#endif

/// El marco de la app: la barra lateral y la sección elegida.
struct RootView: View {
    @AppStorage("section") private var sectionRaw = AppSection.habits.rawValue
    @State private var isLoggingIn = false
    @Environment(HabitStore.self) private var habits
    /// El deshacer de la ventana: los stores anotan acá sus cambios.
    @Environment(\.undoManager) private var undoManager
    /// Hay una hoja abierta sobre la ventana: lo de atrás retrocede un poco.
    @State private var sheetOpen = false
    /// El teclado del teléfono está arriba: la barra de abajo se esconde
    /// detrás de él en vez de subir con él y robar media pantalla.
    @State private var keyboardUp = false
    /// Sube con cada toque del + de la barra, aparte para cada sección: así
    /// sólo la pantalla visible lo atiende, aunque las demás sigan armadas.
    @State private var plusTicks: [AppSection: Int] = [:]
    /// Las secciones ya abiertas, que quedan armadas detrás.
    @State private var visited: Set<AppSection> = []

    private var section: Binding<AppSection> {
        Binding(
            get: { AppSection(rawValue: sectionRaw) ?? .habits },
            set: { Perf.mark("sección \($0.rawValue)"); sectionRaw = $0.rawValue }
        )
    }

    var body: some View {
        // Depende del día: si cambia con la app abierta, se vuelve a dibujar.
        let _ = DayClock.shared.stamp
        GeometryReader { geo in
            let compact = isCompact(width: geo.size.width)
            Group {
                if compact {
                    // En el teléfono la navegación va abajo, bajo el pulgar.
                    content
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            if !keyboardUp {
                                PhoneTabBar(selection: section, onLogin: { isLoggingIn = true },
                                            onPlus: { plusTicks[section.wrappedValue, default: 0] += 1 })
                            }
                        }
                } else {
                    HStack(spacing: 0) {
                        Sidebar(selection: section, onLogin: { isLoggingIn = true })
                        content
                    }
                }
            }
            .environment(\.isCompact, compact)
            // Al abrir una hoja, la ventana se aleja apenas y se oscurece: la
            // hoja viene hacia ti y lo demás espera detrás.
            .scaleEffect(sheetOpen ? 0.975 : 1)
            .brightness(sheetOpen ? -0.04 : 0)
            .animation(.spring(response: 0.4, dampingFraction: 0.86), value: sheetOpen)
        }
        .respectingReduceMotion()
        .onChange(of: undoManager, initial: true) { _, nuevo in
            if let nuevo { UndoCenter.shared.manager = nuevo }
        }
        .background(alignment: .top) { dayGlow }
        .sheet(isPresented: $isLoggingIn) { LoginSheet() }
        #if os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willBeginSheetNotification)) { _ in
            sheetOpen = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEndSheetNotification)) { _ in
            sheetOpen = false
        }
        #endif
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardUp = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardUp = false
        }
        #endif
        #if DEBUG && os(macOS)
        .onAppear {
            if Compact.debugPhone { PhoneWindow.shrink() } else { PhoneWindow.restoreIfShrunk() }
        }
        #endif
    }

    private func isCompact(width: CGFloat) -> Bool {
        #if DEBUG
        if Compact.debugPhone { return true }
        #endif
        return width < Compact.threshold
    }

    /// Las secciones que ya abriste quedan armadas detrás, quietas y sin
    /// recibir clics ni atajos. Volver a una es sólo mostrarla: armarla de
    /// nuevo costaba entre medio segundo y un segundo cada vez.
    private var content: some View {
        let actual = section.wrappedValue
        return ZStack {
            ForEach(AppSection.allCases.filter { $0 == actual || ($0 != .settings && visited.contains($0)) }) { s in
                let activa = s == actual
                page(s)
                    .environment(\.phonePlus, PhonePlus(tick: plusTicks[s] ?? 0))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .opacity(activa ? 1 : 0)
                    // La pantalla nueva entra desde el lado de la barra, que
                    // es de donde la pediste; la anterior sólo se apaga.
                    .offset(x: activa ? 0 : -16)
                    .animation(.easeOut(duration: 0.22), value: activa)
                    .allowsHitTesting(activa)
                    .disabled(!activa)
                    .accessibilityHidden(!activa)
                    .zIndex(activa ? 1 : 0)
            }
        }
        .onChange(of: actual, initial: true) { _, s in visited.insert(s) }
        // Sólo ocupa lugar si hay algo que avisar.
        .safeAreaInset(edge: .top, spacing: 0) {
            DataNotice(onLogin: { isLoggingIn = true })
        }
    }

    @ViewBuilder
    private func page(_ s: AppSection) -> some View {
        switch s {
        case .habits:   TodayView()
        case .finances: FinancesView()
        case .diary:    DiaryView()
        case .body:     BodyView()
        case .stats:    StatsView()
        case .settings: SettingsView(onLogin: { isLoggingIn = true })
        }
    }

    /// El color de tu día, muy tenue, arriba de todo. Gris al empezar, en el
    /// color de tu nivel cuando lo cierras. Se nota sin mirarlo.
    private var dayGlow: some View {
        let hoy = max(0, habits.congruence(on: HabitDay.key(HabitDay.current())))
        let color = LevelColors.forLevel(habits.level(for: habits.streak())).primary
        return Ellipse()
            .fill(RadialGradient(colors: [Palette.nightGlow(color, 0.16 * Double(hoy) / 100), .clear],
                                 center: .center, startRadius: 0, endRadius: 520))
            .frame(width: 1100, height: 420)
            .offset(y: -210)
            .blur(radius: 30)
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 2.5), value: hoy)
            .ignoresSafeArea()
    }
}

#if DEBUG && os(macOS)
/// Achica la ventana principal a un iPhone 16 (393 × 852), y al volver a
/// abrir sin el modo de prueba le devuelve el tamaño que tenía: macOS
/// recuerda el último tamaño y si no, la app quedaría angosta para siempre.
enum PhoneWindow {
    private static let savedKey = "debugPhone.previousFrame"

    private static var mainWindow: NSWindow? {
        NSApp.windows.first(where: { !($0 is NSPanel) && $0.canBecomeMain })
    }

    static func shrink() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard let ventana = mainWindow else { return }
            if UserDefaults.standard.string(forKey: savedKey) == nil {
                UserDefaults.standard.set(NSStringFromRect(ventana.frame), forKey: savedKey)
            }
            ventana.contentMinSize = NSSize(width: 320, height: 480)
            ventana.setContentSize(NSSize(width: 393, height: 852))
        }
    }

    static func restoreIfShrunk() {
        guard let guardado = UserDefaults.standard.string(forKey: savedKey) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            mainWindow?.setFrame(NSRectFromString(guardado), display: true, animate: false)
            UserDefaults.standard.removeObject(forKey: savedKey)
        }
    }
}
#endif
