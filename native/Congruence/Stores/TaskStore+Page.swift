import Foundation

// MARK: - La página: las tareas escritas como una nota

extension TaskStore {
    /// Lo que se ve en la página, de arriba abajo: títulos, pendientes y las
    /// hechas que siguen en su sitio.
    func pageLines() -> [PageLine] {
        struct Item { var order: Double?; var title: Bool; var offset: Int; var line: PageLine }
        var items: [Item] = []
        let desde = document.pageSince
        for (i, t) in document.tasks.enumerated() {
            if t.completed {
                // Una hecha se queda en su sitio si se completó desde que
                // existe la página; las de antes no vuelven a aparecer.
                guard t.noteOrder != nil, let desde, (t.completedAt ?? 0) >= desde else { continue }
            }
            guard !t.text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            items.append(Item(order: t.noteOrder, title: false, offset: i,
                              line: PageLine(id: t.id, kind: .task(done: t.completed), text: t.text,
                                             indent: t.pageIndent,
                                             marks: PageMark.normalized(t.pageMarks, length: (t.text as NSString).length))))
        }
        for (i, t) in document.titles.enumerated() {
            items.append(Item(order: t.noteOrder ?? 0, title: true, offset: i,
                              line: PageLine(id: t.id, kind: .title, text: t.text, style: t.style, indent: t.indent,
                                             marks: PageMark.normalized(t.marks, length: (t.text as NSString).length))))
        }
        items.sort { a, b in
            switch (a.order, b.order) {
            case let (x?, y?) where x != y: return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default:
                if a.title != b.title { return a.title }
                return a.offset < b.offset
            }
        }
        var vistos = Set<String>()
        return items.map(\.line).filter { vistos.insert($0.id).inserted }
    }

    /// Numera tareas y títulos en el orden dado.
    static func renumber(_ order: [String], tasks: inout [TodoTask], titles: inout [PageTitle]) {
        let lugar = indexById(tasks)
        var lugarTitulo: [String: Int] = [:]
        for (i, t) in titles.enumerated() where lugarTitulo[t.id] == nil { lugarTitulo[t.id] = i }
        for (posicion, id) in order.enumerated() {
            let n = Double(posicion)
            if let i = lugar[id] { if tasks[i].noteOrder != n { tasks[i].noteOrder = n } }
            else if let i = lugarTitulo[id] { if titles[i].noteOrder != n { titles[i].noteOrder = n } }
        }
    }

    /// La primera vez: la página queda como se veía la vista Nota, con el
    /// nombre de cada grupo como título encima de sus tareas.
    func seedPageIfNeeded() {
        guard document.pageSince == nil, !isUntrusted else { return }
        var doc = document
        var tasks = doc.tasks
        var titles = doc.titles
        let lineas = noteLines()
        let porGrupo = Dictionary(grouping: lineas.filter { $0.groupId != nil }, by: { $0.groupId ?? "" })
        var conTitulo = Set<String>()
        var orden: [String] = []
        var secciones: [(TaskGroup, [TodoTask])] = []
        for g in doc.groups {
            if let suyas = porGrupo[g.id], suyas.count >= 2 { secciones.append((g, suyas)); conTitulo.insert(g.id) }
        }
        orden += lineas.filter { !conTitulo.contains($0.groupId ?? "") }.map(\.id)
        let yaEstan = Set(titles.map(\.id))
        for (g, suyas) in secciones {
            // Id fijo: si dos equipos arman la página a la vez, no se duplica.
            let id = "g-\(g.id)"
            if !yaEstan.contains(id) { titles.append(PageTitle(id: id, text: g.name, order: 0)) }
            orden.append(id)
            orden += suyas.map(\.id)
        }
        Self.renumber(orden, tasks: &tasks, titles: &titles)
        doc.tasks = tasks
        if !titles.isEmpty { doc.titles = titles }
        doc.pageSince = Date().timeIntervalSince1970 * 1000
        replaceDocument(doc)
    }

