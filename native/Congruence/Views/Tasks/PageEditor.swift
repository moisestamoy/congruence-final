import SwiftUI
#if os(macOS)
import AppKit
typealias PlatformFont = NSFont
typealias PageEditActions = NSTextStorageEditActions
#else
import UIKit
typealias PlatformFont = UIFont
typealias PageEditActions = NSTextStorage.EditActions
#endif

/// La pestaña Tareas como una sola página de texto, igual que una nota:
/// escribes, Enter, y sigue la casilla de abajo. Un renglón sin casilla es un
/// título (una fecha, un negocio). Lo marcado se queda donde estaba.
///
/// Es un editor de texto del sistema, no una fila de campos: el cursor, la
/// selección entre renglones, cortar, pegar y deshacer son los de siempre.
struct TaskPage: View {
    var writeToken = 0
    var onEdit: (TodoTask) -> Void = { _ in }

    @Environment(TaskStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isCompact) private var isCompact

    var body: some View {
        PageEditor(lines: store.pageLines(), writeToken: writeToken, scheme: scheme, compact: isCompact,
                   onChange: { lines, known in store.applyPage(lines, known: known) },
                   onCheck: { hecha in
                       if hecha { SoundEffects.shared.play(.pop, enabled: store.document.soundEnabled) }
                   },
                   onDetail: { id in
                       if let t = store.document.tasks.first(where: { $0.id == id }) { onEdit(t) }
                   })
            .onAppear { store.seedPageIfNeeded() }
    }
}

// MARK: - Estilo

enum PageStyle {
    /// Marca el carácter de la casilla: 0 abierta, 1 hecha.
    static let check = NSAttributedString.Key("congruence.page.check")

    #if os(macOS)
    static let bodySize: CGFloat = 15
    static let titleSize: CGFloat = 18
    #else
    static let bodySize: CGFloat = 17
    static let titleSize: CGFloat = 20
    #endif
    static let checkSize: CGFloat = bodySize + 3
    static let checkGap: CGFloat = 9

    static var bodyFont: PlatformFont { .systemFont(ofSize: bodySize) }
    static var titleFont: PlatformFont { .systemFont(ofSize: titleSize, weight: .bold) }

    static var textColor: PlatformColor { PlatformColor(Palette.text) }
    static var doneColor: PlatformColor { PlatformColor(Palette.textFaint) }
    static var faintColor: PlatformColor { PlatformColor(Palette.textFaint) }
    static var accentColor: PlatformColor { PlatformColor(Palette.accent) }
    static var onAccentColor: PlatformColor { PlatformColor(Palette.onAccent) }

    /// El ancho que ocupa la casilla con su aire: de ahí cuelga el texto
    /// cuando un renglón dobla.
    static let indent: CGFloat = {
        let attrs: [NSAttributedString.Key: Any] = [.font: PlatformFont.systemFont(ofSize: bodySize)]
        let marca = (String(PageText.open) as NSString).size(withAttributes: attrs).width
        let espacio = (" " as NSString).size(withAttributes: attrs).width
        return ceil(marca + markerKern + espacio)
    }()

    /// Aire extra después del carácter de la casilla, para que el círculo
    /// dibujado encima (más grande que la letra) no pise el texto.
    static let markerKern: CGFloat = checkSize + checkGap - 14

    static func attributes(for kind: PageLine.Kind, blank: Bool) -> [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 2
        switch kind {
        case .task(let hecha):
            p.headIndent = indent
            p.paragraphSpacing = 6
            return [.font: bodyFont, .foregroundColor: hecha ? doneColor : textColor, .paragraphStyle: p]
        case .title:
            if blank {
                p.paragraphSpacing = 2
                return [.font: bodyFont, .foregroundColor: textColor, .paragraphStyle: p]
            }
            p.paragraphSpacingBefore = 16
            p.paragraphSpacing = 8
            return [.font: titleFont, .foregroundColor: textColor, .paragraphStyle: p]
        }
    }

