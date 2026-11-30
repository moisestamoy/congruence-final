import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Guarda un archivo sin frenar la pantalla.
///
/// Antes cada cambio —cada casilla, cada letra en Pilares— codificaba el
/// documento entero y lo escribía en el hilo principal. Ahora el cambio queda
/// anotado y se escribe una fracción de segundo después, en segundo plano;
/// varios cambios seguidos terminan en una sola escritura.
///
/// Lo que nunca cambia: en memoria manda siempre lo último, y antes de que
/// alguien lea el archivo (una copia de seguridad, la fecha de modificación,
/// salir de la app) se escribe lo pendiente con `flush()`.
final class DiskWriter {
    private static let queue = DispatchQueue(label: "app.congruence.disk", qos: .utility)
    private static let registry = NSHashTable<DiskWriter>.weakObjects()
    private static let registryLock = NSLock()
    private static var observing = false

    private let url: URL
    private let delay: TimeInterval
    private let lock = NSLock()
    private var pending: (() -> Data?)?
    private var scheduled = false

    init(url: URL, delay: TimeInterval = 0.35) {
        self.url = url
        self.delay = delay
        Self.registryLock.lock()
        Self.registry.add(self)
        let instalar = !Self.observing
        Self.observing = true
        Self.registryLock.unlock()
        if instalar { Self.observeLifecycle() }
    }

    /// Anota lo que hay que escribir. `make` corre en segundo plano, así que
    /// tiene que capturar una copia del documento, no el store.
    func schedule(_ make: @escaping () -> Data?) {
        lock.lock()
        pending = make
        let lanzar = !scheduled
        scheduled = true
        lock.unlock()
        guard lanzar else { return }
        Self.queue.asyncAfter(deadline: .now() + delay) { [self] in drain() }
    }

    /// Escribe ya lo pendiente y espera a que termine.
    func flush() {
        Self.queue.sync { drain() }
    }

    /// Siempre en la cola: las escrituras salen en orden.
    private func drain() {
        lock.lock()
        let make = pending
        pending = nil
        scheduled = false
        lock.unlock()
        guard let data = make?() else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func flushAll() {
        registryLock.lock()
        let todos = registry.allObjects
        registryLock.unlock()
        for w in todos { w.flush() }
    }

    private static func observeLifecycle() {
        let centro = NotificationCenter.default
        #if os(macOS)
        let avisos = [NSApplication.willTerminateNotification, NSApplication.didResignActiveNotification]
        #else
        let avisos = [UIApplication.willTerminateNotification,
                      UIApplication.didEnterBackgroundNotification,
                      UIApplication.willResignActiveNotification]
        #endif
        for aviso in avisos {
            centro.addObserver(forName: aviso, object: nil, queue: nil) { _ in flushAll() }
        }
    }
}
