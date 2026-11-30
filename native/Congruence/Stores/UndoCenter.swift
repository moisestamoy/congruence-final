import Foundation

/// Deshacer (⌘Z) para lo que se hace con un toque y duele equivocarse:
/// borrar, completar, archivar, marcar.
///
/// Cada store guarda cómo estaba su documento antes del cambio y lo anota acá.
/// Se usa el `UndoManager` de la ventana, así el menú Edición y ⌘Z / ⇧⌘Z
/// funcionan solos y un campo de texto con el cursor sigue deshaciendo lo que
/// se escribió en él.
///
/// No se anota lo que llega de la nube ni lo que se escribe letra a letra. Y
/// cuando la nube trae una versión distinta, lo anotado para ese documento se
/// descarta: volver a una foto vieja pisaría lo que acaba de llegar.
final class UndoCenter {
    static let shared = UndoCenter()

    /// Cuántos pasos se guardan. Cada paso es una copia del documento.
    static let limit = 30

    /// El de la ventana principal. Lo pone la raíz de la app al aparecer.
    weak var manager: UndoManager? {
        didSet { manager?.levelsOfUndo = Self.limit }
    }

    /// Anota cómo deshacer un cambio. `undo` recibe el store y tiene que
    /// anotar a su vez cómo rehacer: eso lo vuelve ⇧⌘Z.
    func register<T: AnyObject>(_ target: T, name: String, undo: @escaping (T) -> Void) {
        guard let manager else { return }
        // Sin bucle de eventos (pruebas) los grupos se abren y cierran a mano.
        let aMano = !manager.groupsByEvent && !manager.isUndoing && !manager.isRedoing
        if aMano { manager.beginUndoGrouping() }
        manager.registerUndo(withTarget: target, handler: undo)
        manager.setActionName(name)
        if aMano { manager.endUndoGrouping() }
    }

    /// Olvida lo anotado para un store.
    func clear(_ target: AnyObject) {
        manager?.removeAllActions(withTarget: target)
    }
}