    /// Da forma a los párrafos que tocan `range`.
    static func apply(to storage: NSTextStorage, range: NSRange) {
        let ns = storage.string as NSString
        guard ns.length > 0 else { return }
        let seguro = NSRange(location: min(range.location, ns.length), length: min(range.length, ns.length - min(range.location, ns.length)))
        let parrafos = ns.paragraphRange(for: seguro)
        ns.enumerateSubstrings(in: parrafos, options: [.byParagraphs, .substringNotRequired]) { _, sub, enclosing, _ in
            let raw = ns.substring(with: sub)
            let (kind, texto) = PageText.parse(raw)
            storage.setAttributes(attributes(for: kind, blank: texto.isEmpty), range: enclosing)
            if case .task(let hecha) = kind {
                storage.addAttributes([.foregroundColor: PlatformColor.clear,
                                       .font: bodyFont,
                                       .kern: markerKern,
                                       check: NSNumber(value: hecha)],
                                      range: NSRange(location: sub.location, length: 1))
                if PageText.prefixLength(raw) == 2 {
                    storage.addAttribute(.font, value: bodyFont, range: NSRange(location: sub.location + 1, length: 1))
                }
            }
        }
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

// MARK: - Lo común a Mac y iPhone

/// Lo que el núcleo necesita del editor de cada plataforma.
protocol PageTextHost: AnyObject {
    var pageStorage: NSTextStorage { get }
    var pageSelection: NSRange { get set }
    /// Reemplaza texto como si lo hubieras tecleado: se puede deshacer.
    func pageReplace(_ range: NSRange, with text: String)
    func pageRedraw()
}

final class PageCore: NSObject, NSTextStorageDelegate {
    weak var host: PageTextHost?
    var onChange: ([PageLine], Set<String>) -> Void = { _, _ in }
    var onCheck: (Bool) -> Void = { _ in }
    var onDetail: (String) -> Void = { _ in }

    private(set) var raw: [String] = []
    private(set) var ids: [String] = []
    /// Las líneas que el almacén conocía la última vez que nos pusimos de acuerdo.
    private var known = Set<String>()
    private var pending: DispatchWorkItem?
    /// Líneas borradas en esta sesión, por su texto: para reconocerlas si vuelven.
    private var removed: [String: [String]] = [:]
    private var loading = false
    private var lastCaret = 0
    private var adjustingSelection = false
    var lastToken = 0

    var hasPending: Bool { pending != nil }

    private var string: NSString { (host?.pageStorage.string ?? "") as NSString }

    private static func split(_ s: String) -> [String] { s.components(separatedBy: "\n") }

    var lines: [PageLine] { PageText.lines(raw: raw, ids: ids) }

    /// Sin nada escrito: sólo la casilla vacía del principio.
    var isEmpty: Bool { raw.count <= 1 && PageText.parse(raw.first ?? "").text.isEmpty }

    // MARK: Del almacén a la página

    /// Lo que hay guardado. Si es lo mismo que ya se ve, no se toca nada; si
    /// cambió por fuera (la nube, otra vista), la página se vuelve a armar
    /// con el cursor en la misma línea.
    func sync(from stored: [PageLine]) {
        guard let host else { return }
        if hasPending { return }
        let stored = PageText.settled(stored)
        if !raw.isEmpty && PageText.settled(lines) == stored { known = Set(stored.map(\.id)); return }

        // Dónde estaba el cursor: en qué línea y a cuántos caracteres.
        let caret = host.pageSelection.location
        var linea: String?
        var columna = 0
        var cuenta = 0
        for (i, r) in raw.enumerated() {
            let largo = (r as NSString).length
            if caret <= cuenta + largo { linea = ids[i]; columna = caret - cuenta; break }
            cuenta += largo + 1
        }

        var nuevas = stored
        // Las casillas que estabas por escribir siguen ahí.
        if let linea, let i = ids.firstIndex(of: linea), lines[i].isBlankTask,
           !nuevas.contains(where: { $0.id == linea }) {
            let antes = i > 0 ? ids[i - 1] : nil
            let lugar = antes.flatMap { a in nuevas.firstIndex { $0.id == a } }.map { $0 + 1 } ?? nuevas.count
            nuevas.insert(lines[i], at: min(lugar, nuevas.count))
        }
        if nuevas.isEmpty { nuevas = [PageLine(id: UUID().uuidString, kind: .task(done: false), text: "")] }

        loading = true
        let texto = PageText.text(nuevas)
        let storage = host.pageStorage
        storage.beginEditing()
        storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: texto)
        storage.endEditing()
        raw = Self.split(texto)
        ids = nuevas.map(\.id)
        known = Set(stored.map(\.id))
        loading = false

        var destino = (texto as NSString).length
        if let linea, let i = ids.firstIndex(of: linea) {
            let inicio = raw[..<i].reduce(0) { $0 + ($1 as NSString).length + 1 }
            destino = inicio + min(columna, (raw[i] as NSString).length)
        } else if linea != nil {
            destino = min(caret, (texto as NSString).length)
        }
        adjustingSelection = true
        host.pageSelection = NSRange(location: destino, length: 0)
        adjustingSelection = false
        lastCaret = destino
        host.pageRedraw()
    }

    /// Recolorea todo: cambió el tema.
    func restyle() {
        guard let storage = host?.pageStorage, storage.length > 0 else { return }
        loading = true
        storage.beginEditing()
        PageStyle.apply(to: storage, range: NSRange(location: 0, length: storage.length))
        storage.endEditing()
        loading = false
        host?.pageRedraw()
    }

    // MARK: De la página al almacén

    func textStorage(_ textStorage: NSTextStorage, willProcessEditing editedMask: PageEditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        PageStyle.apply(to: textStorage, range: editedRange)
    }

    /// Algo se escribió, borró o pegó.
    func textChanged() {
        guard !loading, let host else { return }
        // Sin nada, la página vuelve a ofrecer su primera casilla.
        if host.pageStorage.length == 0 {
            host.pageReplace(NSRange(location: 0, length: 0), with: "\(PageText.open) ")
            return
        }
        let nuevas = Self.split(host.pageStorage.string)
        var nuevosIds = PageText.carry(old: raw, ids: ids, new: nuevas)
        // Una línea que se fue y vuelve igual (⌘Z) es la misma línea.
        let antes = Set(ids)
        var ahora = Set(nuevosIds)
        for i in nuevosIds.indices where !antes.contains(nuevosIds[i]) {
            let texto = PageText.parse(nuevas[i]).text
            guard !texto.isEmpty, var pila = removed[texto] else { continue }
            while let id = pila.popLast() {
                if !ahora.contains(id) { ahora.remove(nuevosIds[i]); nuevosIds[i] = id; ahora.insert(id); break }
            }
            removed[texto] = pila.isEmpty ? nil : pila
        }
        for (id, r) in zip(ids, raw) where !ahora.contains(id) {
            let texto = PageText.parse(r).text
            if !texto.isEmpty { removed[texto, default: []].append(id) }
        }
        if removed.count > 500 { removed.removeAll() }
        ids = nuevosIds
        raw = nuevas
        pending?.cancel()
        let trabajo = DispatchWorkItem { [weak self] in self?.flush() }
        pending = trabajo
        // Guardar espera a una pausa: cada tecla no reescribe las tareas.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: trabajo)
    }

    /// Guarda ya lo que esté esperando.
    func flush() {
        guard pending != nil else { return }
        pending?.cancel()
        pending = nil
        let actuales = lines
        let antes = known
        known = Set(PageText.settled(actuales).map(\.id))
        onChange(actuales, antes)
    }

    // MARK: Renglones

    private func lineRange(at location: Int) -> NSRange {
        let s = string
        let p = s.paragraphRange(for: NSRange(location: min(location, s.length), length: 0))
        var largo = p.length
        if largo > 0, s.character(at: p.location + largo - 1) == 10 { largo -= 1 }
        return NSRange(location: p.location, length: largo)
    }

    private func line(at location: Int) -> (range: NSRange, raw: String) {
        let r = lineRange(at: location)
        return (r, string.substring(with: r))
    }

    func attributes(at location: Int) -> [NSAttributedString.Key: Any] {
        let l = line(at: location)
        let (kind, texto) = PageText.parse(l.raw)
        return PageStyle.attributes(for: kind, blank: texto.isEmpty)
    }

    /// El id de la tarea del renglón, si es una casilla.
    func taskId(at location: Int) -> String? {
        let s = string
        var i = 0
        var cuenta = 0
        for (n, r) in raw.enumerated() {
            let largo = (r as NSString).length
            if location <= cuenta + largo { i = n; break }
            cuenta += largo + 1
            i = n
        }
        _ = s
        guard raw.indices.contains(i), ids.indices.contains(i) else { return nil }
        let l = PageText.parse(raw[i])
        if case .task = l.kind, !l.text.trimmingCharacters(in: .whitespaces).isEmpty { return ids[i] }
        return nil
    }

    // MARK: Teclas

    /// Enter. Devuelve si ya se encargó.
    func insertNewline() -> Bool {
        guard let host else { return false }
        let sel = host.pageSelection
        let l = line(at: sel.location)
        let (kind, texto) = PageText.parse(l.raw)
        let marca = "\(PageText.open) "
        switch kind {
        case .task:
            if texto.trimmingCharacters(in: .whitespaces).isEmpty && sel.length == 0 {
                // Enter en una casilla vacía la quita: sales de la lista.
                host.pageReplace(l.range, with: "")
                return true
            }
            let desde = max(sel.location, l.range.location + PageText.prefixLength(l.raw))
            let hasta = max(sel.location + sel.length, desde)
            host.pageReplace(NSRange(location: desde, length: hasta - desde), with: "\n" + marca)
            return true
        case .title:
            // Después de un título viene una casilla: es para lo que sirve.
            let alFinal = sel.length == 0 && sel.location == l.range.location + l.range.length
            guard alFinal, !texto.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
            host.pageReplace(sel, with: "\n" + marca)
            return true
        }
    }

    /// Borrar hacia atrás justo después de la casilla la quita.
    func deleteBackward() -> Bool {
        guard let host else { return false }
        let sel = host.pageSelection
        guard sel.length == 0 else { return false }
        let l = line(at: sel.location)
        let prefijo = PageText.prefixLength(l.raw)
        guard prefijo > 0, sel.location <= l.range.location + prefijo else { return false }
        host.pageReplace(NSRange(location: l.range.location, length: sel.location - l.range.location), with: "")
        return true
    }

    /// Un espacio después de "-", "*" o "[]" al principio convierte el renglón
    /// en casilla.
    func insertSpace() -> Bool {
        guard let host else { return false }
        let sel = host.pageSelection
        guard sel.length == 0 else { return false }
        let l = line(at: sel.location)
        let antes = string.substring(with: NSRange(location: l.range.location, length: sel.location - l.range.location))
        guard ["-", "*", "[]", "[ ]"].contains(antes) else { return false }
        host.pageReplace(NSRange(location: l.range.location, length: sel.location - l.range.location),
                         with: "\(PageText.open) ")
        return true
    }

    /// ⇧⌘L, como en Notas: pone o quita la casilla del renglón.
    func toggleCheckbox() {
        guard let host else { return }
        let l = line(at: host.pageSelection.location)
        let prefijo = PageText.prefixLength(l.raw)
        if prefijo > 0 {
            host.pageReplace(NSRange(location: l.range.location, length: prefijo), with: "")
        } else {
            host.pageReplace(NSRange(location: l.range.location, length: 0), with: "\(PageText.open) ")
        }
    }

    /// Marca o desmarca la casilla cuyo carácter está en `index`.
    func toggleDone(at index: Int) {
        guard let host, index < string.length else { return }
        let actual = Character(string.substring(with: NSRange(location: index, length: 1)))
        guard PageText.isMarker(actual) else { return }
        let hecha = actual == PageText.open
        let sel = host.pageSelection
        host.pageReplace(NSRange(location: index, length: 1), with: String(hecha ? PageText.done : PageText.open))
        adjustingSelection = true
        host.pageSelection = sel
        adjustingSelection = false
        onCheck(hecha)
        flush()
    }

    /// El carácter de casilla que hay bajo un punto (en coordenadas del
    /// contenedor), si lo hay.
    func checkIndex(at point: CGPoint, layout: PageLayoutManager, container: NSTextContainer) -> Int? {
        guard string.length > 0 else { return nil }
        let g = layout.glyphIndex(for: point, in: container)
        let c = layout.characterIndexForGlyph(at: g)
        let l = line(at: c)
        guard PageText.prefixLength(l.raw) > 0 else { return nil }
        let r = layout.checkRect(forCharacterAt: l.range.location).insetBy(dx: -7, dy: -6)
        return r.contains(point) ? l.range.location : nil
    }

    /// El cursor no se queda antes de la casilla: salta al texto, o al
    /// renglón de arriba si venías retrocediendo.
    func selectionChanged() {
        guard !adjustingSelection, !loading, let host else { return }
        let sel = host.pageSelection
        defer { lastCaret = host.pageSelection.location }
        guard sel.length == 0 else { return }
        let l = line(at: sel.location)
        let prefijo = PageText.prefixLength(l.raw)
        guard prefijo > 0 else { return }
        let inicioTexto = l.range.location + prefijo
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
        guard let host else { return pasted }
        let sel = host.pageSelection
        let l = line(at: sel.location)
        let (kind, texto) = PageText.parse(l.raw)
        var dentro = false
        if case .task = kind { dentro = true }
        let enBlanco = texto.isEmpty && (!dentro || false) && l.raw.isEmpty
        return PageText.importing(pasted, intoTask: dentro, atBlankLine: enBlanco)
    }

    /// ⌘N o el + del teléfono: una casilla nueva al final, con el cursor.
    func writeAtEnd() {
        guard let host else { return }
        let fin = string.length
        let l = line(at: fin)
        let (kind, texto) = PageText.parse(l.raw)
        if case .task = kind, texto.isEmpty {
            host.pageSelection = NSRange(location: fin, length: 0)
        } else {
            host.pageReplace(NSRange(location: fin, length: 0), with: "\n\(PageText.open) ")
        }
    }
}

// MARK: - Mac

#if os(macOS)
final class PageTextView: NSTextView, PageTextHost {
    let core = PageCore()
    var compact = false
    private var placeholder = "Escribe una tarea y pulsa Enter"

