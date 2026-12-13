import SwiftUI

/// Píldora seleccionable. Reemplaza a los `Picker` y `Toggle` del sistema, que
/// traen el azul de macOS y rompen el tema oscuro de la app.
struct Chip: View {
    let label: String
    let isSelected: Bool
    var tint: Color = Palette.accent
    var fillsWidth = false
    let action: () -> Void

    /// Si la fila tiene `selectionGroup()`, la lente se desliza entre chips.
    @Environment(\.selectionNamespace) private var group

    var body: some View {
        Button {
            withAnimation(LiquidMotion.slide) { action() }
        } label: {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isSelected ? tint : Palette.textMuted)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(maxWidth: fillsWidth ? .infinity : nil)
                .frame(height: 30)
                .background {
                    if isSelected {
                        GlassLens(shape: Capsule(), tint: tint, strength: 0.2)
                            .matchedSelection("chip", in: group)
                    } else {
                        Capsule().fill(Palette.fill(0.03))
                            .overlay(Capsule().stroke(Palette.hairlineFaint, lineWidth: 1))
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
    }
}

/// Campo de texto con el aspecto de la app, sin el recuadro del sistema.
struct DarkField: View {
    let placeholder: String
    @Binding var text: String
    var width: CGFloat?
    /// Qué se escribe aquí. En el iPhone decide el teclado; en la Mac no
    /// cambia nada.
    var kind: Kind = .text

    enum Kind { case text, email, amount, signed }

    var body: some View {
        // El placeholder va bien apagado: si se parece a texto escrito, parece
        // que el campo ya está completo y no se entiende por qué no se puede
        // guardar. Lo dibujamos a mano porque en macOS el color del `prompt`
        // se ignora y queda el gris claro del sistema.
        ZStack(alignment: .leading) {
            if text.isEmpty {
                Text(placeholder)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.textFaint.opacity(0.7))
                    .allowsHitTesting(false)
            }
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Palette.text)
                .fieldKind(kind)
        }
            .padding(.horizontal, 12)
            .frame(width: width, height: 38)
            .frame(maxWidth: width == nil ? .infinity : nil)
            .background(Palette.surfaceRaised, in: RoundedRectangle(cornerRadius: Radius.control))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.control).stroke(Palette.hairlineFaint, lineWidth: 1)
            )
    }
}

extension View {
    /// El teclado que le corresponde al campo. Un correo en mayúscula o con
    /// autocorrector no entra; un monto se escribe con números.
    @ViewBuilder
    func fieldKind(_ kind: DarkField.Kind) -> some View {
        #if os(iOS)
        switch kind {
        case .text:
            self
        case .email:
            self.keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        case .amount:
            self.keyboardType(.decimalPad)
        case .signed:
            // Un saldo puede ser negativo, y el teclado decimal no trae el menos.
            self.keyboardType(.numbersAndPunctuation)
        }
        #else
        self
        #endif
    }
}
