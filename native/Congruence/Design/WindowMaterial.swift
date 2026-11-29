import SwiftUI
#if os(macOS)
import AppKit

/// El fondo translúcido de la ventana. Es un `NSVisualEffectView` en modo
/// `.behindWindow`: el sistema desenfoca lo que hay detrás de la ventana —el
/// escritorio, otras ventanas— y lo pinta acá. No es una imagen ni una
/// opacidad nuestra; es el mismo material que usan Finder o Notas.
struct WindowMaterial: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .sidebar
    /// La apariencia con la que se dibuja el material. Hay que fijarla a mano:
    /// `NSVisualEffectView` hereda la de la ventana, no la de SwiftUI, así que
    /// si eliges modo oscuro con el sistema en claro el fondo sale claro
    /// detrás de una interfaz oscura.
    var dark: Bool = false

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        // Sin esto el material se apaga al perder el foco y la app parece
        // desactivada aunque estés escribiendo en ella.
        view.state = .active
        apply(to: view)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        apply(to: view)
    }

    private func apply(to view: NSVisualEffectView) {
        view.material = material
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    }
}

/// Le saca el fondo opaco a la ventana. Sin esto macOS pinta su propio fondo
/// detrás del material y no queda nada que dejar pasar.
///
/// El trabajo va en `viewDidMoveToWindow` y no en `makeNSView`: cuando SwiftUI
/// crea la vista todavía no está en ninguna ventana, así que ahí `window` es
/// `nil` y el ajuste se pierde sin avisar.
private struct TransparentWindow: NSViewRepresentable {
    final class Host: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        func apply() {
            guard let window else { return }
            window.isOpaque = false
            window.backgroundColor = .clear
            // SwiftUI vuelve a pintar el fondo de la ventana en algunos
            // cambios de tamaño y de apariencia, así que se reafirma.
            window.titlebarAppearsTransparent = true
        }
    }

    func makeNSView(context: Context) -> Host { Host() }

    func updateNSView(_ view: Host, context: Context) {
        DispatchQueue.main.async { view.apply() }
    }
}

#endif

/// El fondo de la app: el material del sistema y, encima, un velo del color
/// base.
///
/// El velo es lo que mantiene la identidad de Congruence. Sin él la app toma
/// el color del fondo de escritorio de cada uno y deja de ser esta app; con
/// él se ve el escritorio detrás, pero teñido y en su sitio. En claro pide
/// más velo: un fondo brillante atravesando la ventana se come el texto.
struct AppBackground: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage("translucency") private var levelRaw = Translucency.medium.rawValue
    @AppStorage(LightStyle.key) private var styleRaw = LightStyle.clean.rawValue

    private var lightStyle: LightStyle? {
        scheme == .light ? (LightStyle(rawValue: styleRaw) ?? .clean) : nil
    }

    /// Cuánto tapa el velo. En claro lo decide el estilo: "Blanco limpio" no
    /// puede depender de qué haya detrás de la ventana (un fondo de pantalla
    /// oscuro lo volvía gris), y "Vidrio" necesita dejar pasar.
    private var veil: Double {
        switch lightStyle {
        case .clean?: return level == .solid ? 1 : 0.94
        case .sky?:   return level == .solid ? 1 : 0.88
        case .glass?: return 0.30
        case nil:     return level.veil(dark: true)
        }
    }

    /// Si en macOS está activado "Reducir transparencia", el fondo es sólido
    /// aunque hayas elegido vidrio: ese ajuste existe porque a alguien el
    /// fondo translúcido le cuesta leerlo, y manda sobre el gusto.
    private var level: Translucency {
        reduceTransparency ? .solid : (Translucency(rawValue: levelRaw) ?? .medium)
    }

    var body: some View {
        #if os(macOS)
        ZStack {
            WindowMaterial(material: lightStyle == .glass ? .hudWindow : level.material, dark: scheme == .dark)
            Palette.base.opacity(veil)
            if lightStyle == .sky { SkyWash() }
            if lightStyle == .glass { SkyWash().opacity(0.55) }

            // Arriba va un velo extra que se desvanece. Es la banda donde
            // cada pantalla pone su título, y es justo donde una mancha del
            // fondo hace más daño.
            if level != .solid && lightStyle == nil {
                LinearGradient(
                    colors: [Palette.base.opacity(scheme == .dark ? 0.5 : 0.55), .clear],
                    startPoint: .top, endPoint: .bottom
                )
                .frame(height: 280)
                .frame(maxHeight: .infinity, alignment: .top)
            }
            TransparentWindow().frame(width: 0, height: 0)
        }
        .ignoresSafeArea()
        #else
        ZStack {
            Palette.base
            if lightStyle == .sky { SkyWash() }
            if lightStyle == .glass { SkyWash().opacity(0.8) }
        }
        .ignoresSafeArea()
        #endif
    }
}

/// Un cielo suave arriba de la ventana: verde agua, dorado y azul, muy
/// diluidos. Le da aire y color al modo claro sin competir con el contenido.
struct SkyWash: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack {
                Circle().fill(Color(hex: "#2dd4bf").opacity(0.20))
                    .frame(width: w * 0.55).blur(radius: 110).offset(x: -w * 0.28, y: -80)
                Circle().fill(Color(hex: "#f5c46b").opacity(0.20))
                    .frame(width: w * 0.42).blur(radius: 110).offset(x: w * 0.30, y: -60)
                Circle().fill(Color(hex: "#8fb6ff").opacity(0.16))
                    .frame(width: w * 0.45).blur(radius: 110).offset(x: w * 0.04, y: 120)
            }
            .frame(width: w, height: min(geo.size.height, 560), alignment: .top)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .allowsHitTesting(false)
    }
}