    var pageStorage: NSTextStorage { textStorage! }
    var pageSelection: NSRange {
        get { selectedRange() }
        set { setSelectedRange(newValue) }
    }

    func pageReplace(_ range: NSRange, with text: String) {
        guard shouldChangeText(in: range, replacementString: text) else { return }
        textStorage?.replaceCharacters(in: range, with: text)
        didChangeText()
        setSelectedRange(NSRange(location: range.location + (text as NSString).length, length: 0))
        typingAttributes = core.attributes(at: selectedRange().location)
    }

    func pageRedraw() { needsDisplay = true }

    private var pageLayout: PageLayoutManager? { layoutManager as? PageLayoutManager }

    /// La columna de texto: 672 de ancho, centrada.
    private func fitInsets() {
        let ancho = enclosingScrollView?.contentSize.width ?? bounds.width
        let lado = max(28, floor((ancho - 672) / 2))
        let nuevo = NSSize(width: lado, height: 26)
        if textContainerInset != nuevo { textContainerInset = nuevo }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        fitInsets()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        fitInsets()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance { core.restyle() }
        insertionPointColor = PageStyle.accentColor
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let origen = textContainerOrigin
        if let layout = pageLayout, let container = textContainer,
           let i = core.checkIndex(at: CGPoint(x: p.x - origen.x, y: p.y - origen.y), layout: layout, container: container) {
            core.toggleDone(at: i)
            return
        }
        super.mouseDown(with: event)
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        if let s = string as? String, s == " ", core.insertSpace() { return }
        super.insertText(string, replacementRange: replacementRange)
    }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "l" {
            core.toggleCheckbox()
            return
        }
        super.keyDown(with: event)
    }

