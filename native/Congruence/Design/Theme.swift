import SwiftUI
import CoreText
#if os(macOS)
import AppKit
#endif

#if os(macOS)
import AppKit
typealias PlatformColor = NSColor
#else
import UIKit
typealias PlatformColor = UIColor
#endif

extension Color {
    init(hex: String) {
        let s = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        let r, g, b, a: Double
        switch s.count {
        case 6:
            r = Double((v & 0xFF0000) >> 16) / 255
            g = Double((v & 0x00FF00) >> 8) / 255
            b = Double(v & 0x0000FF) / 255
            a = 1
        case 8:
            r = Double((v & 0xFF000000) >> 24) / 255
            g = Double((v & 0x00FF0000) >> 16) / 255
            b = Double((v & 0x0000FF00) >> 8) / 255
            a = Double(v & 0x000000FF) / 255
        default:
            r = 0; g = 0; b = 0; a = 1
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    /// Un color que se resuelve solo según la apariencia del sistema. Es lo que
    /// permite tener modo claro sin tocar cada vista: los tokens de `Palette`
    /// ya saben qué valor tomar en cada modo.
    ///
    /// Se guarda uno por par: así el mismo par devuelve el mismo color, que
    /// SwiftUI reconoce como igual y no vuelve a pintar. Antes cada llamada
    /// armaba un color nuevo (y lo convertía cada vez que se dibujaba), y dos
    /// colores dinámicos distintos nunca son iguales: todo se repintaba.
    init(light: Color, dark: Color) {
        let key = DynamicColorKey(light: light, dark: dark)
        DynamicColorKey.lock.lock()
        if let hit = DynamicColorKey.cache[key] {
            DynamicColorKey.lock.unlock()
            self = hit
            return
        }
        DynamicColorKey.lock.unlock()
        #if os(macOS)
        let l = NSColor(light), d = NSColor(dark)
        let made = Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? d : l
        })
        #else
        let l = UIColor(light), d = UIColor(dark)
        let made = Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? d : l
        })
        #endif
        DynamicColorKey.lock.lock()
        DynamicColorKey.cache[key] = made
        DynamicColorKey.lock.unlock()
        self = made
    }

    /// Mezcla hacia el negro. Sirve para que un color pensado sobre fondo
    /// oscuro siga leyéndose sobre blanco.
    func darkened(_ amount: Double) -> Color {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        #if os(macOS)
        if let c = NSColor(self).usingColorSpace(.sRGB) {
            r = c.redComponent; g = c.greenComponent; b = c.blueComponent; a = c.alphaComponent
        }
        #else
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        #endif
        let f = 1 - amount
        return Color(.sRGB, red: Double(r) * f, green: Double(g) * f, blue: Double(b) * f,
                     opacity: Double(a))
    }

    /// Un color de dato (el color de un hábito, el de una categoría) preparado
    /// para los dos modos: tal cual en oscuro, más profundo en claro.
    static func tint(_ hex: String) -> Color {
        DynamicColorKey.lock.lock()
        if let hit = DynamicColorKey.tints[hex] {
            DynamicColorKey.lock.unlock()
            return hit
        }
        DynamicColorKey.lock.unlock()
        let base = Color(hex: hex)
        let made = Color(light: base.darkened(0.3), dark: base)
        DynamicColorKey.lock.lock()
        DynamicColorKey.tints[hex] = made
        DynamicColorKey.lock.unlock()
        return made
    }
}

/// La memoria de los colores de dos modos. Son pocos pares distintos (los
/// tokens, unas cuantas opacidades, los colores de los hábitos), así que
/// guardarlos todos no pesa.
private struct DynamicColorKey: Hashable {
    let light: Color
    let dark: Color
    nonisolated(unsafe) static var cache: [DynamicColorKey: Color] = [:]
    nonisolated(unsafe) static var tints: [String: Color] = [:]
    static let lock = NSLock()
}

enum Palette {
    // Fondos
    //
    // En oscuro la página es casi negra y las tarjetas son todavía más
    // oscuras: el borde las separa. En claro hay que invertir la idea — la
    // página lleva el gris y las tarjetas son blancas —, porque cuando las
    // dos eran casi blancas no se distinguía una de otra y todo quedaba en
    // una papilla gris sin profundidad.
    static let base = Color(light: Color(hex: "#eff7fa"), dark: Color(hex: "#001218"))

