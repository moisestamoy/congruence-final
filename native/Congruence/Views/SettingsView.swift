import SwiftUI

/// Configuración: lo que antes eran tres botones sueltos al pie de la barra
/// (apariencia, fondo y cuenta), más empezar de cero. Cada cosa con su nombre
/// y todas las opciones a la vista, en vez de un icono que rota al tocarlo.
struct SettingsView: View {
    var onLogin: () -> Void = {}

    @AppStorage("appearance") private var appearanceRaw = Appearance.system.rawValue
    @AppStorage("translucency") private var translucencyRaw = Translucency.medium.rawValue
    @Environment(AuthService.self) private var auth
    @Environment(SyncService.self) private var sync
    @Environment(FinanceStore.self) private var finances
    @Environment(TaskStore.self) private var tasks
    @Environment(\.isCompact) private var isCompact

    @State private var startingOver = false
    @State private var confirmingSignOut = false

    private var sideMargin: CGFloat { isCompact ? 18 : 28 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Text("Configuración")
                    .font(.system(size: isCompact ? 30 : 34, weight: .black))
                    .tracking(-0.8)
                    .foregroundStyle(Palette.text)

                section("Apariencia") {
                    row("Tema", detail: "Claro, oscuro, o el que tenga tu equipo.") {
                        options(Appearance.allCases, selected: Appearance(rawValue: appearanceRaw) ?? .system,
                                label: \.label) { appearanceRaw = $0.rawValue }
                    }
                    #if os(macOS)
                    divider
                    row("Fondo de la ventana", detail: "Cuánto deja ver lo que hay detrás.") {
                        options(Translucency.allCases, selected: Translucency(rawValue: translucencyRaw) ?? .medium,
                                label: \.label) { translucencyRaw = $0.rawValue }
                    }
                    #endif
                    divider
                    row("Sonidos", detail: "Al completar una tarea o guardar una nota.") {
                        Toggle("", isOn: Binding(get: { tasks.document.soundEnabled },
                                                 set: { _ in tasks.toggleSound() }))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .tint(Palette.accent)
                    }
                }

                section("Cuenta") {
                    if let session = auth.session {
                        row(session.email, detail: statusText) {
                            action("Sincronizar ahora") { Task { await sync.refresh() } }
                        }
                        divider
                        row("Cerrar sesión", detail: "Tus datos quedan en la nube y en este equipo.") {
                            action("Cerrar sesión", tint: Palette.negative) { confirmingSignOut = true }
                        }
                    } else {
                        row("Sin cuenta", detail: "Entra para sincronizar con tus otros equipos.") {
                            action("Entrar", action: onLogin)
                        }
                    }
                }

                section("Datos") {
                    row("Empezar de cero", detail: "Elige desde qué mes cuenta la app y qué se borra para llegar limpio.") {
                        action("Empezar de cero…", tint: Palette.negative) { startingOver = true }
                    }
                }
            }
            .padding(.top, isCompact ? 16 : 28)
            .padding(.bottom, 40)
            .frame(maxWidth: 672, alignment: .leading)
            .padding(.horizontal, sideMargin)
            .frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $startingOver) {
            FreshStartSheet(budget: finances.document.config.monthlyFixedBudget)
        }
        .confirmationDialog("¿Cerrar sesión?", isPresented: $confirmingSignOut) {
            Button("Cerrar sesión", role: .destructive) { sync.signOut() }
            Button("Cancelar", role: .cancel) {}
        }
        #if DEBUG
        // open Congruence.app --args -debugStartOver YES
        .onAppear {
            if UserDefaults.standard.bool(forKey: "debugStartOver") { startingOver = true }
        }
        #endif
    }

    private var statusText: String {
        switch sync.status {
        case .synced(let date):
            let f = DateFormatter()
            f.locale = Locale(identifier: "es")
            f.timeStyle = .short
            return "Sincronizado · \(f.string(from: date))"
        case .syncing:        return "Sincronizando…"
        case .error(let msg): return "Sin sincronizar · \(msg)"
        case .signedOut:      return "Sin cuenta"
        }
    }

    // MARK: - Piezas

    private var divider: some View {
        Divider().overlay(Palette.hairlineFaint)
    }

    private func section<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).microLabelStyle(Palette.textMuted, size: 10)
            VStack(alignment: .leading, spacing: 0) { content() }
                .background(RoundedRectangle(cornerRadius: Radius.card).fill(Palette.panel))
                .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(Palette.hairlineFaint, lineWidth: 1))
        }
    }

    private func row<C: View>(_ title: String, detail: String, @ViewBuilder control: () -> C) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 16) {
                rowText(title, detail)
                Spacer(minLength: 12)
                control()
            }
            VStack(alignment: .leading, spacing: 10) {
                rowText(title, detail)
                control()
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private func rowText(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.text)
                .lineLimit(1)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(Palette.textFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func options<T: Hashable>(_ all: [T], selected: T, label: KeyPath<T, String>,
                                      pick: @escaping (T) -> Void) -> some View {
        HStack(spacing: 6) {
            ForEach(all, id: \.self) { o in
                Chip(label: o[keyPath: label], isSelected: o == selected) {
                    withAnimation(.smooth(duration: 0.25)) { pick(o) }
                }
            }
        }
        .fixedSize()
    }

    private func action(_ title: String, tint: Color = Palette.accent, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(tint)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(Capsule().fill(tint.opacity(0.10)))
                .overlay(Capsule().stroke(tint.opacity(0.25), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .fixedSize()
    }
}
