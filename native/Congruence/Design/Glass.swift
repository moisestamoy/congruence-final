import SwiftUI

/// El vidrio líquido de la app.
///
/// En macOS 26 / iOS 26 es el vidrio del sistema (`glassEffect`): refracta lo
/// que hay detrás, brilla en el borde y, si es interactivo, se hincha bajo el
/// dedo o el puntero. Antes de 26 se dibuja una pastilla tenue del mismo
/// tamaño, para que el movimiento sea el mismo aunque cambie el material.
///
/// La regla de Motion.swift sigue valiendo: el vidrio marca lo elegido y se
/// mueve cuando cambias de elección. No decora.

// MARK: - Movimiento

enum LiquidMotion {
    /// Lo que se desliza de una opción a otra: rápido al salir, con un
    /// asentamiento leve al llegar, como una gota que se acomoda.
    static let slide = Animation.spring(response: 0.42, dampingFraction: 0.74)
    /// Lo que se hincha y vuelve: un pulso corto.
    static let swell = Animation.spring(response: 0.28, dampingFraction: 0.55)
}

// MARK: - Lente

/// La pastilla de vidrio que marca lo elegido. Lleva el color de la opción,
/// muy rebajado, para que se lea qué está activo sin volverse una caja.
struct GlassLens<S: InsettableShape>: View {
    let shape: S
    var tint: Color = Palette.accent
    /// Cuánto del color va en el vidrio.
    var strength: Double = 0.16
    var interactive = true

    var body: some View {
        if #available(macOS 26.0, iOS 26.0, *) {
            shape
                .fill(.clear)
                .glassEffect(glass, in: shape)
        } else {
            shape
                .fill(tint.opacity(strength * 0.7))
                .overlay(shape.strokeBorder(tint.opacity(strength * 1.6), lineWidth: 1))
        }
    }

    @available(macOS 26.0, iOS 26.0, *)
    private var glass: Glass {
        let g = Glass.regular.tint(tint.opacity(strength))
        return interactive ? g.interactive() : g
    }
}

// MARK: - Grupo de selección

/// Un grupo de opciones donde sólo una está elegida comparte un espacio de
/// nombres: así la lente sale de la opción anterior y se desliza hasta la
/// nueva, en vez de apagarse en una y encenderse en otra.
private struct SelectionNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    var selectionNamespace: Namespace.ID? {
        get { self[SelectionNamespaceKey.self] }
        set { self[SelectionNamespaceKey.self] = newValue }
    }
}

private struct SelectionGroup: ViewModifier {
    @Namespace private var ns

    func body(content: Content) -> some View {
        let grouped = content.environment(\.selectionNamespace, ns)
        if #available(macOS 26.0, iOS 26.0, *) {
            // El contenedor deja que los vidrios cercanos se fundan al
            // cruzarse en vez de superponerse.
            GlassEffectContainer(spacing: 8) { grouped }
        } else {
            grouped
        }
    }
}

extension View {
    /// Envuelve una fila de `Chip` o de `FilterLabel` de una sola elección:
    /// la marca de lo elegido se desliza entre ellas.
    func selectionGroup() -> some View {
        modifier(SelectionGroup())
    }

    /// Une esta vista a la lente del grupo, si hay grupo.
    @ViewBuilder
    func matchedSelection(_ id: String, in ns: Namespace.ID?) -> some View {
        if let ns {
            self.matchedGeometryEffect(id: id, in: ns)
        } else {
            self
        }
    }
}

// MARK: - Pulso

/// Un pulso corto cuando algo pasa a estar hecho: se hincha y se asienta,
/// como una gota que cae. Sólo al activarse; al desactivarse no hace nada.
private struct LiquidPulse: ViewModifier {
    let active: Bool
    var amount: CGFloat = 1.16
    @State private var pulses = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .keyframeAnimator(initialValue: CGFloat(1), trigger: pulses) { view, scale in
                view.scaleEffect(scale)
            } keyframes: { _ in
                KeyframeTrack {
                    SpringKeyframe(amount, duration: 0.14, spring: .snappy)
                    SpringKeyframe(1, duration: 0.45, spring: .bouncy(duration: 0.45, extraBounce: 0.1))
                }
            }
            .onChange(of: active) { _, ahora in
                if ahora && !reduceMotion { pulses += 1 }
            }
    }
}

extension View {
    func liquidPulse(_ active: Bool, amount: CGFloat = 1.16) -> some View {
        modifier(LiquidPulse(active: active, amount: amount))
    }
}
