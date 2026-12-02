import Foundation
#if os(macOS)
import AppKit
typealias PlatformFont = NSFont
#else
import UIKit
typealias PlatformFont = UIFont
#endif

// El motor de la página de Tareas, sin nada de SwiftUI: así las pruebas lo
// manejan con un editor de mentira y ejercitan las mismas teclas que tú.

// MARK: - Estilo

enum PageStyle {
    /// Marca el carácter de la casilla: 0 abierta, 1 hecha.
    static let check = NSAttributedString.Key("congruence.page.check")
    /// Negrita, cursiva y subrayado de un tramo (los bits de `PageMark`).
    static let marks = NSAttributedString.Key("congruence.page.marks")

    #if os(macOS)
    static let bodySize: CGFloat = 15
    static let headingSize: CGFloat = 19
    static let titleSize: CGFloat = 26
    #else
    static let bodySize: CGFloat = 17
    static let headingSize: CGFloat = 21
    static let titleSize: CGFloat = 28
    #endif
    static let checkSize: CGFloat = bodySize + 3
    static let checkGap: CGFloat = 9
    static let indentStep: CGFloat = 24

    // Los colores los pone la vista (salen de `Palette`); aquí hay unos por
    // defecto para que el motor funcione solo.
    #if os(macOS)
    static var textColor: PlatformColor = .labelColor
    static var doneColor: PlatformColor = .tertiaryLabelColor
    static var faintColor: PlatformColor = .tertiaryLabelColor
    static var accentColor: PlatformColor = .controlAccentColor
    static var onAccentColor: PlatformColor = .white
    #else
    static var textColor: PlatformColor = .label
    static var doneColor: PlatformColor = .tertiaryLabel
    static var faintColor: PlatformColor = .tertiaryLabel
    static var accentColor: PlatformColor = .tintColor
    static var onAccentColor: PlatformColor = .white
    #endif

    static var bodyFont: PlatformFont { .systemFont(ofSize: bodySize) }

    static func font(size: CGFloat, bold: Bool, italic: Bool) -> PlatformFont {
        let base = PlatformFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
        guard italic else { return base }
        #if os(macOS)
        let d = base.fontDescriptor.withSymbolicTraits(bold ? [.italic, .bold] : .italic)
        return NSFont(descriptor: d, size: size) ?? base
        #else
        if let d = base.fontDescriptor.withSymbolicTraits(bold ? [.traitItalic, .traitBold] : .traitItalic) {
            return UIFont(descriptor: d, size: size)
        }
        return base
        #endif
    }