    override func paste(_ sender: Any?) {
        guard let s = NSPasteboard.general.string(forType: .string) else { return }
        insertText(core.pasteText(s), replacementRange: selectedRange())
    }

    override func copy(_ sender: Any?) {
        let sel = selectedRange()
        guard sel.length > 0 else { return }
        let texto = PageText.exporting((string as NSString).substring(with: sel))
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(texto, forType: .string)
    }

    override func cut(_ sender: Any?) {
        guard selectedRange().length > 0 else { return }
        copy(sender)
        insertText("", replacementRange: selectedRange())
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        let p = convert(event.locationInWindow, from: nil)
        let i = characterIndexForInsertion(at: p)
        if let id = core.taskId(at: i) {
            let item = NSMenuItem(title: "Detalle de la tarea…", action: #selector(openDetail(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = id
            menu.insertItem(item, at: 0)
            menu.insertItem(.separator(), at: 1)
        }
        return menu
    }

    @objc private func openDetail(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        core.flush()
        core.onDetail(id)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard core.isEmpty, PageText.isMarker(string.first) else { return }
        let origen = textContainerOrigin
        let attrs: [NSAttributedString.Key: Any] = [.font: PageStyle.bodyFont, .foregroundColor: PageStyle.faintColor]
        (placeholder as NSString).draw(at: CGPoint(x: origen.x + PageStyle.indent + (textContainer?.lineFragmentPadding ?? 0),
                                                   y: origen.y), withAttributes: attrs)
    }

    override func resignFirstResponder() -> Bool {
        core.flush()
        return super.resignFirstResponder()
    }
}

struct PageEditor: NSViewRepresentable {
    let lines: [PageLine]
    let writeToken: Int
    let scheme: ColorScheme
    let compact: Bool
    let onChange: ([PageLine], Set<String>) -> Void
    let onCheck: (Bool) -> Void
    let onDetail: (String) -> Void

