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
    var transparent = true

    final class Host: NSView {
        var transparent = true

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        func apply() {
            guard let window else { return }
            window.isOpaque = !transparent
            window.backgroundColor = transparent ? .clear : NSColor(Palette.base)
            // SwiftUI vuelve a pintar el fondo de la ventana en algunos
            // cambios de tamaño y de apariencia, así que se reafirma.
            window.titlebarAppearsTransparent = true
        }
    }

    func makeNSView(context: Context) -> Host {
        let h = Host(); h.transparent = transparent; return h
    }

    func updateNSView(_ view: Host, context: Context) {
        view.transparent = transparent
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
    @AppStorage(AppTheme.storageKey) private var themeRaw = AppTheme.system.rawValue
    private var framed: Bool { themeRaw == AppTheme.framed.rawValue }
    /// Si en macOS está activado "Reducir transparencia", el fondo es sólido
    /// aunque hayas elegido vidrio: ese ajuste existe porque a alguien el
    /// fondo translúcido le cuesta leerlo, y manda sobre el gusto.
    private var level: Translucency {
        reduceTransparency ? .solid : (Translucency(rawValue: levelRaw) ?? .medium)
    }

    /// En claro el velo es casi opaco: un blanco que depende de lo que haya
    /// detrás de la ventana se volvía gris sobre un fondo de pantalla oscuro.
    private var veil: Double {
        guard scheme == .light else { return level.veil(dark: true) }
        return level == .solid ? 1 : 0.88
    }

    private var opaqueWindow: Bool { framed || scheme == .light || level == .solid }

    var body: some View {
        #if os(macOS)
        ZStack {
            if framed {
                // Marco negro: sin material ni cielo, un negro sólido.
                AppTheme.frameColor
                TransparentWindow(transparent: false).frame(width: 0, height: 0)
            } else {
            // En claro el velo tapa el 88 % del material: lo que se ve de
            // atrás es casi nada, y una ventana transparente obliga al
            // sistema a recomponerla con el escritorio en cada cuadro del
            // scroll. Así que en claro la ventana es opaca y sin material.
            if opaqueWindow {
                Palette.base
            } else {
                WindowMaterial(material: level.material, dark: scheme == .dark)
                Palette.base.opacity(veil)
            }
            if scheme == .light { SkyWash() }

            // Arriba va un velo extra que se desvanece. Es la banda donde
            // cada pantalla pone su título, y es justo donde una mancha del
            // fondo hace más daño.
            if level != .solid && scheme == .dark {
                LinearGradient(
                    colors: [Palette.base.opacity(scheme == .dark ? 0.5 : 0.55), .clear],
                    startPoint: .top, endPoint: .bottom
                )
                .frame(height: 280)
                .frame(maxHeight: .infinity, alignment: .top)
            }
            TransparentWindow(transparent: !opaqueWindow).frame(width: 0, height: 0)
            }
        }
        .ignoresSafeArea()
        #else
        ZStack {
            if framed {
                AppTheme.frameColor
            } else {
                Palette.base
                if scheme == .light { SkyWash() }
            }
        }
        .ignoresSafeArea()
        #endif
    }
}

/// El cielo del modo claro: verde agua, dorado y azul arriba, y abajo un
/// eco muy tenue para que la pantalla no quede con la cabeza pesada y los
/// pies en blanco. Da aire y color sin competir con el contenido.
struct SkyWash: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                // Gradientes con la misma caída que un círculo desenfocado:
                // se ven igual y no hay que filtrar cinco capas enormes cada
                // vez que la ventana cambia de tamaño.
                SoftDisc(color: Color(hex: "#2dd4bf").opacity(0.22), diameter: w * 0.58, blur: 120)
                    .position(x: w * 0.20, y: 40)
                SoftDisc(color: Color(hex: "#f5c46b").opacity(0.22), diameter: w * 0.44, blur: 120)
                    .position(x: w * 0.84, y: 60)
                SoftDisc(color: Color(hex: "#8fb6ff").opacity(0.18), diameter: w * 0.50, blur: 120)
                    .position(x: w * 0.52, y: h * 0.42)
                SoftDisc(color: Color(hex: "#c4b5fd").opacity(0.12), diameter: w * 0.46, blur: 130)
                    .position(x: w * 0.12, y: h * 0.98)
                SoftDisc(color: Color(hex: "#2dd4bf").opacity(0.10), diameter: w * 0.40, blur: 130)
                    .position(x: w * 0.92, y: h * 0.95)
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .allowsHitTesting(false)
    }
}
