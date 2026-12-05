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

    var body: some View {
        Button(action: action) {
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
                Rectangle()
                    .fill(isSelected ? tint.opacity(0.5) : .clear)
                    .frame(height: 1)
            }
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .onHover { hovering = $0 }
        .animation(.smooth(duration: 0.18), value: isSelected)
    }
}
