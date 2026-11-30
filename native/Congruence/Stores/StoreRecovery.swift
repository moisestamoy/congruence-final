import Foundation

/// Qué hacer cuando un archivo local existe pero no se puede leer.
///
/// Antes el store arrancaba vacío (o con los hábitos de ejemplo) y el primer
/// cambio pisaba el archivo; peor, la siguiente subida fusionaba ese vacío
/// contra la nube y borraba allá lo que acá "faltaba". Ahora el archivo se
/// aparta a `backups/corrupt-…`, el store queda marcado como no confiable y
/// la sincronización no sube ese documento hasta que una bajada lo reponga.
enum StoreRecovery {
    /// Mueve el archivo ilegible a la carpeta de copias. Devuelve dónde quedó.
    @discardableResult
    static func quarantine(_ url: URL) -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return nil }
        let dir = url.deletingLastPathComponent().appendingPathComponent("backups", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let destino = dir.appendingPathComponent("corrupt-\(f.string(from: Date()))-\(url.lastPathComponent)")
        do {
            try fm.moveItem(at: url, to: destino)
            return destino
        } catch {
            // Si no se pudo mover, al menos una copia: lo que no puede pasar
            // es que el próximo guardado pise el único ejemplar.
            try? fm.copyItem(at: url, to: destino)
            return fm.fileExists(atPath: destino.path) ? destino : nil
        }
    }
}