    /// Guarda la página tal como quedó escrita. `known` son las líneas que la
    /// página tenía: lo que ya no está se borra; lo que nunca vio (algo que
    /// llegó de otro equipo) no se toca.
    func applyPage(_ escritas: [PageLine], known: Set<String>) {
        let lines = PageText.settled(escritas)
        var doc = document
        var tasks = doc.tasks
        var titles = doc.titles
        let ahora = Date().timeIntervalSince1970 * 1000
        if doc.pageSince == nil { doc.pageSince = ahora }
        let presentes = Set(lines.map(\.id))
        let borradas = known.subtracting(presentes)
        // Casillas que dejaron de serlo (ahora son título, o quedaron en blanco).
        var quitar = Set<String>()
        let lugar = Self.indexById(tasks)
        let grupoPorNombre = Dictionary(doc.groups.map { (Self.fold($0.name), $0.id) }, uniquingKeysWith: { a, _ in a })

        // Los títulos de la página se reescriben; los que no conoce se quedan.
        titles.removeAll { borradas.contains($0.id) || presentes.contains($0.id) }

        var grupoActual: String?
        var cambiadas: [(id: String, done: Bool)] = []
        for (i, line) in lines.enumerated() {
            let n = Double(i)
            switch line.kind {
            case .title:
                titles.append(PageTitle(id: line.id, text: line.text, order: n, style: line.style,
                                        indent: line.indent, marks: line.marks))
                grupoActual = grupoPorNombre[Self.fold(line.text.trimmingCharacters(in: .whitespaces))]
                if lugar[line.id] != nil { quitar.insert(line.id) }
            case .task(let hecha):
                guard !line.isBlankTask else {
                    if lugar[line.id] != nil { quitar.insert(line.id) }
                    continue
                }
                if let j = lugar[line.id] {
                    if tasks[j].text != line.text { tasks[j].text = line.text }
                    if tasks[j].noteOrder != n { tasks[j].noteOrder = n }
                    if tasks[j].pageIndent != line.indent { tasks[j].pageIndent = line.indent }
                    if tasks[j].pageMarks != line.marks { tasks[j].pageMarks = line.marks }
                    if tasks[j].completed != hecha {
                        tasks[j].completed = hecha
                        tasks[j].completedAt = hecha ? ahora : nil
                        cambiadas.append((line.id, hecha))
                    }
                    if let g = grupoActual, tasks[j].groupId != g { tasks[j].groupId = g }
                } else {
                    // Una línea que vuelve con ⌘Z recupera la tarea entera.
                    var nueva = pageTrash.removeValue(forKey: line.id)
                        ?? TodoTask(text: line.text, priority: .normal, deadline: nil, groupId: grupoActual)
                    nueva.id = line.id
                    nueva.text = line.text
                    nueva.completed = false
                    nueva.completedAt = nil
                    nueva.noteOrder = n
                    nueva.pageIndent = line.indent
                    nueva.pageMarks = line.marks
                    if hecha {
                        nueva.completed = true
                        nueva.completedAt = ahora
                    }
                    tasks.append(nueva)
                }
            }
        }

        // Lo borrado de la página: una pendiente se va; una hecha sólo deja
        // de verse, para no perder lo que ya cuenta como terminado.
        if !borradas.isEmpty || !quitar.isEmpty {
            for i in tasks.indices where borradas.contains(tasks[i].id) && tasks[i].completed {
                tasks[i].noteOrder = nil
            }
            let seVan: (TodoTask) -> Bool = { quitar.contains($0.id) || (borradas.contains($0.id) && !$0.completed) }
            if pageTrash.count > 500 { pageTrash.removeAll() }
            for t in tasks where seVan(t) { pageTrash[t.id] = t }
            tasks.removeAll(where: seVan)
        }
        for c in cambiadas { Self.repeatIfNeeded(c.id, completed: c.done, in: &tasks) }

        if tasks != doc.tasks { doc.tasks = tasks }
        if titles != doc.titles { doc.titles = titles }
        guard doc != document else { return }
        replaceDocument(doc)
    }

    // MARK: - Desde fuera de la app (el Notch)

    /// Una tarea que llega de fuera con su id ya puesto: va al final de la
    /// página. Repetir la misma orden no la duplica.
    @discardableResult
    func addFromOutside(id: String, text: String, deadline: String?) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !id.isEmpty, !document.tasks.contains(where: { $0.id == id }) else { return false }
        var doc = document
        var task = TodoTask(text: text, priority: .normal, deadline: deadline, groupId: nil)
        task.id = id
        var tasks = doc.tasks
        tasks.append(task)
        var titles = doc.titles
        Self.renumber(pageLines().map(\.id) + [id], tasks: &tasks, titles: &titles)
        doc.tasks = tasks
        if titles != doc.titles { doc.titles = titles }
        if doc.pageSince == nil { doc.pageSince = Date().timeIntervalSince1970 * 1000 }
        replaceDocument(doc)
        return true
    }

    /// Deja la tarea hecha o pendiente. Es el estado pedido, no "alternar":
    /// la misma orden dos veces no la devuelve a como estaba.
    func setDone(_ id: String, done: Bool) {
        guard let t = document.tasks.first(where: { $0.id == id }), t.completed != done else { return }
        toggleTask(id)
    }

    func setDeadline(_ id: String, deadline: String?) {
        guard let t = document.tasks.first(where: { $0.id == id }), t.deadline != deadline else { return }
        modify(id) { $0.deadline = deadline }
    }
}