    /// Fondo sólido: la barra lateral y las hojas de metas y alertas. Son
    /// ventanas o chrome, no contenido dentro del lienzo. El resto de las
    /// hojas usa `base`.
    static let surface = Color(light: .white, dark: Color(hex: "#000d12"))

    /// La barra lateral. En claro deja pasar el cielo: una franja blanca
    /// opaca lo cortaba en seco contra el borde.
    static let sidebar = Color(light: .white.opacity(0.38), dark: Color(hex: "#000d12").opacity(0.55))

    /// Un contenedor grande dentro de la ventana: el panel de hábitos, una
    /// tarjeta de Finanzas.
    ///
    /// En oscuro es un velo claro y no un negro plano. Con la ventana
    /// translúcida el fondo pasa a ser gris medio, así que un `#080808`
    /// quedaba más oscuro que la página: se leía como un agujero en vez de
    /// como algo apoyado encima.
    static let panel = Color(light: .white.opacity(0.72), dark: .white.opacity(0.04))

    /// Una tarjeta suelta sobre el lienzo o dentro de una columna.
    static let surfaceRaised = Color(light: .white.opacity(0.86), dark: .white.opacity(0.085))

    /// Una fila o celda dentro de una tarjeta. En claro se hunde, porque la
    /// tarjeta ya es blanca y dos blancos no se distinguen; en oscuro sube
    /// apenas sobre el fondo de la tarjeta.
    static let nested = Color(light: Color(hex: "#f3f6f9"), dark: .white.opacity(0.06))

    /// Fondo de los campos de texto. Dentro de una tarjeta blanca tiene que
    /// hundirse un poco para leerse como campo.
    /// En oscuro es un velo más claro que la tarjeta que lo contiene, no un
    /// negro plano: sobre una tarjeta translúcida un `#111111` volvía a ser
    /// el mismo agujero que tenían las tarjetas.
    static let inputBackground = Color(light: Color(hex: "#eff3f7"), dark: .white.opacity(0.11))

    // Líneas
    static let hairline = Color(light: .black.opacity(0.13), dark: .white.opacity(0.10))
    static let hairlineFaint = Color(light: .black.opacity(0.06), dark: .white.opacity(0.04))

    // Sombra de tarjeta. En oscuro no existe: una sombra negra sobre negro no
    // se ve y sólo ensucia. En claro es lo que levanta la tarjeta del fondo,
    // el trabajo que en oscuro hace el borde.
    static let cardShadow = Color.clear
    static let cardShadowSoft = Color.clear

    // Texto
    static let text = Color(light: Color(hex: "#001218"), dark: Color(hex: "#eff7fa"))
    static let textMuted = Color(light: Color(hex: "#474a52"), dark: Color(hex: "#a3a3a3"))
    static let textFaint = Color(light: Color(hex: "#7a7e87"), dark: Color(hex: "#525252"))

    // Acento y semánticos
    /// El color del anillo. Es el único acento de la app: el anillo, el
    /// progreso y la acción principal. En claro va más profundo para que el
    /// texto y los trazos finos se lean sobre Bruma.
    static let accent = Color(light: Color(hex: "#007892"), dark: Color(hex: "#0fa9cc"))
    /// El riel vacío del anillo y las líneas sobre el fondo oscuro.
    static let marea = Color(light: Color(hex: "#007892").opacity(0.16), dark: Color(hex: "#004252"))
    static let positive = Color(light: Color(hex: "#047857"), dark: Color(hex: "#34d399"))
    static let negative = Color(light: Color(hex: "#e11d48"), dark: Color(hex: "#fb7185"))
    /// "Falta": solo lo que falta o vence.
    static let warning = Color(light: Color(hex: "#8a5a12"), dark: Color(hex: "#c48c46"))

    /// Texto sobre el color de acento. En oscuro el acento es brillante y pide
    /// texto negro; en claro es profundo y pide blanco. Nunca al revés.
    static let onAccent = Color(light: .white, dark: .black)

    /// El riel vacío del anillo. En claro tenía tanto cuerpo que era lo más
    /// oscuro de la pantalla: un aro gris enorme que no dice nada tapando al
    /// que sí dice algo. Ahora la página es más gris, así que alcanza con
    /// mucho menos.
    static let ringTrack = Color(light: .black.opacity(0.055), dark: .white.opacity(0.055))

