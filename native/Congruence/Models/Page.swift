import Foundation

/// Cómo se ve un renglón que no es casilla.
enum PageLineStyle: String, CaseIterable, Equatable {
    case title, heading, body, bullet, dash

    var label: String {
        switch self {
        case .title:   return "Título"
        case .heading: return "Encabezado"
        case .body:    return "Cuerpo"
        case .bullet:  return "Lista con viñetas"
        case .dash:    return "Lista con guiones"
        }
    }
}

/// Un tramo de texto con negrita, cursiva o subrayado. Las posiciones son
/// UTF-16 dentro del texto del renglón, como las cuenta el editor.
struct PageMark: Equatable {
    static let bold = 1
    static let italic = 2
    static let underline = 4

    var loc: Int
    var len: Int
    var flags: Int

    /// Ordenados, sin vacíos, y los contiguos iguales fundidos: así dos
    /// páginas iguales se comparan iguales.
    static func normalized(_ marks: [PageMark], length: Int) -> [PageMark] {
        var out: [PageMark] = []
        for m in marks.sorted(by: { $0.loc < $1.loc }) {
            let desde = max(0, min(m.loc, length))
            let hasta = max(desde, min(m.loc + m.len, length))
            guard hasta > desde, m.flags & 7 != 0 else { continue }
            if var ultimo = out.last, ultimo.flags == (m.flags & 7), ultimo.loc + ultimo.len == desde {
                ultimo.len += hasta - desde
                out[out.count - 1] = ultimo
            } else {
                out.append(PageMark(loc: desde, len: hasta - desde, flags: m.flags & 7))
            }
        }
        return out
    }

    static func json(_ marks: [PageMark]) -> JSONValue? {
        marks.isEmpty ? nil : .array(marks.map { .array([.number(Double($0.loc)), .number(Double($0.len)), .number(Double($0.flags))]) })
    }

    static func from(_ json: JSONValue?) -> [PageMark] {
        guard case .array(let items)? = json else { return [] }
        return items.compactMap { item in
            guard case .array(let n) = item, n.count == 3,
                  let a = n[0].doubleValue, let b = n[1].doubleValue, let c = n[2].doubleValue else { return nil }
            return PageMark(loc: Int(a), len: Int(b), flags: Int(c))
        }
    }
}

/// Una línea de la página de Tareas: una casilla, o texto (un título, una
/// fecha, un párrafo, un ítem de lista, un renglón en blanco).
struct PageLine: Equatable {
    enum Kind: Equatable {
        case task(done: Bool)
        /// Cualquier renglón que no es casilla. El nombre viene de cuando
        /// todos eran títulos; qué es de verdad lo dice `style`.
        case title
    }
    var id: String
    var kind: Kind
    var text: String
    /// Sólo cuenta en los renglones que no son casilla.
    var style: PageLineStyle = .body
    var indent: Int = 0
    var marks: [PageMark] = []

    var isTask: Bool { if case .task = kind { return true }; return false }
    /// Una casilla sin nada escrito todavía: vive en la página, no se guarda.
    var isBlankTask: Bool { isTask && text.trimmingCharacters(in: .whitespaces).isEmpty }
    var isBlankText: Bool { !isTask && text.trimmingCharacters(in: .whitespaces).isEmpty }
}

/// Un renglón de texto de la página. Va aparte de las tareas para que ninguna
/// lista, widget ni conector lo confunda con una.
struct PageTitle: JSONRecord, Identifiable {
    var raw: [String: JSONValue]
    init(raw: [String: JSONValue]) { self.raw = raw }

    init(id: String, text: String, order: Double, style: PageLineStyle = .heading,
         indent: Int = 0, marks: [PageMark] = []) {
        raw = [:]
        self.id = id
        self.text = text
        self.noteOrder = order
        self.style = style
        self.indent = indent
        self.marks = marks
    }