    private static func width(_ s: String) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: PlatformFont.systemFont(ofSize: bodySize)]).width
    }

    /// Aire extra después del carácter de la casilla, para que el círculo
    /// dibujado encima (más grande que la letra) no pise el texto.
    static let markerKern: CGFloat = checkSize + checkGap - 14

    /// El ancho que ocupa la casilla con su aire: de ahí cuelga el texto
    /// cuando un renglón dobla.
    static let checkIndent: CGFloat = ceil(width(String(PageText.open)) + markerKern + width(" "))
    static let bulletIndent: CGFloat = ceil(width("\(PageText.bullet) "))
    static let dashIndent: CGFloat = ceil(width("\(PageText.dash) "))

    static func size(_ parts: PageText.Parts, _ style: PageLineStyle) -> (size: CGFloat, bold: Bool) {
        if parts.isList { return (bodySize, false) }
        switch style {
        case .title:   return (titleSize, true)
        case .heading: return (headingSize, true)
        default:       return (bodySize, false)
        }
    }

    /// Los atributos de un renglón entero, antes de negritas.
    static func attributes(parts: PageText.Parts, style: PageLineStyle, flags: Int = 0) -> [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 2
        p.tabStops = []
        p.defaultTabInterval = indentStep
        var color = textColor
        if parts.isList {
            let sangria = CGFloat(parts.indent) * indentStep
            switch parts.marker {
            case PageText.bullet?: p.headIndent = sangria + bulletIndent
            case PageText.dash?:   p.headIndent = sangria + dashIndent
            default:               p.headIndent = sangria + checkIndent
            }
            p.paragraphSpacing = parts.isTask ? 6 : 4
            if parts.marker == PageText.done { color = doneColor }
        } else {
            switch style {
            case .title:
                p.paragraphSpacingBefore = 8
                p.paragraphSpacing = 8
            case .heading:
                p.paragraphSpacingBefore = 14
                p.paragraphSpacing = 7
            default:
                p.paragraphSpacing = 4
            }
        }
        let t = size(parts, style)
        var out: [NSAttributedString.Key: Any] = [
            .font: font(size: t.size, bold: t.bold || flags & PageMark.bold != 0, italic: flags & PageMark.italic != 0),
            .foregroundColor: color,
            .paragraphStyle: p
        ]
        if flags & PageMark.underline != 0 { out[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if flags & 7 != 0 { out[marks] = NSNumber(value: flags & 7) }
        return out
    }
}

/// Dibuja la casilla encima de su carácter: un círculo, o un círculo lleno
/// con la palomita.
final class PageLayoutManager: NSLayoutManager {
    /// El rectángulo de la casilla del carácter `index`, en coordenadas del
    /// contenedor de texto.
    func checkRect(forCharacterAt index: Int) -> CGRect {
        let g = glyphIndexForCharacter(at: index)
        let frag = lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
        let loc = location(forGlyphAt: g)
        let d = PageStyle.checkSize
        let cy = frag.minY + loc.y - PageStyle.bodyFont.capHeight / 2
        return CGRect(x: frag.minX + loc.x, y: cy - d / 2, width: d, height: d)
    }

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage else { return }
        #if os(macOS)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        #else
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        #endif
        let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        storage.enumerateAttribute(PageStyle.check, in: chars) { value, range, _ in
            guard let hecha = (value as? NSNumber)?.boolValue else { return }
            let r = checkRect(forCharacterAt: range.location).offsetBy(dx: origin.x, dy: origin.y)
            ctx.saveGState()
            if hecha {
                ctx.setFillColor(PageStyle.accentColor.cgColor)
                ctx.fillEllipse(in: r)
                ctx.setStrokeColor(PageStyle.onAccentColor.cgColor)
                ctx.setLineWidth(1.8)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.move(to: CGPoint(x: r.minX + r.width * 0.29, y: r.minY + r.height * 0.53))
                ctx.addLine(to: CGPoint(x: r.minX + r.width * 0.44, y: r.minY + r.height * 0.68))
                ctx.addLine(to: CGPoint(x: r.minX + r.width * 0.72, y: r.minY + r.height * 0.34))
                ctx.strokePath()
            } else {
                ctx.setStrokeColor(PageStyle.faintColor.cgColor)
                ctx.setLineWidth(1.5)
                ctx.strokeEllipse(in: r.insetBy(dx: 0.75, dy: 0.75))
            }
            ctx.restoreGState()
        }
    }
}

// MARK: - Órdenes y estado

/// Lo que la barra le pide a la página.
enum PageCommand: Equatable {
    case check
    case style(PageLineStyle)
    case mark(Int)
    case indent, outdent
    case moveUp, moveDown
}

/// Qué hay bajo el cursor, para que la barra lo muestre encendido.
struct PageState: Equatable {
    var isTask = false
    var isList = false
    var style: PageLineStyle = .body
    var marks = 0
}

/// Lo que el motor necesita del editor de cada plataforma.
protocol PageTextHost: AnyObject {
    var pageStorage: NSTextStorage { get }
    var pageSelection: NSRange { get set }
    var pageTyping: [NSAttributedString.Key: Any] { get set }
    var pageUndo: UndoManager? { get }
    /// Reemplaza texto como si lo hubieras tecleado (se puede deshacer) y deja
    /// el cursor en `caret`, o al final de lo insertado. Avisa con `textChanged`.
    func pageReplace(_ range: NSRange, with text: NSAttributedString, caret: Int?)
    func pageRedraw()
}

// MARK: - El motor

final class PageCore: NSObject {
    weak var host: PageTextHost?
    var onChange: ([PageLine], Set<String>) -> Void = { _, _ in }
    var onCheck: (Bool) -> Void = { _ in }
    var onDetail: (String) -> Void = { _ in }
    var onState: (PageState) -> Void = { _ in }
    /// Cuánto espera para guardar después de la última tecla.
    var saveDelay: TimeInterval = 0.45

    private(set) var raw: [String] = []
    private(set) var ids: [String] = []
    /// Título, encabezado o cuerpo de cada renglón de texto, por id.
    private var styleById: [String: PageLineStyle] = [:]
    /// Las líneas que el almacén conocía la última vez que nos pusimos de acuerdo.
    private var known = Set<String>()
    private var pending: DispatchWorkItem?
    /// Líneas borradas en esta sesión, por su texto: para reconocerlas si vuelven.
    private var removed: [String: [String]] = [:]
    /// Al mover un renglón, los ids ya se saben: no hay que adivinarlos.
    private var forcedIds: [String]?
    private var loading = false
    private var lastCaret = 0
    private var adjustingSelection = false
    /// Negrita pedida sin selección: vale para lo próximo que escribas.
    private var pendingMarks: Int?
    private var lastState = PageState()
    var lastToken = 0