    /// Un velo sobre el fondo: blanco en oscuro, negro en claro. Reemplaza a los
    /// `Color.white.opacity(…)` sueltos, que en modo claro desaparecían.
    static func fill(_ opacity: Double) -> Color {
        Color(light: .black.opacity(opacity * 0.75), dark: .white.opacity(opacity))
    }

    /// Los resplandores son de la noche: en claro casi no se ven, porque sobre
    /// blanco ensucian en vez de iluminar.
    static func glow(_ color: Color, _ opacity: Double) -> Color {
        .clear
    }

    /// Un resplandor que en claro directamente no existe. Sobre blanco una
    /// sombra de color no ilumina: deja un manchón rectangular alrededor del
    /// texto o de la fila, que es justo lo que se veía detrás del "33%".
    static func nightGlow(_ color: Color, _ opacity: Double) -> Color {
        .clear
    }
}

extension View {
    /// Escape en Mac. En iPhone no hay tecla: ahí lo que está abierto se
    /// cierra tocando fuera, que ya funciona igual en las dos.
    @ViewBuilder
    func onEscape(_ action: @escaping () -> Void) -> some View {
        #if os(macOS)
        onExitCommand(perform: action)
        #else
        self
        #endif
    }

    /// Una tarjeta de la app: blanca y con sombra suave en claro, casi negra y
    /// con borde en oscuro. Los dos tokens se resuelven solos, así que la
    /// vista no tiene que saber en qué modo está.
    func cardSurface(_ cornerRadius: CGFloat = Radius.card, raised: Bool = false) -> some View {
        modifier(CardSurface(cornerRadius: cornerRadius, raised: raised))
    }
}

private struct CardSurface: ViewModifier {
    let cornerRadius: CGFloat
    let raised: Bool
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        content
            // La sombra sale de la forma de la tarjeta y no de todo lo que
            // tiene adentro (en Hábitos, una lista que se desplaza): así no se
            // recalcula en cada cuadro del scroll ni cuando cambia un número.
            .background {
                shape.fill(raised ? Palette.surfaceRaised : Palette.panel)
                    .shadow(color: Palette.cardShadow, radius: 18, y: 8)
                    .shadow(color: Palette.cardShadowSoft, radius: 2, y: 1)
            }
            // En claro, un filo de luz arriba: la tarjeta se lee como una
            // lámina apoyada sobre el cielo y no como un recorte blanco.
            .overlay {
                if scheme == .light {
                    shape.strokeBorder(
                        LinearGradient(colors: [.white, .white.opacity(0.35)], startPoint: .top, endPoint: .bottom),
                        lineWidth: 1)
                }
            }
            .overlay(shape.stroke(Palette.hairlineFaint, lineWidth: scheme == .light ? 0.5 : 1))
    }
}

/// Colores del anillo por nivel — replican `getColors()` del tema Classic.
struct LevelColors {
    let primary: Color
    let glow: Color
    let glowRadius: CGFloat
    /// El riel vacío del anillo. Lleva el color del propio anillo, muy
    /// diluido: en claro un gris neutro terminaba siendo lo más oscuro de
    /// la pantalla — tres aros enormes que no dicen nada tapando al que sí.
    let track: Color

    static func forLevel(_ level: Int) -> LevelColors {
        // La marca tiene un solo color de anillo. El nivel ya no lo cambia.
        return LevelColors(primary: Palette.accent, glow: .clear, glowRadius: 0, track: Palette.marea)
    }
}

extension Font {
    /// Etiquetas chiquitas en mayúscula con tracking — la firma tipográfica de la app.
    static func microLabel(_ size: CGFloat = 9) -> Font {
        .system(size: max(size, 11), weight: .medium)
    }

    /// La letra de la marca (Gabarito) para títulos y cifras grandes. El
    /// texto chico sigue en la letra del sistema.
    static func brand(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom(BrandFont.name(for: weight), fixedSize: size)
    }
}

extension View {
    /// Etiqueta micro: 9px, bold, mayúsculas, tracking ancho.
    func microLabelStyle(_ color: Color = Palette.textFaint, size: CGFloat = 9) -> some View {
        self.font(.microLabel(size))
            .foregroundStyle(color)
    }
}

// MARK: - Apariencia elegida por vos