    var id: String { get { string("id") ?? "" } set { set("id", .string(newValue)) } }
    var text: String { get { string("text") ?? "" } set { set("text", .string(newValue)) } }
    var noteOrder: Double? {
        get { double("noteOrder") }
        set { set("noteOrder", newValue.map(JSONValue.number) ?? .null) }
    }
    /// Los que se guardaron antes de que hubiera estilos eran encabezados.
    var style: PageLineStyle {
        get { string("style").flatMap(PageLineStyle.init) ?? .heading }
        set { set("style", .string(newValue.rawValue)) }
    }
    var indent: Int {
        get { Int(double("indent") ?? 0) }
        set { set("indent", newValue > 0 ? .number(Double(newValue)) : nil) }
    }
    var marks: [PageMark] {
        get { PageMark.from(raw["marks"]) }
        set { set("marks", PageMark.json(newValue)) }
    }
}

extension TodoTask {
    /// La sangría de la casilla en la página.
    var pageIndent: Int {
        get { Int(double("indent") ?? 0) }
        set { set("indent", newValue > 0 ? .number(Double(newValue)) : nil) }
    }
    /// Negrita, cursiva y subrayado dentro del texto, en la página.
    var pageMarks: [PageMark] {
        get { PageMark.from(raw["marks"]) }
        set { set("marks", PageMark.json(newValue)) }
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

/// La página como texto. La casilla, la viñeta y la sangría son caracteres de
/// verdad al principio del renglón: así seleccionar, cortar, pegar y deshacer
/// son los del sistema, y la página se siente como una nota y no como un
/// formulario.
enum PageText {
    static let open: Character = "○"
    static let done: Character = "●"
    static let bullet: Character = "•"
    static let dash: Character = "–"
    static let maxIndent = 3

    static func isCheck(_ c: Character?) -> Bool { c == open || c == done }
    static func isMarker(_ c: Character?) -> Bool { c == open || c == done || c == bullet || c == dash }

    /// Un renglón desarmado: sangría, marca (si la hay) y texto.
    struct Parts: Equatable {
        var indent = 0
        var marker: Character?
        /// La marca lleva su espacio detrás.
        var spaced = false
        var text = ""

        /// Cuántos caracteres hay antes del texto.
        var prefix: Int { indent + (marker == nil ? 0 : 1) + (spaced ? 1 : 0) }
        var isTask: Bool { PageText.isCheck(marker) }
        var isList: Bool { marker != nil }
        var isBlank: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    static func parts(_ raw: String) -> Parts {
        var p = Parts()
        var resto = Substring(raw)
        while resto.first == "\t" { p.indent += 1; resto = resto.dropFirst() }
        if let c = resto.first, isMarker(c) {
            // Una raya o una viñeta sólo es lista si lleva su espacio: "–" suelto
            // al empezar una frase es texto.
            let despues = resto.dropFirst()
            if isCheck(c) || despues.first == " " || despues.isEmpty {
                p.marker = c
                resto = despues
                if resto.first == " " { p.spaced = true; resto = resto.dropFirst() }
            }
        }
        // Tabuladores sueltos delante de un texto normal son parte del texto.
        if p.marker == nil, p.indent > 0 {
            p.indent = 0
            p.text = raw
        } else {
            p.text = String(resto)
        }
        return p
    }

    /// Qué es un renglón y qué dice.
    static func parse(_ raw: String) -> (kind: PageLine.Kind, text: String) {
        let p = parts(raw)
        if p.isTask { return (.task(done: p.marker == done), p.text) }
        return (.title, p.text)
    }

    /// Cuántos caracteres ocupan la sangría y la marca al principio.
    static func prefixLength(_ raw: String) -> Int { parts(raw).prefix }

    static func prefix(indent: Int, marker: Character?) -> String {
        guard let marker else { return "" }
        return String(repeating: "\t", count: max(0, min(indent, maxIndent))) + "\(marker) "
    }

    static func render(_ line: PageLine) -> String {
        switch line.kind {
        case .task(let hecha):
            return prefix(indent: line.indent, marker: hecha ? done : open) + line.text
        case .title:
            switch line.style {
            case .bullet: return prefix(indent: line.indent, marker: bullet) + line.text
            case .dash:   return prefix(indent: line.indent, marker: dash) + line.text
            default:      return line.text
            }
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
        while let ultima = out.last, ultima.isBlankText { out.removeLast() }
        return out
    }

    /// Un renglón de texto con su id, estilo y marcas, listo para guardar.
    static func line(raw: String, id: String, style: PageLineStyle, marks: [PageMark]) -> PageLine {
        let p = parts(raw)
        let largo = (p.text as NSString).length
        let limpias = PageMark.normalized(marks, length: largo)
        if p.isTask {
            return PageLine(id: id, kind: .task(done: p.marker == done), text: p.text,
                            style: .body, indent: p.indent, marks: limpias)
        }
        var estilo = style
        if p.marker == bullet { estilo = .bullet }
        else if p.marker == dash { estilo = .dash }
        else if estilo == .bullet || estilo == .dash { estilo = .body }
        return PageLine(id: id, kind: .title, text: p.text, style: estilo, indent: p.indent, marks: limpias)
    }

    static func lines(raw: [String], ids: [String]) -> [PageLine] {
        zip(raw, ids).map { line(raw: $0, id: $1, style: .body, marks: []) }
    }

    // MARK: - Pegar y copiar

    private static let checkPrefixes: [(String, Bool)] = [
        ("- [x] ", true), ("- [X] ", true), ("- [ ] ", false), ("[x] ", true), ("[X] ", true),
        ("[ ] ", false), ("[] ", false), ("☑ ", true), ("✓ ", true), ("✔ ", true), ("● ", true),
        ("☐ ", false), ("○ ", false), ("◦ ", false)
    ]
    private static let bulletPrefixes: [(String, Character)] = [
        ("• ", bullet), ("* ", bullet), ("- ", dash), ("– ", dash), ("— ", dash)
    ]

    /// Si el renglón venía como casilla: su texto y si estaba hecho.
    static func listItem(_ line: String) -> (text: String, done: Bool)? {
        let t = line.trimmingCharacters(in: .whitespaces)
        for (prefijo, hecha) in checkPrefixes where t.hasPrefix(prefijo) {
            return (String(t.dropFirst(prefijo.count)), hecha)
        }
        return nil
    }

    /// Si venía como ítem de lista con viñeta o guion.
    static func bulletItem(_ line: String) -> (text: String, marker: Character)? {
        let t = line.trimmingCharacters(in: .whitespaces)
        for (prefijo, marca) in bulletPrefixes where t.hasPrefix(prefijo) {
            return (String(t.dropFirst(prefijo.count)), marca)
        }
        return nil
    }

    /// Texto de fuera (una nota de Apple Notes, un mensaje) listo para
    /// insertarse donde está el cursor. Dentro de una casilla, cada renglón
    /// pegado es otra casilla, como en Notas.
    static func importing(_ pasted: String, intoTask: Bool, atBlankLine: Bool) -> String {
        let limpio = pasted.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var partes = limpio.components(separatedBy: "\n")
        func convertido(_ parte: String) -> String? {
            if let item = listItem(parte) { return "\(item.done ? done : open) \(item.text)" }
            if let item = bulletItem(parte) {
                return intoTask ? "\(open) \(item.text)" : "\(item.marker) \(item.text)"
            }
            return nil
        }
        guard partes.count > 1 else {
            if atBlankLine, let c = convertido(limpio) { return c }
            return limpio
        }
        while let ultima = partes.last, ultima.trimmingCharacters(in: .whitespaces).isEmpty { partes.removeLast() }
        var out: [String] = []
        for (i, parte) in partes.enumerated() {
            let suelto = parte.trimmingCharacters(in: .whitespaces)
            if i == 0 && !atBlankLine {
                // Continúa el renglón donde estaba el cursor.
                out.append(listItem(parte)?.text ?? bulletItem(parte)?.text ?? suelto)
            } else if let c = convertido(parte) {
                out.append(c)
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

    /// Lo que sale al copiar: casillas y listas que otras apps entienden.
    static func exporting(_ text: String) -> String {
        text.components(separatedBy: "\n").map { raw in
            let p = parts(raw)
            let sangria = String(repeating: "  ", count: p.indent)
            switch p.marker {
            case open?:   return sangria + "- [ ] " + p.text
            case done?:   return sangria + "- [x] " + p.text
            case bullet?: return sangria + "• " + p.text
            case dash?:   return sangria + "- " + p.text
            default:      return p.text
            }
        }.joined(separator: "\n")
    }
}
