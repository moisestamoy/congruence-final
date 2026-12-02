import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Lo que une la barra con la página: la barra manda órdenes y la página
/// cuenta qué hay bajo el cursor.
@Observable
final class PageCommands {
    var state = PageState()
    @ObservationIgnored var run: (PageCommand) -> Void = { _ in }
}

/// La pestaña Tareas como una sola página de texto, igual que una nota:
/// escribes, Enter, y sigue lo que venías escribiendo. Casillas, títulos,
/// listas y negrita, como en Notas. Lo marcado se queda donde estaba.
///
/// Es un editor de texto del sistema, no una fila de campos: el cursor, la
/// selección entre renglones, cortar, pegar y deshacer son los de siempre.
struct TaskPage: View {
    var writeToken = 0
    var commands: PageCommands
    var onEdit: (TodoTask) -> Void = { _ in }

    @Environment(TaskStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isCompact) private var isCompact

    var body: some View {
        PageEditor(lines: store.pageLines(), writeToken: writeToken, scheme: scheme, compact: isCompact,
                   commands: commands,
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

private func adoptPalette() {
    PageStyle.textColor = PlatformColor(Palette.text)
    PageStyle.doneColor = PlatformColor(Palette.textFaint)
    PageStyle.faintColor = PlatformColor(Palette.textFaint)
    PageStyle.accentColor = PlatformColor(Palette.accent)
    PageStyle.onAccentColor = PlatformColor(Palette.onAccent)
}

// MARK: - La barra (Mac)

/// Casilla, estilo de renglón y negrita/cursiva/subrayado. Va en la cabecera
/// de Tareas; en el iPhone la misma barra vive encima del teclado.
struct PageToolbar: View {
    var commands: PageCommands

    var body: some View {
        HStack(spacing: 2) {
            tool("checklist", "Casilla (⇧⌘L)", on: commands.state.isTask) { commands.run(.check) }
            Menu {
                ForEach([PageLineStyle.title, .heading, .body], id: \.self) { s in
                    Button(s.label) { commands.run(.style(s)) }
                }
                Divider()
                Button(PageLineStyle.bullet.label) { commands.run(.style(.bullet)) }
                Button(PageLineStyle.dash.label) { commands.run(.style(.dash)) }
            } label: {
                Text("Aa")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.textMuted)
                    .frame(width: 28, height: 22)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            #if os(macOS)
            .menuIndicator(.hidden)
            #endif
            .fixedSize()
            .help("Título, encabezado, cuerpo o lista")
            .accessibilityLabel("Estilo del renglón")
            tool("bold", "Negrita (⌘B)", on: commands.state.marks & PageMark.bold != 0) { commands.run(.mark(PageMark.bold)) }
            tool("italic", "Cursiva (⌘I)", on: commands.state.marks & PageMark.italic != 0) { commands.run(.mark(PageMark.italic)) }
            tool("underline", "Subrayado (⌘U)", on: commands.state.marks & PageMark.underline != 0) { commands.run(.mark(PageMark.underline)) }
        }
    }

    private func tool(_ symbol: String, _ help: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(on ? Palette.accent : Palette.textMuted)
                .frame(width: 26, height: 22)
                .background(RoundedRectangle(cornerRadius: Radius.inner).fill(on ? Palette.accent.opacity(0.11) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - Mac

#if os(macOS)
final class PageTextView: NSTextView, PageTextHost {
    let core = PageCore()
    private var placeholder = "Escribe una tarea y pulsa Enter"

    var pageStorage: NSTextStorage { textStorage! }
    var pageSelection: NSRange {
        get { selectedRange() }
        set { setSelectedRange(newValue) }
    }
    var pageTyping: [NSAttributedString.Key: Any] {
        get { typingAttributes }
        set { typingAttributes = newValue }
    }
    var pageUndo: UndoManager? { undoManager }

    func pageReplace(_ range: NSRange, with text: NSAttributedString, caret: Int?) {
        guard shouldChangeText(in: range, replacementString: text.string) else { return }
        textStorage?.replaceCharacters(in: range, with: text)
        didChangeText()
        let fin = (string as NSString).length
        setSelectedRange(NSRange(location: min(caret ?? range.location + text.length, fin), length: 0))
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
        effectiveAppearance.performAsCurrentDrawingAppearance { core.restyleAll() }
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

    /// Los atajos de Notas.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let mods = event.modifierFlags.intersection([.command, .shift, .control, .option])
        let tecla = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if mods == .command {
            switch tecla {
            case "b": core.perform(.mark(PageMark.bold)); return true
            case "i": core.perform(.mark(PageMark.italic)); return true
            case "u": core.perform(.mark(PageMark.underline)); return true
            default: break
            }
        }
        if mods == [.command, .shift] {
            switch tecla {
            case "l": core.perform(.check); return true
            case "t": core.perform(.style(.title)); return true
            case "h": core.perform(.style(.heading)); return true
            case "b": core.perform(.style(.body)); return true
            default: break
            }
        }
        if mods == [.command, .control] {
            if event.keyCode == 126 { core.perform(.moveUp); return true }
            if event.keyCode == 125 { core.perform(.moveDown); return true }
        }
        return super.performKeyEquivalent(with: event)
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
        guard core.isEmpty, PageText.isCheck(string.first) else { return }
        let origen = textContainerOrigin
        let attrs: [NSAttributedString.Key: Any] = [.font: PageStyle.bodyFont, .foregroundColor: PageStyle.faintColor]
        (placeholder as NSString).draw(at: CGPoint(x: origen.x + PageStyle.checkIndent + (textContainer?.lineFragmentPadding ?? 0),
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
    let commands: PageCommands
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
            view?.core.selectionChanged()
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard let view else { return false }
            if selector == #selector(NSResponder.insertNewline(_:)) { return view.core.insertNewline() }
            if selector == #selector(NSResponder.deleteBackward(_:)) { return view.core.deleteBackward() }
            if selector == #selector(NSResponder.insertTab(_:)) { return view.core.insertTab(back: false) }
            if selector == #selector(NSResponder.insertBacktab(_:)) { return view.core.insertTab(back: true) }
            return false
        }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        adoptPalette()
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
        let commands = commands
        core.onChange = onChange
        core.onCheck = onCheck
        core.onDetail = onDetail
        core.onState = { estado in
            // Fuera del ciclo de dibujo: cambiar el estado ahora redibujaría a medias.
            DispatchQueue.main.async { if commands.state != estado { commands.state = estado } }
        }
        commands.run = { [weak view] comando in
            guard let view else { return }
            view.window?.makeFirstResponder(view)
            view.core.perform(comando)
        }
        core.sync(from: lines)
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
    var pageTyping: [NSAttributedString.Key: Any] {
        get { typingAttributes }
        set { typingAttributes = newValue }
    }
    var pageUndo: UndoManager? { undoManager }

    func pageReplace(_ range: NSRange, with text: NSAttributedString, caret: Int?) {
        textStorage.replaceCharacters(in: range, with: text)
        core.textChanged()
        let fin = (self.text as NSString).length
        selectedRange = NSRange(location: min(caret ?? range.location + text.length, fin), length: 0)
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
        inputAccessoryView = makeBar()
    }

    /// La barra encima del teclado: lo mismo que la de la Mac, más la sangría
    /// y un botón para bajar el teclado. Nueve botones repartidos a lo ancho.
    private func makeBar() -> UIView {
        let bar = UIInputView(frame: CGRect(x: 0, y: 0, width: 320, height: 46), inputViewStyle: .keyboard)
        bar.allowsSelfSizing = false
        func boton(_ symbol: String, _ label: String) -> UIButton {
            var config = UIButton.Configuration.plain()
            config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium))
            config.baseForegroundColor = PageStyle.textColor
            config.contentInsets = .zero
            let b = UIButton(configuration: config)
            b.accessibilityLabel = label
            return b
        }
        func item(_ symbol: String, _ label: String, _ comando: PageCommand) -> UIButton {
            let b = boton(symbol, label)
            b.addAction(UIAction { [weak self] _ in self?.core.perform(comando) }, for: .touchUpInside)
            return b
        }
        let aa = boton("textformat.size", "Estilo del renglón")
        aa.menu = UIMenu(children: [
            UIAction(title: PageLineStyle.title.label) { [weak self] _ in self?.core.perform(.style(.title)) },
            UIAction(title: PageLineStyle.heading.label) { [weak self] _ in self?.core.perform(.style(.heading)) },
            UIAction(title: PageLineStyle.body.label) { [weak self] _ in self?.core.perform(.style(.body)) },
            UIAction(title: PageLineStyle.bullet.label) { [weak self] _ in self?.core.perform(.style(.bullet)) },
            UIAction(title: PageLineStyle.dash.label) { [weak self] _ in self?.core.perform(.style(.dash)) }
        ])
        aa.showsMenuAsPrimaryAction = true
        let cerrar = boton("keyboard.chevron.compact.down", "Ocultar teclado")
        cerrar.addAction(UIAction { [weak self] _ in self?.resignFirstResponder() }, for: .touchUpInside)
        let fila = UIStackView(arrangedSubviews: [
            item("checklist", "Casilla", .check), aa,
            item("bold", "Negrita", .mark(PageMark.bold)),
            item("italic", "Cursiva", .mark(PageMark.italic)),
            item("underline", "Subrayado", .mark(PageMark.underline)),
            item("decrease.indent", "Menos sangría", .outdent),
            item("increase.indent", "Más sangría", .indent),
            cerrar
        ])
        fila.axis = .horizontal
        fila.distribution = .fillEqually
        fila.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(fila)
        NSLayoutConstraint.activate([
            fila.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 6),
            fila.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -6),
            fila.topAnchor.constraint(equalTo: bar.topAnchor),
            fila.bottomAnchor.constraint(equalTo: bar.bottomAnchor)
        ])
        return bar
    }

    func refreshPlaceholder() {
        placeholder.isHidden = !(core.isEmpty && PageText.isCheck(text.first))
        placeholder.sizeToFit()
        placeholder.frame.origin = CGPoint(x: textContainerInset.left + textContainer.lineFragmentPadding + PageStyle.checkIndent,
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

    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(input: "b", modifierFlags: .command, action: #selector(keyBold)),
         UIKeyCommand(input: "i", modifierFlags: .command, action: #selector(keyItalic)),
         UIKeyCommand(input: "u", modifierFlags: .command, action: #selector(keyUnderline)),
         UIKeyCommand(input: "l", modifierFlags: [.command, .shift], action: #selector(keyCheck))]
    }
    @objc private func keyBold() { core.perform(.mark(PageMark.bold)) }
    @objc private func keyItalic() { core.perform(.mark(PageMark.italic)) }
    @objc private func keyUnderline() { core.perform(.mark(PageMark.underline)) }
    @objc private func keyCheck() { core.perform(.check) }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if previous?.userInterfaceStyle != traitCollection.userInterfaceStyle { core.restyleAll() }
    }
}

struct PageEditor: UIViewRepresentable {
    let lines: [PageLine]
    let writeToken: Int
    let scheme: ColorScheme
    let compact: Bool
    let commands: PageCommands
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
            view?.core.selectionChanged()
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            guard let view else { return true }
            if text == "\n" { return !view.core.insertNewline() }
            if text == " " { return !view.core.insertSpace() }
            if text == "\t" { return !view.core.insertTab(back: false) }
            if text.isEmpty, range.length == 1, view.selectedRange.length == 0 { return !view.core.deleteBackward() }
            return true
        }

        func textViewDidEndEditing(_ textView: UITextView) { view?.core.flush() }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PageTextView {
        adoptPalette()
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
        let commands = commands
        core.onChange = onChange
        core.onCheck = onCheck
        core.onDetail = onDetail
        core.onState = { estado in
            DispatchQueue.main.async { if commands.state != estado { commands.state = estado } }
        }
        commands.run = { [weak view] comando in view?.core.perform(comando) }
        core.sync(from: lines)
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
