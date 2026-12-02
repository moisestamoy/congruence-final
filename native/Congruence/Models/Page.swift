import Foundation

/// Una línea de la página de Tareas: una casilla, o texto suelto (un título,
/// una fecha, un renglón en blanco).
struct PageLine: Equatable {
    enum Kind: Equatable {
        case task(done: Bool)
        case title
    }
    var id: String
    var kind: Kind
    var text: String

    var isTask: Bool { if case .task = kind { return true }; return false }
    /// Una casilla sin nada escrito todavía: vive en la página, no se guarda.
    var isBlankTask: Bool { isTask && text.trimmingCharacters(in: .whitespaces).isEmpty }
}

/// Un título de la página. Va aparte de las tareas para que ninguna lista,
/// widget ni conector lo confunda con una.
struct PageTitle: JSONRecord, Identifiable {
    var raw: [String: JSONValue]
    init(raw: [String: JSONValue]) { self.raw = raw }

    init(id: String, text: String, order: Double) {
        raw = [:]
        self.id = id
        self.text = text
        self.noteOrder = order
    }

    var id: String { get { string("id") ?? "" } set { set("id", .string(newValue)) } }
    var text: String { get { string("text") ?? "" } set { set("text", .string(newValue)) } }
    var noteOrder: Double? {
        get { double("noteOrder") }
        set { set("noteOrder", newValue.map(JSONValue.number) ?? .null) }
    }
}

extension TasksDocument {
    var titles: [PageTitle] {
        get { RecordCache.array(raw["titles"]) }
        set { raw["titles"] = newValue.json }
    }
    /// Cuándo se armó la página por primera vez (milisegundos). Lo que se
    /// completa desde entonces se queda a la vista, marcado; lo de antes no.
    var pageSince: Double? {
        get { double("pageSince") }
        set { set("pageSince", newValue.map(JSONValue.number) ?? .null) }
    }
}

/// La página como texto. La casilla es un carácter de verdad al principio del
/// renglón: así seleccionar, cortar, pegar y deshacer son los del sistema, y
/// la página se siente como una nota y no como un formulario.
enum PageText {
    static let open: Character = "○"
    static let done: Character = "●"

    static func isMarker(_ c: Character?) -> Bool { c == open || c == done }

    /// Qué es un renglón y qué dice.
    static func parse(_ raw: String) -> (kind: PageLine.Kind, text: String) {
        guard let first = raw.first, isMarker(first) else { return (.title, raw) }
        var rest = raw.dropFirst()
        if rest.first == " " { rest = rest.dropFirst() }
        return (.task(done: first == done), String(rest))
    }

    /// Cuántos caracteres ocupa la casilla al principio de un renglón.
    static func prefixLength(_ raw: String) -> Int {
        guard isMarker(raw.first) else { return 0 }
        return raw.dropFirst().first == " " ? 2 : 1
    }

    static func render(_ line: PageLine) -> String {
        switch line.kind {
        case .title: return line.text
        case .task(let hecha): return "\(hecha ? done : open) \(line.text)"
        }
    }

    static func text(_ lines: [PageLine]) -> String {
        lines.map(render).joined(separator: "\n")
    }

    /// Los renglones de ahora con los ids de antes. Lo que no cambió arriba y
    /// abajo conserva el suyo; en el tramo del medio se reparten en orden y lo
    /// que sobra es nuevo.
    static func carry(old: [String], ids: [String], new: [String],
                      makeId: () -> String = { UUID().uuidString }) -> [String] {
        let tope = min(old.count, new.count, ids.count)
        var p = 0
        while p < tope, old[p] == new[p] { p += 1 }
        var s = 0
        while s < tope - p, old[old.count - 1 - s] == new[new.count - 1 - s] { s += 1 }
        let medioViejo = max(0, min(old.count, ids.count) - p - s)
        var out: [String] = []
        out.reserveCapacity(new.count)
        for i in 0..<new.count {
            if i < p {
                out.append(ids[i])
            } else if i >= new.count - s {
                out.append(ids[old.count - (new.count - i)])
            } else if i - p < medioViejo {
                out.append(ids[i])
            } else {
                out.append(makeId())
            }
        }
        return out
    }

    /// Lo que de verdad se guarda: sin casillas en blanco y sin los
    /// renglones vacíos del final.
    static func settled(_ lines: [PageLine]) -> [PageLine] {
        var out = lines.filter { !$0.isBlankTask }
        while let ultima = out.last, !ultima.isTask, ultima.text.trimmingCharacters(in: .whitespaces).isEmpty {
            out.removeLast()
        }
        return out
    }

    static func lines(raw: [String], ids: [String]) -> [PageLine] {
        zip(raw, ids).map { r, id in
            let (kind, text) = parse(r)
            return PageLine(id: id, kind: kind, text: text)
        }
    }

    // MARK: - Pegar y copiar

    private static let listPrefixes: [(String, Bool?)] = [
        ("- [x] ", true), ("- [X] ", true), ("- [ ] ", false), ("[x] ", true), ("[X] ", true),
        ("[ ] ", false), ("[] ", false), ("☑ ", true), ("✓ ", true), ("✔ ", true), ("● ", true),
        ("☐ ", false), ("○ ", false), ("◦ ", false), ("• ", false), ("- ", false), ("* ", false), ("– ", false)
    ]

    /// Si el renglón venía como ítem de lista: su texto y si estaba hecho.
    static func listItem(_ line: String) -> (text: String, done: Bool)? {
        let t = line.trimmingCharacters(in: .whitespaces)
        for (prefijo, hecha) in listPrefixes where t.hasPrefix(prefijo) {
            return (String(t.dropFirst(prefijo.count)), hecha ?? false)
        }
        return nil
    }

    /// Texto de fuera (una nota de Apple Notes, un mensaje) listo para
    /// insertarse donde está el cursor. Dentro de una casilla, cada renglón
    /// pegado es otra casilla, como en Notas.
    static func importing(_ pasted: String, intoTask: Bool, atBlankLine: Bool) -> String {
        let limpio = pasted.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var partes = limpio.components(separatedBy: "\n")
        guard partes.count > 1 else {
            if atBlankLine, let item = listItem(limpio) { return "\(item.done ? done : open) \(item.text)" }
            return limpio
        }
        while let ultima = partes.last, ultima.trimmingCharacters(in: .whitespaces).isEmpty { partes.removeLast() }
        var out: [String] = []
        for (i, parte) in partes.enumerated() {
            let item = listItem(parte)
            let suelto = parte.trimmingCharacters(in: .whitespaces)
            if i == 0 && !atBlankLine {
                // Continúa el renglón donde estaba el cursor.
                out.append(item?.text ?? suelto)
            } else if let item {
                out.append("\(item.done ? done : open) \(item.text)")
            } else if suelto.isEmpty {
                if !intoTask { out.append("") }
            } else if intoTask {
                out.append("\(open) \(suelto)")
            } else {
                out.append(suelto)
            }
        }
        return out.joined(separator: "\n")
    }

    /// Lo que sale al copiar: casillas que otras apps entienden.
    static func exporting(_ text: String) -> String {
        text.components(separatedBy: "\n").map { raw in
            let (kind, texto) = parse(raw)
            switch kind {
            case .title: return texto
            case .task(let hecha): return (hecha ? "- [x] " : "- [ ] ") + texto
            }
        }.joined(separator: "\n")
    }
}
