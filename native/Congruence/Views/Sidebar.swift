import SwiftUI

enum AppSection: String, CaseIterable, Identifiable {
    case habits, finances, diary, body, stats, settings

    /// Las secciones de trabajo, en el orden de la barra. Configuración va
    /// aparte, abajo.
    static let main: [AppSection] = [.habits, .finances, .diary, .body, .stats]

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .habits:   return "square.grid.2x2"
        case .finances: return "wallet.bifold"
        case .diary:    return "book.closed"
        case .body:     return "heart.text.square"
        case .stats:    return "chart.pie"
        case .settings: return "gearshape"
        }
    }

    var label: String {
        switch self {
        case .habits:   return "Hábitos"
        case .finances: return "Finanzas"
        case .diary:    return "Diario"
        case .body:     return "Cuerpo"
        case .stats:    return "Estadísticas"
        case .settings: return "Configuración"
        }
    }
}

/// El logo: una versión chiquita del anillo. Es la misma idea a otra escala.
/// El símbolo en chico. Por debajo de 32 pt va el dibujo de un solo
/// anillo: con tres, los trazos se empastan.
struct RingMark: View {
    var size: CGFloat = 26
    var color: Color = Palette.accent

    var body: some View {
        let k = size / 64
        ZStack {
            if size >= 32 {
                ForEach([(19.0, 4.0), (25.0, 3.0), (29.5, 2.0)], id: \.0) { r, w in
                    Circle().stroke(color, lineWidth: w * k).frame(width: r * 2 * k, height: r * 2 * k)
                }
                RingFace().fill(color, style: FillStyle(eoFill: true)).frame(width: 28 * k, height: 28 * k)
            } else {
                Circle().stroke(color, lineWidth: 8 * k).frame(width: 52 * k, height: 52 * k)
                RingFace().fill(color, style: FillStyle(eoFill: true)).frame(width: 31 * k, height: 31 * k)
            }
        }
        .frame(width: size, height: size)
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
        .help("Configuración · \(sync.statusLine)")
        .accessibilityLabel("Configuración")
        .accessibilityValue(sync.statusLine)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var statusColor: Color {
        switch sync.status {
        case .synced:    return Palette.positive
        case .syncing:   return Palette.accent
        case .error:     return Palette.negative
        case .signedOut: return Palette.textFaint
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
        .accessibilityLabel(section.label)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}