    final class Coordinator: NSObject, NSTextViewDelegate {
        weak var view: PageTextView?
        var observers: [NSObjectProtocol] = []

        func textDidChange(_ notification: Notification) {
            view?.core.textChanged()
            view?.needsDisplay = true
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view else { return }
            view.core.selectionChanged()
            view.typingAttributes = view.core.attributes(at: view.selectedRange().location)
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard let view else { return false }
            if selector == #selector(NSResponder.insertNewline(_:)) { return view.core.insertNewline() }
            if selector == #selector(NSResponder.deleteBackward(_:)) { return view.core.deleteBackward() }
            return false
        }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let storage = NSTextStorage()
        let layout = PageLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)

        let view = PageTextView(frame: .zero, textContainer: container)
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = true
        view.isContinuousSpellCheckingEnabled = false
        view.insertionPointColor = PageStyle.accentColor
        view.textContainerInset = NSSize(width: 28, height: 26)
        view.delegate = context.coordinator
        view.core.host = view
        storage.delegate = view.core
        context.coordinator.view = view

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.documentView = view

        // Lo escrito no se pierde si la app pasa a segundo plano o se cierra
        // antes de la pausa.
        let core = view.core
        for nombre in [NSApplication.willResignActiveNotification, NSApplication.willTerminateNotification] {
            context.coordinator.observers.append(
                NotificationCenter.default.addObserver(forName: nombre, object: nil, queue: .main) { _ in core.flush() })
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? PageTextView else { return }
        let core = view.core
        core.onChange = onChange
        core.onCheck = onCheck
        core.onDetail = onDetail
        core.sync(from: lines)
        view.typingAttributes = core.attributes(at: view.selectedRange().location)
        if writeToken != core.lastToken {
            core.lastToken = writeToken
            view.window?.makeFirstResponder(view)
            core.writeAtEnd()
            view.scrollRangeToVisible(view.selectedRange())
        }
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        (scroll.documentView as? PageTextView)?.core.flush()
    }
}

// MARK: - iPhone

#else
/// Deja pasar el toque sólo si cae en una casilla, y convive con los gestos
/// de texto del sistema.
private final class CheckTapGate: NSObject, UIGestureRecognizerDelegate {
    var hits: (CGPoint) -> Bool = { _ in false }
    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        hits(g.location(in: g.view))
    }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        hits(touch.location(in: g.view))
    }
}

