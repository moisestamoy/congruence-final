import SwiftUI

enum AppSection: String, CaseIterable, Identifiable {
    case habits, finances, tasks, diary, stats, settings

    /// Las secciones de trabajo, en el orden de la barra. Configuración va
    /// aparte, abajo.
    static let main: [AppSection] = [.habits, .finances, .tasks, .diary, .stats]

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .habits:   return "square.grid.2x2"
        case .finances: return "wallet.bifold"
        case .tasks:    return "checkmark.square"
        case .diary:    return "book.closed"
        case .stats:    return "chart.pie"
        case .settings: return "gearshape"
        }
    }

    var label: String {
        switch self {
        case .habits:   return "Hábitos"
        case .finances: return "Finanzas"
        case .tasks:    return "Tareas"
        case .diary:    return "Diario"
        case .stats:    return "Estadísticas"
        case .settings: return "Configuración"
        }
    }
}

/// El logo: una versión chiquita del anillo. Es la misma idea a otra escala.
struct RingMark: View {
    var size: CGFloat = 26
    var color: Color = Palette.accent

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .stroke(color.opacity(1 - Double(i) * 0.28), lineWidth: size * 0.09)
                    .frame(width: size - CGFloat(i) * size * 0.3,
                           height: size - CGFloat(i) * size * 0.3)
            }
            Circle()
                .fill(color)
                .frame(width: size * 0.16, height: size * 0.16)
        }
        .frame(width: size, height: size)
        .shadow(color: Palette.glow(color, 0.6), radius: size * 0.3)
    }
}

struct Sidebar: View {
    @Binding var selection: AppSection
    var onLogin: () -> Void = {}

    @Environment(AuthService.self) private var auth
    @Environment(SyncService.self) private var sync
    @Namespace private var nav

    var body: some View {
        VStack(spacing: 0) {
            RingMark(size: 26)
                .padding(.top, 22)
                .padding(.bottom, 26)

            VStack(spacing: 6) {
                ForEach(AppSection.main) { section in
                    navButton(section)
                }
            }

            Spacer()

            settingsButton
                .padding(.bottom, 18)
        }
        .frame(width: 72)
        .frame(maxHeight: .infinity)
        .background(Palette.sidebar)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Palette.hairlineFaint)
                .frame(width: 1)
        }
    }

    // MARK: - Configuración

    /// Apariencia, fondo y cuenta viven en Configuración: aquí queda una sola
    /// entrada, con el punto que dice cómo va la sincronización.
    private var settingsButton: some View {
        let isActive = selection == .settings
        return Button {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) { selection = .settings }
        } label: {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: "gearshape")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isActive ? Palette.accent : Palette.textFaint)
                    .frame(width: 34, height: 32)
                    .background {
                        if isActive {
                            RoundedRectangle(cornerRadius: Radius.control)
                                .fill(Palette.accent.opacity(0.10))
                                .matchedGeometryEffect(id: "sección", in: nav)
                        }
                    }
                Circle()
                    .fill(statusColor)
                    .frame(width: 7, height: 7)
                    .overlay(Circle().stroke(Palette.surface, lineWidth: 1.5))
                    .offset(x: -3, y: -3)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .help("Configuración · \(statusText)")
        .accessibilityLabel("Configuración")
    }

    private var statusColor: Color {
        switch sync.status {
        case .synced:    return Palette.positive
        case .syncing:   return Palette.accent
        case .error:     return Palette.negative
        case .signedOut: return Palette.textFaint
        }
    }

    private var statusText: String {
        switch sync.status {
        case .synced(let date):
            let f = DateFormatter()
            f.locale = Locale(identifier: "es")
            f.timeStyle = .short
            return "Sincronizado · \(f.string(from: date))"
        case .syncing:          return "Sincronizando…"
        case .error(let msg):   return "Sin sincronizar · \(msg)"
        case .signedOut:        return "Sin cuenta"
        }
    }

    private func navButton(_ section: AppSection) -> some View {
        let isActive = selection == section
        return Button {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) { selection = section }
        } label: {
            Image(systemName: section.symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isActive ? Palette.accent : Palette.textFaint)
                .symbolEffect(.bounce, value: isActive)
                .frame(width: 34, height: 32)
                .background {
                    // Un solo indicador que se desliza entre secciones, en
                    // vez de apagarse en una y encenderse en otra.
                    if isActive {
                        RoundedRectangle(cornerRadius: Radius.control)
                            .fill(Palette.accent.opacity(0.10))
                            .matchedGeometryEffect(id: "sección", in: nav)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .help(section.label)
    }
}
