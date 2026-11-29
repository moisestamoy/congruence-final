import Foundation

/// Convierte el texto de una nota (pegado desde Apple Notes o de donde sea)
/// en tareas agrupadas: cada título pasa a ser un grupo y cada línea, una
/// tarea. Es una función pura: no toca el store, así se puede probar sola.
enum NoteImport {
    struct Section: Equatable {
        /// El título bajo el que estaban. `nil`: sueltas, sin título.
        var group: String?
        var tasks: [String]
    }

    private enum Line {
        case blank
        case item(String, done: Bool)   // traía marca de lista o casilla
        case plain(String)
    }

    /// `knownGroups`: los nombres de tus grupos. Una línea que coincide con
    /// uno es un título sin más dudas.
    static func parse(_ text: String, knownGroups: [String] = []) -> [Section] {
        let lines = text.components(separatedBy: .newlines).map(classify)
        let conMarcas = lines.contains { if case .item = $0 { return true }; return false }
        let known = Set(knownGroups.map(fold))
        let crudo = conMarcas ? marked(lines) : unmarked(lines, known: known)

        // Juntar los que repiten título y descartar lo vacío.
        var out: [Section] = []
        for s in crudo {
            let tasks = s.tasks.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard !tasks.isEmpty else { continue }
            if let i = out.firstIndex(where: { fold($0.group ?? "") == fold(s.group ?? "") && ($0.group == nil) == (s.group == nil) }) {
                out[i].tasks += tasks
            } else {
                out.append(Section(group: s.group, tasks: tasks))
            }
        }
        return out
    }

    // MARK: - Con marcas: lo marcado es tarea; lo demás, título

    private static func marked(_ lines: [Line]) -> [Section] {
        var out: [Section] = []
        for line in lines {
            switch line {
            case .blank:
                continue
            case .plain(let t):
                // Dos títulos seguidos: el primero era el nombre de la nota.
                if let last = out.last, last.tasks.isEmpty { out.removeLast() }
                out.append(Section(group: title(t), tasks: []))
            case .item(let t, let done):
                if out.isEmpty { out.append(Section(group: nil, tasks: [])) }
                // Lo que ya estaba tachado no vuelve como pendiente.
                if !done { out[out.count - 1].tasks.append(t) }
            }
        }
        return out
    }

    // MARK: - Sin marcas: bloques separados por una línea en blanco

    private static func unmarked(_ lines: [Line], known: Set<String>) -> [Section] {
        var bloques: [[String]] = [[]]
        for line in lines {
            switch line {
            case .blank: if !(bloques.last ?? []).isEmpty { bloques.append([]) }
            case .plain(let t), .item(let t, _): bloques[bloques.count - 1].append(t)
            }
        }
        bloques.removeAll(where: \.isEmpty)

        var out: [Section] = []
        var pendiente: String?   // un título que quedó solo, esperando su bloque
        for (n, original) in bloques.enumerated() {
            var bloque = original
            // La primera línea de la nota es su nombre si enseguida viene un título.
            if n == 0, bloque.count >= 3,
               isHeading(bloque[1], over: Array(bloque.dropFirst(2)), known: known),
               wordCount(bloque[0]) <= 6 {
                bloque.removeFirst()
            }
            if bloque.count == 1, bloques.count > 1, n < bloques.count - 1,
               isHeading(bloque[0], over: bloques[n + 1], known: known) {
                if let p = pendiente { out.append(Section(group: nil, tasks: [p])) }
                pendiente = title(bloque[0])
                continue
            }
            if bloque.count >= 2, isHeading(bloque[0], over: Array(bloque.dropFirst()), known: known) {
                if let p = pendiente { out.append(Section(group: nil, tasks: [p])); pendiente = nil }
                out.append(Section(group: title(bloque[0]), tasks: Array(bloque.dropFirst())))
            } else {
                out.append(Section(group: pendiente, tasks: bloque))
                pendiente = nil
            }
        }
        if let p = pendiente { out.append(Section(group: nil, tasks: [p])) }
        return out
    }

    /// Un título es corto y lo que sigue es más largo que él. "Comprar pan"
    /// seguido de "Pagar luz" son dos tareas, no un título y una tarea.
    private static func isHeading(_ line: String, over rest: [String], known: Set<String>) -> Bool {
        if known.contains(fold(title(line))) { return true }
        if line.hasSuffix(":") { return true }
        let n = wordCount(line)
        guard n <= 3, line.count <= 32, rest.count >= 2, !line.hasSuffix(".") else { return false }
        return rest.allSatisfy { wordCount($0) > n }
    }

    // MARK: - Líneas

    private static let marcas = try! NSRegularExpression(
        pattern: #"^\s*(?:[-*+•◦‣▪▫–—○◯☐☑✓✔]\s*)?(?:\[( |x|X)\]\s*)?(?:\d{1,2}[.)]\s+)?"#)

    private static func classify(_ raw: String) -> Line {
        let line = raw.replacingOccurrences(of: "\t", with: " ").trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return .blank }
        let ns = line as NSString
        guard let m = marcas.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)), m.range.length > 0 else {
            return .plain(line)
        }
        let marca = ns.substring(with: m.range)
        let resto = ns.substring(from: m.range.length).trimmingCharacters(in: .whitespaces)
        guard !resto.isEmpty else { return .blank }
        let casilla = m.range(at: 1).location != NSNotFound ? ns.substring(with: m.range(at: 1)) : ""
        let hecha = casilla.lowercased() == "x" || marca.contains("☑") || marca.contains("✓") || marca.contains("✔")
        return .item(resto, done: hecha)
    }

    private static func title(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespaces)
        while t.hasSuffix(":") { t.removeLast() }
        return t.trimmingCharacters(in: .whitespaces)
    }

    private static func wordCount(_ s: String) -> Int {
        s.split(whereSeparator: { $0 == " " }).count
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es"))
            .trimmingCharacters(in: .whitespaces)
    }
}