final class PageTextView: UITextView, PageTextHost {
    private let gate = CheckTapGate()
    private var checkTouchedAt = Date.distantPast

    /// Marcar una casilla no abre el teclado.
    override var canBecomeFirstResponder: Bool {
        if !isFirstResponder, Date().timeIntervalSince(checkTouchedAt) < 0.4 { return false }
        return super.canBecomeFirstResponder
    }
    let core = PageCore()
    private let placeholder = UILabel()

    var pageStorage: NSTextStorage { textStorage }
    var pageSelection: NSRange {
        get { selectedRange }
        set { selectedRange = newValue }
    }

    func pageReplace(_ range: NSRange, with text: String) {
        if let desde = position(from: beginningOfDocument, offset: range.location),
           let hasta = position(from: desde, offset: range.length),
           let tramo = textRange(from: desde, to: hasta) {
            replace(tramo, withText: text)
        } else {
            textStorage.replaceCharacters(in: range, with: text)
        }
        selectedRange = NSRange(location: range.location + (text as NSString).length, length: 0)
        typingAttributes = core.attributes(at: selectedRange.location)
        core.textChanged()
        refreshPlaceholder()
    }

    func pageRedraw() { setNeedsDisplay(); refreshPlaceholder() }

    func setUp() {
        placeholder.text = "Escribe una tarea y pulsa Enter"
        placeholder.font = PageStyle.bodyFont
        placeholder.textColor = PageStyle.faintColor
        placeholder.isUserInteractionEnabled = false
        addSubview(placeholder)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        gate.hits = { [weak self] p in
            guard let self, self.checkIndex(at: p) != nil else { return false }
            self.checkTouchedAt = Date()
            return true
        }
        tap.delegate = gate
        tap.cancelsTouchesInView = true
        addGestureRecognizer(tap)
    }