    var hasPending: Bool { pending != nil }

    private var string: NSString { (host?.pageStorage.string ?? "") as NSString }

    private static func split(_ s: String) -> [String] { s.components(separatedBy: "\n") }

    /// Sin nada escrito: sólo la casilla vacía del principio.
    var isEmpty: Bool { raw.count <= 1 && PageText.parts(raw.first ?? "").isBlank }

    // MARK: Renglones

    private func start(of i: Int) -> Int {
        var n = 0
        for k in 0..<min(i, raw.count) { n += (raw[k] as NSString).length + 1 }
        return n
    }

    private func lineIndex(at location: Int) -> Int {
        var cuenta = 0
        for (i, r) in raw.enumerated() {
            let largo = (r as NSString).length
            if location <= cuenta + largo { return i }
            cuenta += largo + 1
        }
        return max(0, raw.count - 1)
    }

    private func range(of i: Int) -> NSRange {
        NSRange(location: start(of: i), length: (raw[i] as NSString).length)
    }

    private func style(of i: Int) -> PageLineStyle {
        guard ids.indices.contains(i) else { return .body }
        return styleById[ids[i]] ?? .body
    }

    private func currentLine() -> (i: Int, range: NSRange, parts: PageText.Parts)? {
        guard let host, !raw.isEmpty else { return nil }
        let i = lineIndex(at: host.pageSelection.location)
        return (i, range(of: i), PageText.parts(raw[i]))
    }

    /// Los renglones que toca la selección.
    private func selectedLines() -> ClosedRange<Int> {
        guard let host, !raw.isEmpty else { return 0...0 }
        let sel = host.pageSelection
        let a = lineIndex(at: sel.location)
        var b = lineIndex(at: sel.location + sel.length)
        // Una selección que acaba justo al empezar un renglón no lo incluye.
        if b > a, sel.location + sel.length == start(of: b) { b -= 1 }
        return a...max(a, b)
    }

    private func marks(of i: Int) -> [PageMark] {
        guard let storage = host?.pageStorage else { return [] }
        let r = range(of: i)
        let prefijo = PageText.parts(raw[i]).prefix
        let texto = NSRange(location: r.location + prefijo, length: max(0, r.length - prefijo))
        guard texto.length > 0, texto.location + texto.length <= storage.length else { return [] }
        var out: [PageMark] = []
        storage.enumerateAttribute(PageStyle.marks, in: texto) { valor, tramo, _ in
            guard let f = (valor as? NSNumber)?.intValue, f & 7 != 0 else { return }
            out.append(PageMark(loc: tramo.location - texto.location, len: tramo.length, flags: f))
        }
        return out
    }

    /// La página tal como está escrita ahora.
    func currentLines() -> [PageLine] {
        raw.indices.map { PageText.line(raw: raw[$0], id: ids[$0], style: style(of: $0), marks: marks(of: $0)) }
    }

    var lines: [PageLine] { currentLines() }

    // MARK: Dar forma

    private func restyle(_ indices: some Sequence<Int>) {
        guard let storage = host?.pageStorage else { return }
        loading = true
        storage.beginEditing()
        for i in indices where raw.indices.contains(i) {
            let r = range(of: i)
            // El salto de línea es parte del renglón.
            let entero = NSRange(location: r.location, length: min(r.length + 1, storage.length - r.location))
            guard entero.length > 0 else { continue }
            let parts = PageText.parts(raw[i])
            let estilo = style(of: i)
            let suyas = marks(of: i)
            storage.setAttributes(PageStyle.attributes(parts: parts, style: estilo), range: entero)
            for m in suyas {
                let tramo = NSRange(location: r.location + parts.prefix + m.loc, length: m.len)
                guard tramo.location + tramo.length <= r.location + r.length else { continue }
                storage.addAttributes(PageStyle.attributes(parts: parts, style: estilo, flags: m.flags), range: tramo)
            }
            if parts.isTask {
                storage.addAttributes([.foregroundColor: PlatformColor.clear,
                                       .font: PageStyle.bodyFont,
                                       .kern: PageStyle.markerKern,
                                       PageStyle.check: NSNumber(value: parts.marker == PageText.done)],
                                      range: NSRange(location: r.location + parts.indent, length: 1))
            } else if parts.isList {
                storage.addAttributes([.foregroundColor: PageStyle.faintColor, .font: PageStyle.bodyFont],
                                      range: NSRange(location: r.location + parts.indent, length: 1))
            }
        }
        storage.endEditing()
        loading = false
    }

