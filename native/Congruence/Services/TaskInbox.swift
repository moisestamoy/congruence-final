import Foundation

/// La bandeja por donde otras apps de esta Mac (el Notch) le piden cosas a
/// Congruence: añadir una tarea, marcarla, ponerle fecha. Dejan un archivo
/// por orden en `task-inbox/` y Congruence lo aplica; nadie más escribe
/// `tasks.json`, así la fusión con la nube sigue teniendo un solo dueño.
///
/// Cada orden dice el estado que quiere (hecha sí o no), no "alternar":
/// aplicarla dos veces da lo mismo.
enum TaskInbox {
    struct Order: Codable {
        var action: String          // "add" | "done" | "deadline"
        var id: String
        var text: String?
        var done: Bool?
        var deadline: String?
    }

    static func folder(base: URL? = nil) -> URL {
        let dir = (base ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Congruence", isDirectory: true))
            .appendingPathComponent("task-inbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Aplica lo que haya, en el orden en que llegó, y lo borra.
    @discardableResult
    static func drain(into store: TaskStore, base: URL? = nil) -> Int {
        let dir = folder(base: base)
        guard let archivos = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return 0 }
        var aplicadas = 0
        for url in archivos.filter({ $0.pathExtension == "json" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            defer { try? FileManager.default.removeItem(at: url) }
            guard let datos = try? Data(contentsOf: url),
                  let orden = try? JSONDecoder().decode(Order.self, from: datos) else { continue }
            switch orden.action {
            case "add":
                if store.addFromOutside(id: orden.id, text: orden.text ?? "", deadline: orden.deadline) { aplicadas += 1 }
            case "done":
                store.setDone(orden.id, done: orden.done ?? true); aplicadas += 1
            case "deadline":
                store.setDeadline(orden.id, deadline: orden.deadline); aplicadas += 1
            default:
                break
            }
        }
        return aplicadas
    }

    #if os(macOS)
    private static var source: DispatchSourceFileSystemObject?

    /// Vigila la carpeta: lo que el Notch deja se aplica al momento.
    static func watch(_ store: TaskStore) {
        guard source == nil else { return }
        let dir = folder()
        drain(into: store)
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        s.setEventHandler { [weak store] in
            guard let store else { return }
            // Un respiro: el archivo se escribe aparte y se mueve aquí, pero por si acaso.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { drain(into: store) }
        }
        s.setCancelHandler { close(fd) }
        s.resume()
        source = s
    }
    #endif
}
