import Foundation
import os
import SwiftUI

/// Cronómetro de desarrollo. Apagado no hace nada; se enciende con
///   open Congruence.app --args -perfLog YES
/// y deja los tiempos en `Application Support/Congruence/perf.log`.
enum Perf {
    static let on = UserDefaults.standard.bool(forKey: "perfLog")
    private static let clock = ContinuousClock()
    private static let queue = DispatchQueue(label: "perf.log")
    private static let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Congruence", isDirectory: true)
        let u = dir.appendingPathComponent("perf.log")
        try? FileManager.default.removeItem(at: u)
        return u
    }()

    static func now() -> ContinuousClock.Instant { clock.now }

    static func note(_ name: String, since inicio: ContinuousClock.Instant) {
        guard on else { return }
        let d = clock.now - inicio
        let ms = Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
        let linea = String(format: "%8.2f ms  %@\n", ms, name)
        queue.async {
            guard let data = linea.data(using: .utf8) else { return }
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile(); h.write(data); try? h.close()
            } else {
                try? data.write(to: url)
            }
        }
    }

    @discardableResult
    static func time<T>(_ name: String, _ work: () throws -> T) rethrows -> T {
        guard on else { return try work() }
        let t = clock.now
        defer { note(name, since: t) }
        return try work()
    }

    /// Vigila el hilo de la interfaz: anota cada vez que queda trabado más de
    /// dos cuadros (33 ms), que es lo que se siente como un tirón. Y tras cada
    /// marca resume el segundo y medio siguiente: cuántos cuadros llegaron
    /// tarde mientras la pantalla nueva entraba.
    static func watchStalls() {
        guard on else { return }
        let hilo = Thread {
            var tarde = 0, suma = 0.0, peor = 0.0
            var ventana: (nombre: String, desde: ContinuousClock.Instant)?
            while true {
                let t = clock.now
                let listo = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { listo.signal() }
                listo.wait()
                let ms = millis(clock.now - t)
                if ms > 33 { note(String(format: "TIRÓN de %.0f ms en el hilo de la interfaz", ms), since: clock.now) }
                if let nueva = pendiente.withLock({ p -> String? in defer { p = nil }; return p }) {
                    ventana = (nueva, clock.now); tarde = 0; suma = 0; peor = 0
                } else if let v = ventana {
                    if ms > 17 { tarde += 1 }
                    suma += ms; peor = max(peor, ms)
                    if millis(clock.now - v.desde) > 1500 {
                        note(String(format: "  1,5 s tras %@: %d cuadros tarde, %.0f ms ocupado, peor %.0f ms",
                                    v.nombre, tarde, suma, peor), since: clock.now)
                        ventana = nil
                    }
                }
                Thread.sleep(forTimeInterval: 0.004)
            }
        }
        hilo.qualityOfService = .userInteractive
        hilo.start()
    }

    private static let pendiente = OSAllocatedUnfairLock<String?>(initialState: nil)

    private static func millis(_ d: Duration) -> Double {
        Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
    }

    /// Una marca suelta, para saber qué pasaba alrededor de un tirón.
    static func mark(_ name: String) {
        guard on else { return }
        note("— " + name, since: clock.now)
        pendiente.withLock { $0 = name }
    }

    /// Lo que tarda en armarse el cuerpo de una vista.
    static func view<V: View>(_ name: String, @ViewBuilder _ content: () -> V) -> V {
        guard on else { return content() }
        let t = clock.now
        defer { note(name, since: t) }
        return content()
    }
}
