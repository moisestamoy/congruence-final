import SwiftUI

/// Un filtro o pestaña de una pantalla. Es texto, no un control con forma de
/// botón: sólo se subraya el elegido.
struct FilterLabel: View {
    let text: String
    let isSelected: Bool
    var tint: Color = Palette.text
    var dot: Color?
    let action: () -> Void

    @State private var hovering = false
    /// Si la fila tiene `selectionGroup()`, el subrayado corre de una
    /// opción a la otra.
    @Environment(\.selectionNamespace) private var group

    var body: some View {
        Button {
            withAnimation(LiquidMotion.slide) { action() }
        } label: {
            VStack(spacing: 5) {
                HStack(spacing: 5) {
                    if let dot {
                        Circle().fill(dot)
                            .frame(width: 5, height: 5)
                            .opacity(isSelected ? 1 : 0.55)
                    }
                    Text(text)
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.2)
                        .textCase(.uppercase)
                }
                .foregroundStyle(isSelected ? tint
                                 : hovering ? Palette.textMuted : Palette.textFaint)
                ZStack {
                    Color.clear
                    if isSelected {
                        Capsule()
                            .fill(tint.opacity(0.6))
                            .matchedSelection("subrayado", in: group)
                    }
                }
                .frame(height: 1.5)
            }
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .onHover { hovering = $0 }
    }
}