/// Cuánto deja pasar la ventana.
///
/// El material del sistema mezcla lo que hay detrás con un velo del color
/// base; esto decide el espesor del velo. En claro pide más que en oscuro:
/// un fondo de escritorio brillante atravesando la ventana se come el texto,
/// y sobre uno pálido el efecto se nota poco por mucho que se abra.
enum Translucency: String, CaseIterable {
    case solid, medium, glass

    var label: String {
        switch self {
        case .solid:  return "Sólido"
        case .medium: return "Translúcido"
        case .glass:  return "Vidrio"
        }
    }

    var symbol: String {
        switch self {
        case .solid:  return "square.fill"
        case .medium: return "square.lefthalf.filled"
        case .glass:  return "square.on.square.dashed"
        }
    }

    #if os(macOS)
    /// `.sidebar` es el material de fondo de ventana del sistema. `.hudWindow`
    /// es el que más deja pasar, y es el único que en apariencia clara se nota
    /// de verdad: los materiales claros de macOS son casi opacos por diseño.
    var material: NSVisualEffectView.Material {
        self == .glass ? .hudWindow : .sidebar
    }
    #endif

    /// El velo no es sólo identidad: es lo que aplana las manchas. El
    /// material trae los claros y oscuros de lo que haya detrás —otra
    /// ventana, una zona brillante del fondo— y sin suficiente velo esas
    /// manchas caen justo detrás del texto.
    func veil(dark: Bool) -> Double {
        switch self {
        case .solid:  return 1
        case .medium: return dark ? 0.55 : 0.62
        case .glass:  return dark ? 0.34 : 0.42
        }
    }

    var next: Translucency {
        switch self {
        case .solid:  return .medium
        case .medium: return .glass
        case .glass:  return .solid
        }
    }
}


// MARK: - Radios

/// La escala de esquinas de toda la app. Antes había doce radios sueltos
/// (3, 4, 5, 6, 7, 8, 9, 10, 12, 14, 16, 22); ahora hay cinco, y cada uno
/// va dentro del siguiente: un control dentro de una fila, una fila dentro
/// de una tarjeta, una tarjeta dentro de un panel. Las esquinas que encajan
/// son lo que hace que algo se sienta hecho con cuidado.
enum Radius {
    /// Controles chicos dentro de una fila o tarjeta: campos, chips cuadrados.
    static let inner: CGFloat = 8
    /// Botones e íconos sueltos.
    static let control: CGFloat = 10
    /// Filas y bloques dentro de una tarjeta.
    static let row: CGFloat = 12
    /// Tarjetas.
    static let card: CGFloat = 16
    /// Paneles grandes y hojas.
    static let panel: CGFloat = 22
}

// MARK: - Tema

/// El tema de la app, elegido en Configuración.
///
/// - `system`: el de siempre; sigue al Mac (claro u oscuro).
/// - `dark`: todo oscuro, aunque el Mac esté en claro.
/// - `framed`: marco y barra lateral negros, y el contenido en una tarjeta
///   blanca. La idea del tema "Predeterminado" de Woday.
enum AppTheme: String, CaseIterable {
    case system, framed, dark

    static let storageKey = "appTheme"

    var label: String {
        switch self {
        case .system: return "Sistema"
        case .framed: return "Marco negro"
        case .dark:   return "Oscuro"
        }
    }

    /// Lo que se le pide a la ventana. El marco es oscuro: la tarjeta de
    /// adentro se vuelve a poner en claro por su cuenta.
    var windowScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .framed, .dark: return .dark
        }
    }

    /// El negro del marco: el mismo del ícono.
    static let frameColor = Color(hex: "#001218")
    /// La tarjeta del contenido: un blanco apenas cálido, como papel.
    static let cardColor = Color(hex: "#fdfdfc")
}


// MARK: - Letra de marca

/// Gabarito (licencia OFL, en `Fonts/`). Se registra al arrancar; si un
/// archivo faltara, `Font.custom` cae sola a la letra del sistema.
enum BrandFont {
    static func name(for weight: Font.Weight) -> String {
        switch weight {
        case .ultraLight, .thin, .light, .regular: return "Gabarito-Regular"
        case .medium: return "Gabarito-Medium"
        case .semibold: return "Gabarito-SemiBold"
        default: return "Gabarito-Bold"
        }
    }

    static func register() {
        for file in ["gabarito-400", "gabarito-500", "gabarito-600", "gabarito-700"] {
            guard let url = Bundle.main.url(forResource: file, withExtension: "ttf") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}
