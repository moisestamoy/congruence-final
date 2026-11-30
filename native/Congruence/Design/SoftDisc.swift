import SwiftUI

/// Un círculo de color difuminado, dibujado como gradiente.
///
/// Reemplaza a `Circle().fill(color).blur(radius:)`. El desenfoque de un
/// círculo grande obliga a pintar una capa aparte y pasarle un filtro cada
/// vez que la ventana cambia de tamaño; un gradiente radial con la misma
/// caída de luz se ve igual y cuesta casi nada.
struct SoftDisc: View {
    let color: Color
    /// El diámetro que tenía el círculo antes de difuminarse.
    let diameter: CGFloat
    /// El radio que se le pasaba a `.blur`.
    let blur: CGFloat

    /// Hasta dónde llega la luz desde el centro.
    private var reach: CGFloat { diameter / 2 + blur * Self.tail }

    var body: some View {
        Rectangle()
            .fill(RadialGradient(stops: Self.stops(color: color, radius: diameter / 2, blur: blur),
                                 center: .center, startRadius: 0, endRadius: reach))
            .frame(width: reach * 2, height: reach * 2)
    }

    /// Más allá de esto la luz ya no se distingue de cero.
    private static let tail: CGFloat = 3

    private static var profiles: [Int: [Double]] = [:]
    private static let lock = NSLock()
    private static let samples = 24

    static func stops(color: Color, radius: CGFloat, blur: CGFloat) -> [Gradient.Stop] {
        guard blur > 0, radius > 0 else { return [.init(color: color, location: 0), .init(color: color, location: 1)] }
        let perfil = profile(ratio: Double(radius / blur))
        return perfil.enumerated().map { i, v in
            Gradient.Stop(color: color.opacity(v), location: CGFloat(i) / CGFloat(perfil.count - 1))
        }
    }

    /// Cuánta luz queda a cada distancia del centro cuando un disco de radio
    /// `ratio` (medido en desvíos del desenfoque) pasa por un filtro gaussiano.
    /// Depende sólo de esa proporción, así que se calcula una vez por valor.
    private static func profile(ratio: Double) -> [Double] {
        let clave = Int((ratio * 20).rounded())
        lock.lock()
        defer { lock.unlock() }
        if let listo = profiles[clave] { return listo }
        let k = Double(clave) / 20
        let alcance = k + Double(tail)
        let pasosR = 48, pasosT = 48
        var out: [Double] = []
        out.reserveCapacity(samples + 1)
        for i in 0...samples {
            let rho = alcance * Double(i) / Double(samples)
            // Integral del gaussiano (σ = 1) sobre el disco, vista desde `rho`.
            var suma = 0.0
            for a in 0..<pasosR {
                let r = k * (Double(a) + 0.5) / Double(pasosR)
                for b in 0..<pasosT {
                    let t = 2 * Double.pi * (Double(b) + 0.5) / Double(pasosT)
                    let d2 = r * r + rho * rho - 2 * r * rho * cos(t)
                    suma += exp(-d2 / 2) * r
                }
            }
            let valor = suma * (k / Double(pasosR)) * (2 * Double.pi / Double(pasosT)) / (2 * Double.pi)
            out.append(min(1, max(0, valor)))
        }
        // El último punto apaga del todo: sin esto queda un borde apenas visible.
        out[samples] = 0
        profiles[clave] = out
        return out
    }
}