    func refreshPlaceholder() {
        placeholder.isHidden = !core.isEmpty
        placeholder.sizeToFit()
        placeholder.frame.origin = CGPoint(x: textContainerInset.left + textContainer.lineFragmentPadding + PageStyle.indent,
                                           y: textContainerInset.top)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let lado = max(18, floor((bounds.width - 672) / 2))
        let nuevo = UIEdgeInsets(top: 22, left: lado, bottom: 140, right: lado)
        if textContainerInset != nuevo { textContainerInset = nuevo }
        refreshPlaceholder()
    }

    private func checkIndex(at p: CGPoint) -> Int? {
        guard let layout = layoutManager as? PageLayoutManager else { return nil }
        return core.checkIndex(at: CGPoint(x: p.x - textContainerInset.left, y: p.y - textContainerInset.top),
                               layout: layout, container: textContainer)
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        if let i = checkIndex(at: g.location(in: self)) { core.toggleDone(at: i) }
    }

    override func paste(_ sender: Any?) {
        guard let s = UIPasteboard.general.string else { return }
        insertText(core.pasteText(s))
    }

    override func copy(_ sender: Any?) {
        guard selectedRange.length > 0 else { return }
        UIPasteboard.general.string = PageText.exporting((text as NSString).substring(with: selectedRange))
    }

    override func cut(_ sender: Any?) {
        guard selectedRange.length > 0 else { return }
        copy(sender)
        insertText("")
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if previous?.userInterfaceStyle != traitCollection.userInterfaceStyle { core.restyle() }
    }
}

struct PageEditor: UIViewRepresentable {
    let lines: [PageLine]
    let writeToken: Int
    let scheme: ColorScheme
    let compact: Bool
    let onChange: ([PageLine], Set<String>) -> Void
    let onCheck: (Bool) -> Void
    let onDetail: (String) -> Void

    final class Coordinator: NSObject, UITextViewDelegate {
        weak var view: PageTextView?
        var observers: [NSObjectProtocol] = []

        func textViewDidChange(_ textView: UITextView) {
            view?.core.textChanged()
            view?.refreshPlaceholder()
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard let view else { return }
            view.core.selectionChanged()
            view.typingAttributes = view.core.attributes(at: view.selectedRange.location)
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            guard let view else { return true }
            if text == "\n" { return !view.core.insertNewline() }
            if text == " " { return !view.core.insertSpace() }
            if text.isEmpty, range.length == 1, view.selectedRange.length == 0 { return !view.core.deleteBackward() }
            return true
        }

        func textViewDidEndEditing(_ textView: UITextView) { view?.core.flush() }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PageTextView {
        let storage = NSTextStorage()
        let layout = PageLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)

        let view = PageTextView(frame: .zero, textContainer: container)
        view.backgroundColor = .clear
        view.alwaysBounceVertical = true
        view.keyboardDismissMode = .interactive
        view.tintColor = PageStyle.accentColor
        view.smartDashesType = .no
        view.smartQuotesType = .no
        view.delegate = context.coordinator
        view.core.host = view
        storage.delegate = view.core
        view.setUp()
        context.coordinator.view = view

        let core = view.core
        context.coordinator.observers.append(
            NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification,
                                                   object: nil, queue: .main) { _ in core.flush() })
        return view
    }

    func updateUIView(_ view: PageTextView, context: Context) {
        let core = view.core
        core.onChange = onChange
        core.onCheck = onCheck
        core.onDetail = onDetail
        core.sync(from: lines)
        view.typingAttributes = core.attributes(at: view.selectedRange.location)
        if writeToken != core.lastToken {
            core.lastToken = writeToken
            view.becomeFirstResponder()
            core.writeAtEnd()
            view.scrollRangeToVisible(view.selectedRange)
        }
    }

    static func dismantleUIView(_ view: PageTextView, coordinator: Coordinator) {
        view.core.flush()
    }
}
#endif
