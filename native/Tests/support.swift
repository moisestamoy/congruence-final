// Lo mínimo de fuera de Models/ y Stores/ que esos archivos necesitan para compilar solos.

import AppKit
typealias PlatformColor = NSColor

/// Un editor de mentira: guarda el texto y la selección, y le pasa las teclas
/// al motor de la página igual que lo hace el editor de verdad.
final class FakeEditor: PageTextHost {
    let storage = NSTextStorage()
    let core = PageCore()
    var pageStorage: NSTextStorage { storage }
    var pageSelection = NSRange(location: 0, length: 0)
    var pageTyping: [NSAttributedString.Key: Any] = [:]
    var pageUndo: UndoManager? = nil
    var saved: [PageLine] = []
    var store: TaskStore?

    init(store: TaskStore? = nil) {
        self.store = store
        core.host = self
        core.onChange = { [weak self] lines, known in
            self?.saved = lines
            self?.store?.applyPage(lines, known: known)
        }
        core.sync(from: store?.pageLines() ?? [])
    }

    func pageReplace(_ range: NSRange, with text: NSAttributedString, caret: Int?) {
        storage.replaceCharacters(in: range, with: text)
        core.textChanged()
        pageSelection = NSRange(location: min(caret ?? range.location + text.length, storage.length), length: 0)
        core.selectionChanged()
    }
    func pageRedraw() {}

    var text: String { storage.string }
    var lines: [String] { storage.string.components(separatedBy: "\n") }

    private func insert(_ s: String) {
        storage.replaceCharacters(in: pageSelection, with: NSAttributedString(string: s, attributes: pageTyping))
        core.textChanged()
        pageSelection = NSRange(location: pageSelection.location + (s as NSString).length, length: 0)
        core.selectionChanged()
    }

    /// Teclea como una persona: Enter, espacio y Tab pasan primero por el motor.
    func type(_ s: String) {
        for ch in s {
            if ch == "\n", core.insertNewline() { continue }
            if ch == " ", core.insertSpace() { continue }
            if ch == "\t", core.insertTab(back: false) { continue }
            insert(String(ch))
        }
    }

    func backspace() {
        if core.deleteBackward() { return }
        guard pageSelection.location > 0 || pageSelection.length > 0 else { return }
        let r = pageSelection.length > 0 ? pageSelection : NSRange(location: pageSelection.location - 1, length: 1)
        storage.replaceCharacters(in: r, with: "")
        core.textChanged()
        pageSelection = NSRange(location: r.location, length: 0)
        core.selectionChanged()
    }

    func select(_ loc: Int, _ len: Int = 0) {
        pageSelection = NSRange(location: loc, length: len)
        core.selectionChanged()
    }

    /// El cursor al final del renglón `i`.
    func end(of i: Int) {
        let l = lines
        let inicio = l[..<i].reduce(0) { $0 + ($1 as NSString).length + 1 }
        select(inicio + (l[i] as NSString).length)
    }

    func save() { core.flush() }
}