    /// Recolorea todo: cambió el tema.
    func restyleAll() {
        restyle(raw.indices)
        refreshTyping()
        host?.pageRedraw()
    }

    /// Lo que llevará lo próximo que escribas.
    func typingAttributes() -> [NSAttributedString.Key: Any] {
        guard let host, let l = currentLine() else {
            return PageStyle.attributes(parts: PageText.Parts(), style: .body)
        }
        return PageStyle.attributes(parts: l.parts, style: style(of: l.i), flags: marksAtCaret(host.pageSelection, l))
    }

    private func marksAtCaret(_ sel: NSRange, _ l: (i: Int, range: NSRange, parts: PageText.Parts)) -> Int {
        if let pendingMarks { return pendingMarks }
        guard let storage = host?.pageStorage else { return 0 }
        let inicio = l.range.location + l.parts.prefix
        let donde = sel.length > 0 ? sel.location : sel.location - 1
        guard donde >= inicio, donde < storage.length, donde < l.range.location + l.range.length else { return 0 }
        return (storage.attribute(PageStyle.marks, at: donde, effectiveRange: nil) as? NSNumber)?.intValue ?? 0
    }

    private func refreshTyping() {
        host?.pageTyping = typingAttributes()
        publishState()
    }

    private func publishState() {
        guard let host, let l = currentLine() else { return }
        let s = PageState(isTask: l.parts.isTask, isList: l.parts.isList,
                          style: l.parts.marker == PageText.bullet ? .bullet
                               : l.parts.marker == PageText.dash ? .dash
                               : l.parts.isTask ? .body : style(of: l.i),
                          marks: marksAtCaret(host.pageSelection, l))
        if s != lastState { lastState = s; onState(s) }
    }

    // MARK: Del almacén a la página

    /// Lo que hay guardado. Si es lo mismo que ya se ve, no se toca nada; si
    /// cambió por fuera (la nube, otra vista, el Notch), la página se vuelve a
    /// armar con el cursor en la misma línea.
    func sync(from guardadas: [PageLine]) {
        guard let host else { return }
        if hasPending { return }
        let stored = PageText.settled(guardadas)
        let actuales = currentLines()
        if !raw.isEmpty && PageText.settled(actuales) == stored { known = Set(stored.map(\.id)); return }

        // Dónde estaba el cursor: en qué línea y a cuántos caracteres.
        let caret = host.pageSelection.location
        var linea: String?
        var columna = 0
        if !raw.isEmpty {
            let i = lineIndex(at: caret)
            linea = ids[i]
            columna = caret - start(of: i)
        }

        var nuevas = stored
        // La casilla que estabas por escribir sigue ahí.
        if let linea, let i = ids.firstIndex(of: linea), actuales[i].isBlankTask,
           !nuevas.contains(where: { $0.id == linea }) {
            let antes = i > 0 ? ids[i - 1] : nil
            let lugar = antes.flatMap { a in nuevas.firstIndex { $0.id == a } }.map { $0 + 1 } ?? nuevas.count
            nuevas.insert(actuales[i], at: min(lugar, nuevas.count))
        }
        if PageText.text(nuevas).isEmpty {
            nuevas = [PageLine(id: UUID().uuidString, kind: .task(done: false), text: "")]
        }

        loading = true
        let texto = PageText.text(nuevas)
        let storage = host.pageStorage
        storage.beginEditing()
        storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: texto)
        raw = Self.split(texto)
        ids = nuevas.map(\.id)
        for l in nuevas where !l.isTask { styleById[l.id] = l.style }
        // Las negritas van como atributo; `restyle` las convierte en letra.
        for (i, l) in nuevas.enumerated() where !l.marks.isEmpty {
            let base = start(of: i) + PageText.parts(raw[i]).prefix
            for m in l.marks where base + m.loc + m.len <= storage.length {
                storage.addAttribute(PageStyle.marks, value: NSNumber(value: m.flags),
                                     range: NSRange(location: base + m.loc, length: m.len))
            }
        }
        storage.endEditing()
        loading = false
        restyle(raw.indices)
        known = Set(stored.map(\.id))

