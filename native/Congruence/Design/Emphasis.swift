import SwiftUI

/// La tarjeta que manda en cada pantalla: la única al revés, oscura cuando
/// la app está clara y clara cuando está oscura. El ojo va ahí primero sin
/// que nada lo diga. Se apaga en Ajustes y todo vuelve a como estaba.
enum Emphasis {
    static let key = "style.emphasisCard"
}

extension View {
    /// Da vuelta los colores de esta tarjeta. Va sobre la tarjeta, antes de
    /// sus hojas: una hoja que se abre desde acá conserva los colores de la app.
    func emphasized(radius: CGFloat = Radius.card) -> some View { modifier(EmphasisModifier(radius: radius)) }
}

private struct EmphasisModifier: ViewModifier {
    let radius: CGFloat
    @AppStorage(Emphasis.key) private var enabled = true
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        if enabled {
            // Las tarjetas son casi transparentes: debajo va el fondo de la
            // app en el tema contrario, para que se vean sólidas.
            content
                .background(RoundedRectangle(cornerRadius: radius).fill(Palette.base))
                .environment(\.colorScheme, scheme == .dark ? .light : .dark)
        } else {
            content
        }
    }
}