        var destino = (texto as NSString).length
        if let linea, let i = ids.firstIndex(of: linea) {
            destino = start(of: i) + min(columna, (raw[i] as NSString).length)
        } else if linea != nil {
            destino = min(caret, (texto as NSString).length)
        }
        adjustingSelection = true
        host.pageSelection = NSRange(location: destino, length: 0)
        adjustingSelection = false
        lastCaret = destino
        pendingMarks = nil
        refreshTyping()
        host.pageRedraw()
    }

    // MARK: De la página al almacén

    private func replace(_ range: NSRange, with text: String, caret: Int? = nil) {
        guard let host else { return }
        host.pageReplace(range, with: NSAttributedString(string: text, attributes: typingAttributes()), caret: caret)
    }

    /// Algo se escribió, borró o pegó.
    func textChanged() {
        guard !loading, let host else { return }
        // Sin nada, la página vuelve a ofrecer su primera casilla.
        if host.pageStorage.length == 0 {
            // Todo lo que había se anota como borrado: si vuelve con ⌘Z, es lo mismo.
            for (id, r) in zip(ids, raw) {
                let texto = PageText.parts(r).text
                if !texto.isEmpty { removed[texto, default: []].append(id) }
            }
            raw = [""]
            ids = [UUID().uuidString]
            replace(NSRange(location: 0, length: 0), with: "\(PageText.open) ")
            return
        }
        let nuevas = Self.split(host.pageStorage.string)
        var nuevosIds: [String]
        if let forzados = forcedIds, forzados.count == nuevas.count {
            nuevosIds = forzados
        } else {
            nuevosIds = PageText.carry(old: raw, ids: ids, new: nuevas)
            // Una línea que se fue y vuelve igual (⌘Z) es la misma línea.
            let antes = Set(ids)
            var ahora = Set(nuevosIds)
            for i in nuevosIds.indices where !antes.contains(nuevosIds[i]) {
                let texto = PageText.parts(nuevas[i]).text
                guard !texto.isEmpty, var pila = removed[texto] else { continue }
                while let id = pila.popLast() {
                    if !ahora.contains(id) { ahora.remove(nuevosIds[i]); nuevosIds[i] = id; ahora.insert(id); break }
                }
                removed[texto] = pila.isEmpty ? nil : pila
            }
            for (id, r) in zip(ids, raw) where !ahora.contains(id) {
                let texto = PageText.parts(r).text
                if !texto.isEmpty { removed[texto, default: []].append(id) }
            }
            if removed.count > 500 { removed.removeAll() }
        }
        forcedIds = nil

        // Qué renglones cambiaron: sólo ésos se vuelven a vestir.
        let tope = min(raw.count, nuevas.count)
        var p = 0
        while p < tope, raw[p] == nuevas[p], ids[p] == nuevosIds[p] { p += 1 }
        var s = 0
        while s < tope - p, raw[raw.count - 1 - s] == nuevas[nuevas.count - 1 - s],
              ids[ids.count - 1 - s] == nuevosIds[nuevosIds.count - 1 - s] { s += 1 }
        ids = nuevosIds
        raw = nuevas
        restyle(max(0, p - 1)..<min(nuevas.count, nuevas.count - s + 1))
        refreshTyping()
        markDirty()
    }

    /// Guardar espera a una pausa: cada tecla no reescribe las tareas.
    private func markDirty() {
        pending?.cancel()
        let trabajo = DispatchWorkItem { [weak self] in self?.flush() }
        pending = trabajo
        DispatchQueue.main.asyncAfter(deadline: .now() + saveDelay, execute: trabajo)
    }

    /// Guarda ya lo que esté esperando.
    func flush() {
        guard pending != nil else { return }
        pending?.cancel()
        pending = nil
        let actuales = currentLines()
        let antes = known
        known = Set(PageText.settled(actuales).map(\.id))
        onChange(actuales, antes)
    }

    func attributes(at location: Int) -> [NSAttributedString.Key: Any] { typingAttributes() }

    /// El id de la tarea del renglón, si es una casilla con texto.
    func taskId(at location: Int) -> String? {
        guard !raw.isEmpty else { return nil }
        let i = lineIndex(at: location)
        let p = PageText.parts(raw[i])
        return p.isTask && !p.isBlank ? ids[i] : nil
    }

    // MARK: Teclas

    /// Enter. Devuelve si ya se encargó.
    func insertNewline() -> Bool {
        guard let host, let l = currentLine() else { return false }
        let sel = host.pageSelection
        // Un renglón normal o un título: el Enter de siempre. El renglón nuevo
        // nace como cuerpo, igual que en Notas.
        guard l.parts.isList, let marca = l.parts.marker else { return false }
        if l.parts.isBlank && sel.length == 0 {
            // Enter en un ítem vacío: primero pierde sangría, después sale de la lista.
            if l.parts.indent > 0 {
                replace(NSRange(location: l.range.location, length: 1), with: "",
                        caret: l.range.location + l.parts.prefix - 1)
            } else {
                replace(l.range, with: "")
            }
            return true
        }
        let desde = max(sel.location, l.range.location + l.parts.prefix)
        let hasta = max(sel.location + sel.length, desde)
        let siguiente = PageText.prefix(indent: l.parts.indent, marker: l.parts.isTask ? PageText.open : marca)
        replace(NSRange(location: desde, length: hasta - desde), with: "\n" + siguiente)
        return true
    }

    /// Borrar hacia atrás justo después de la casilla: primero quita sangría,
    /// después la casilla.
    func deleteBackward() -> Bool {
        guard let host, let l = currentLine() else { return false }
        let sel = host.pageSelection
        guard sel.length == 0, l.parts.prefix > 0,
              sel.location <= l.range.location + l.parts.prefix else { return false }
        if l.parts.indent > 0 {
            replace(NSRange(location: l.range.location, length: 1), with: "", caret: sel.location - 1)
        } else {
            replace(NSRange(location: l.range.location, length: sel.location - l.range.location), with: "")
        }
        return true
    }

    /// Un espacio después de "-", "*" o "[]" al principio convierte el
    /// renglón: guion, viñeta o casilla, como en Notas.
    func insertSpace() -> Bool {
        guard let host, let l = currentLine(), l.parts.marker == nil else { return false }
        let sel = host.pageSelection
        guard sel.length == 0 else { return false }
        let antes = string.substring(with: NSRange(location: l.range.location, length: sel.location - l.range.location))
        let marca: Character
        switch antes {
        case "-":         marca = PageText.dash
        case "*":         marca = PageText.bullet
        case "[]", "[ ]": marca = PageText.open
        default: return false
        }
        if ids.indices.contains(l.i) { styleById[ids[l.i]] = .body }
        replace(NSRange(location: l.range.location, length: sel.location - l.range.location), with: "\(marca) ")
        return true
    }

    /// Tab y ⇧Tab sangran casillas y listas.
    func insertTab(back: Bool) -> Bool {
        guard let host, !raw.isEmpty else { return false }
        let renglones = selectedLines()
        let listas = renglones.filter { PageText.parts(raw[$0]).isList }
        guard !listas.isEmpty else { return back }
        let sel = host.pageSelection
        var corrimiento = 0
        for i in listas.reversed() {
            let p = PageText.parts(raw[i])
            let inicio = start(of: i)
            if back {
                guard p.indent > 0 else { continue }
                replace(NSRange(location: inicio, length: 1), with: "", caret: inicio)
                corrimiento -= 1
            } else {
                guard p.indent < PageText.maxIndent else { continue }
                replace(NSRange(location: inicio, length: 0), with: "\t", caret: inicio)
                corrimiento += 1
            }
        }
        adjustingSelection = true
        if listas.count == 1 {
            host.pageSelection = NSRange(location: max(start(of: listas[0]), sel.location + corrimiento), length: sel.length)
        } else {
            let a = start(of: renglones.lowerBound)
            let b = range(of: renglones.upperBound)
            host.pageSelection = NSRange(location: a, length: b.location + b.length - a)
        }
        adjustingSelection = false
        lastCaret = host.pageSelection.location
        refreshTyping()
        return true
    }

    /// Pone o quita la casilla, o cambia el estilo, de los renglones elegidos.
    func setLine(_ comando: PageCommand) {
        guard let host, !raw.isEmpty else { return }
        let renglones = selectedLines()
        let sel = host.pageSelection
        let unico = renglones.count == 1
        let columna = sel.location - start(of: renglones.lowerBound)
        let prefijoAntes = PageText.parts(raw[renglones.lowerBound]).prefix
        let estilosAntes = Dictionary(uniqueKeysWithValues: renglones.map { (ids[$0], styleById[ids[$0]]) })

        // Con varios renglones, si todos ya son lo pedido se quita; si no, se pone.
        let todosYa: Bool = renglones.allSatisfy { i in
            let p = PageText.parts(raw[i])
            switch comando {
            case .check:           return p.isTask
            case .style(.bullet):  return p.marker == PageText.bullet
            case .style(.dash):    return p.marker == PageText.dash
            default:               return false
            }
        }
        var soloEstilo: [Int] = []
        for i in renglones.reversed() {
            let p = PageText.parts(raw[i])
            let inicio = start(of: i)
            let id = ids[i]
            var nuevo: String?
            switch comando {
            case .check:
                nuevo = todosYa ? "" : PageText.prefix(indent: p.indent, marker: p.marker == PageText.done ? PageText.done : PageText.open)
                styleById[id] = .body
            case .style(.bullet):
                nuevo = todosYa ? "" : PageText.prefix(indent: p.indent, marker: PageText.bullet)
                styleById[id] = .body
            case .style(.dash):
                nuevo = todosYa ? "" : PageText.prefix(indent: p.indent, marker: PageText.dash)
                styleById[id] = .body
            case .style(let estilo):
                styleById[id] = estilo
                nuevo = p.prefix > 0 ? "" : nil
            default:
                return
            }
            if let nuevo, nuevo != (raw[i] as NSString).substring(to: p.prefix) {
                replace(NSRange(location: inicio, length: p.prefix), with: nuevo, caret: inicio)
            } else {
                soloEstilo.append(i)
            }
        }
        if !soloEstilo.isEmpty {
            restyle(soloEstilo)
            markDirty()
            // Un cambio de estilo no toca el texto: se anota aparte para ⌘Z.
            host.pageUndo?.registerUndo(withTarget: self) { core in
                for (id, estilo) in estilosAntes { core.styleById[id] = estilo }
                core.restyle(core.raw.indices)
                core.markDirty()
                core.refreshTyping()
                core.host?.pageRedraw()
            }
        }
        adjustingSelection = true
        if unico {
            let i = renglones.lowerBound
            let ahora = PageText.parts(raw[i]).prefix
            let destino = start(of: i) + max(ahora, columna + ahora - prefijoAntes)
            host.pageSelection = NSRange(location: min(destino, start(of: i) + (raw[i] as NSString).length), length: sel.length == 0 ? 0 : 0)
        } else {
            let a = start(of: renglones.lowerBound)
            let b = range(of: renglones.upperBound)
            host.pageSelection = NSRange(location: a, length: b.location + b.length - a)
        }
        adjustingSelection = false
        lastCaret = host.pageSelection.location
        refreshTyping()
        host.pageRedraw()
    }

    /// ⇧⌘L, como en Notas: pone o quita la casilla del renglón.
    func toggleCheckbox() { setLine(.check) }

    /// Negrita, cursiva o subrayado: sobre lo seleccionado, o para lo próximo.
    func toggleMark(_ flag: Int) {
        guard let host, let l = currentLine() else { return }
        let sel = host.pageSelection
        guard sel.length > 0 else {
            pendingMarks = marksAtCaret(sel, l) ^ flag
            refreshTyping()
            return
        }
        let storage = host.pageStorage
        var todos = true
        var antes: [(NSRange, Int)] = []
        storage.enumerateAttribute(PageStyle.marks, in: sel) { valor, tramo, _ in
            let f = (valor as? NSNumber)?.intValue ?? 0
            antes.append((tramo, f))
            // Los saltos de línea no cuentan para decidir.
            let texto = (storage.string as NSString).substring(with: tramo)
            if f & flag == 0, texto.contains(where: { !$0.isNewline }) { todos = false }
        }
        applyMarks(antes.map { ($0.0, todos ? $0.1 & ~flag : $0.1 | flag) }, undo: antes)
    }

    private func applyMarks(_ tramos: [(NSRange, Int)], undo antes: [(NSRange, Int)]) {
        guard let host else { return }
        let storage = host.pageStorage
        loading = true
        storage.beginEditing()
        for (tramo, f) in tramos where tramo.location + tramo.length <= storage.length {
            if f & 7 == 0 { storage.removeAttribute(PageStyle.marks, range: tramo) }
            else { storage.addAttribute(PageStyle.marks, value: NSNumber(value: f), range: tramo) }
        }
        storage.endEditing()
        loading = false
        if let primero = tramos.first, let ultimo = tramos.last {
            restyle(lineIndex(at: primero.0.location)...lineIndex(at: ultimo.0.location + ultimo.0.length))
        }
        host.pageUndo?.registerUndo(withTarget: self) { core in core.applyMarks(antes, undo: tramos) }
        pendingMarks = nil
        refreshTyping()
        markDirty()
        host.pageRedraw()
    }

    /// ⌃⌘↑ y ⌃⌘↓: el renglón cambia de lugar con el de al lado.
    func moveLine(by paso: Int) {
        guard let host, let l = currentLine() else { return }
        let j = l.i + paso
        guard raw.indices.contains(j) else { return }
        let a = min(l.i, j), b = max(l.i, j)
        let ra = range(of: a), rb = range(of: b)
        let storage = host.pageStorage
        let arriba = storage.attributedSubstring(from: ra)
        let abajo = storage.attributedSubstring(from: rb)
        let junto = NSMutableAttributedString(attributedString: abajo)
        junto.append(NSAttributedString(string: "\n", attributes: typingAttributes()))
        junto.append(arriba)
        var nuevos = ids
        nuevos.swapAt(a, b)
        forcedIds = nuevos
        let columna = host.pageSelection.location - l.range.location
        let total = NSRange(location: ra.location, length: rb.location + rb.length - ra.location)
        // El renglón movido queda arriba si subió, abajo si bajó.
        let destino = paso < 0 ? ra.location + columna : ra.location + rb.length + 1 + columna
        host.pageReplace(total, with: junto, caret: destino)
    }

    func perform(_ comando: PageCommand) {
        switch comando {
        case .check, .style: setLine(comando)
        case .mark(let f):   toggleMark(f)
        case .indent:        _ = insertTab(back: false)
        case .outdent:       _ = insertTab(back: true)
        case .moveUp:        moveLine(by: -1)
        case .moveDown:      moveLine(by: 1)
        }
    }

    /// Marca o desmarca la casilla cuyo carácter está en `index`.
    func toggleDone(at index: Int) {
        guard let host, index < string.length else { return }
        let actual = Character(string.substring(with: NSRange(location: index, length: 1)))
        guard PageText.isCheck(actual) else { return }
        let hecha = actual == PageText.open
        let sel = host.pageSelection
        adjustingSelection = true
        replace(NSRange(location: index, length: 1), with: String(hecha ? PageText.done : PageText.open), caret: sel.location)
        adjustingSelection = false
        onCheck(hecha)
        flush()
    }

    /// El carácter de casilla que hay bajo un punto (en coordenadas del
    /// contenedor), si lo hay.
    func checkIndex(at point: CGPoint, layout: PageLayoutManager, container: NSTextContainer) -> Int? {
        guard string.length > 0, !raw.isEmpty else { return nil }
        let g = layout.glyphIndex(for: point, in: container)
        let c = layout.characterIndexForGlyph(at: g)
        let i = lineIndex(at: c)
        let p = PageText.parts(raw[i])
        guard p.isTask else { return nil }
        let marca = start(of: i) + p.indent
        let r = layout.checkRect(forCharacterAt: marca).insetBy(dx: -7, dy: -6)
        return r.contains(point) ? marca : nil
    }

    /// El cursor no se queda antes de la casilla: salta al texto, o al
    /// renglón de arriba si venías retrocediendo.
    func selectionChanged() {
        guard !loading, let host else { return }
        guard !adjustingSelection else { return }
        pendingMarks = nil
        let sel = host.pageSelection
        defer { lastCaret = host.pageSelection.location; refreshTyping() }
        guard sel.length == 0, let l = currentLine(), l.parts.prefix > 0 else { return }
        let inicioTexto = l.range.location + l.parts.prefix
        guard sel.location < inicioTexto else { return }
        adjustingSelection = true
        if lastCaret == inicioTexto && l.range.location > 0 {
            host.pageSelection = NSRange(location: l.range.location - 1, length: 0)
        } else {
            host.pageSelection = NSRange(location: inicioTexto, length: 0)
        }
        adjustingSelection = false
    }

    /// Lo pegado, convertido a renglones de la página.
    func pasteText(_ pasted: String) -> String {
        guard let l = currentLine() else { return pasted }
        return PageText.importing(pasted, intoTask: l.parts.isTask, atBlankLine: raw[l.i].isEmpty)
    }

    /// ⌘N o el + del teléfono: una casilla nueva al final, con el cursor.
    func writeAtEnd() {
        guard let host else { return }
        let fin = string.length
        let p = PageText.parts(raw.last ?? "")
        if p.isTask, p.isBlank {
            host.pageSelection = NSRange(location: fin, length: 0)
        } else {
            host.pageSelection = NSRange(location: fin, length: 0)
            replace(NSRange(location: fin, length: 0), with: "\n\(PageText.open) ")
        }
    }
}
