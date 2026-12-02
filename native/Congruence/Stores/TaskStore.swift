import Foundation
import Observation

@Observable
final class TaskStore {
    private(set) var document: TasksDocument

    @ObservationIgnored var onLocalChange: (() -> Void)?
    /// Cambió algo en el Diario: el hábito de escribir se pone al día.
    @ObservationIgnored var onNotesChange: (() -> Void)?

    private let fileURL: URL
    @ObservationIgnored private lazy var writer = DiskWriter(url: fileURL)

    /// El archivo local existía pero no se pudo leer. Mientras siga así este
    /// documento no se sube; la primera bajada con éxito lo repone.
    private(set) var isUntrusted = false
    /// La nube no tiene este documento: no hay nada que reponer ni que pisar.
    func trustLocal() { isUntrusted = false }

    /// Cuándo se escribió este documento en el disco por última vez. Es lo que
    /// el primer login compara contra la nube para decidir quién manda.
    var lastLocalWrite: Date? {
        writer.flush()
        return (try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.modificationDate] as? Date
    }

    /// Copia el archivo tal como está a `carpeta`. Se usa antes de entrar con
    /// la cuenta: si la nube va a ganar, lo local no se pierde.
    func backupFile(to carpeta: URL) {
        writer.flush()
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        try? FileManager.default.copyItem(
            at: fileURL, to: carpeta.appendingPathComponent(fileURL.lastPathComponent))
    }

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? TaskStore.defaultFileURL()
        if let data = try? Data(contentsOf: self.fileURL),
           let doc = try? JSONDecoder().decode(TasksDocument.self, from: data) {
            document = doc
        } else {
            document = .empty
            // Estaba pero no se entendió: se aparta en vez de pisarlo.
            if FileManager.default.fileExists(atPath: self.fileURL.path) {
                StoreRecovery.quarantine(self.fileURL)
                isUntrusted = true
            }
        }
    }

    private static func defaultFileURL() -> URL {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Congruence", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("tasks.json")
    }

    private func writeToDisk() {
        let copia = document
        writer.schedule { try? JSONEncoder().encode(copia) }
    }

    func commit() {
        writeToDisk()
        onLocalChange?()
    }

    /// Las tareas borradas desde la página en esta sesión, enteras. Si la
    /// línea vuelve (⌘Z), vuelve con su grupo, su fecha y sus notas.
    @ObservationIgnored var pageTrash: [String: TodoTask] = [:]

    /// Un cambio local armado fuera de este archivo (la página): se guarda y se sube.
    func replaceDocument(_ doc: TasksDocument) {
        document = doc
        commit()
    }

    func adoptRemote(_ remote: TasksDocument) {
        // Llegó algo distinto: lo anotado para deshacer ya no vale.
        if remote != document { UndoCenter.shared.clear(self) }
        document = remote
        isUntrusted = false
        writeToDisk()
        onNotesChange?()
    }

    // MARK: - Deshacer y restaurar

    /// Anota cómo volver a `antes`. Al deshacer se anota el camino de vuelta,
    /// así ⇧⌘Z rehace.
    private func registerUndo(_ name: String, restoring antes: TasksDocument) {
        UndoCenter.shared.register(self, name: name) { store in
            let actual = store.document
            store.document = antes
            store.commit()
            store.registerUndo(name, restoring: actual)
            store.onNotesChange?()
        }
    }

    /// Reemplaza todo por una copia guardada. Cuenta como cambio local: se
    /// guarda y se sube.
    func restore(_ doc: TasksDocument) {
        UndoCenter.shared.clear(self)
        document = doc
        isUntrusted = false
        commit()
        onNotesChange?()
    }

    // MARK: - Listas (mismas reglas que ToDoPage.tsx)

    /// Sólo las pendientes: en esta app una tarea completada desaparece.
    /// Ordena por prioridad y, a igual prioridad, por antigüedad.
    func pending(groupId: String? = nil, onlyPriority: Bool = false,
                 query: String = "") -> [TodoTask] {
        document.tasks
            .filter { !$0.completed }
            .filter { groupId == nil || $0.groupId == groupId }
            .filter { !onlyPriority || $0.tier == .key }
            .filter { matches($0, query) }
            .sorted {
                $0.tierWeight != $1.tierWeight
                    ? $0.tierWeight > $1.tierWeight
                    : $0.createdAt < $1.createdAt
            }
    }

    /// Por tipo: primero lo que da palanca, después lo sin pensar, lo
    /// secundario y, al final, lo que falta clasificar. Dentro de cada uno,
    /// en el orden en que llegan.
    static func byTier(_ list: [TodoTask]) -> [(tier: TaskTier?, tasks: [TodoTask])] {
        let orden: [TaskTier?] = TaskTier.allCases.map(Optional.some) + [nil]
        return orden.compactMap { t in
            let tasks = list.filter { $0.tier == t }
            return tasks.isEmpty ? nil : (tier: t, tasks: tasks)
        }
    }

    func setTier(_ tier: TaskTier, for ids: Set<String>) {
        guard !ids.isEmpty else { return }
        var tasks = document.tasks
        for i in tasks.indices where ids.contains(tasks[i].id) { tasks[i].tier = tier }
        document.tasks = tasks
        commit()
    }

    /// Lo de hoy: pendientes que vencen hoy o que ya vencieron.
    func dueToday(_ now: Date = Date()) -> [TodoTask] {
        let today = HabitDay.key(now)
        return document.tasks
            .filter { !$0.completed }
            .filter { guard let d = $0.deadline else { return false }; return d <= today }
            .sorted {
                $0.tierWeight != $1.tierWeight
                    ? $0.tierWeight > $1.tierWeight
                    : ($0.deadline ?? "") < ($1.deadline ?? "")
            }
    }

    /// Lo que completaste hoy, lo último primero: es lo que se puede deshacer.
    func doneToday(_ now: Date = Date()) -> [TodoTask] {
        let today = HabitDay.key(now)
        return document.tasks
            .filter {
                guard $0.completed, let at = $0.completedAt else { return false }
                return HabitDay.key(Date(timeIntervalSince1970: at / 1000)) == today
            }
            .sorted { ($0.completedAt ?? 0) > ($1.completedAt ?? 0) }
    }

    func completedToday(_ now: Date = Date()) -> Int { doneToday(now).count }

    func group(_ id: String?) -> TaskGroup? {
        guard let id else { return nil }
        return document.groups.first { $0.id == id }
    }

    // MARK: - Tareas

    func addTask(text: String, priority: TaskPriority, deadline: String?,
                 groupId: String?, column: TaskColumn = .pending,
                 fromNote: String? = nil, tier: TaskTier? = nil) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        var task = TodoTask(text: text, priority: priority,
                            deadline: deadline, groupId: groupId)
        task.fromNote = fromNote
        if let tier { task.tier = tier }
        // Crear desde una columna del tablero la deja ya en ese estado:
        // hacer clic en "En progreso" es decir que ya empezaste.
        switch column {
        case .pending: break
        case .doing:   task.inProgress = true
        case .done:
            task.completed = true
            task.completedAt = Date().timeIntervalSince1970 * 1000
        }
        document.tasks.append(task)
        commit()
    }

    /// Varias de una vez, en un solo guardado: pegar una nota o dictar una
    /// lista no deben disparar veinte escrituras y veinte subidas.
    func addTasks(_ nuevas: [(text: String, groupId: String?, tier: TaskTier?, deadline: String?)],
                  column: TaskColumn = .pending) {
        var agregadas = 0
        var tasks = document.tasks
        for n in nuevas {
            let text = n.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            var task = TodoTask(text: text, priority: .normal, deadline: n.deadline, groupId: n.groupId)
            if let tier = n.tier { task.tier = tier }
            if column == .doing { task.inProgress = true }
            // Mismo milisegundo para todas: el orden lo da el lugar en la lista.
            tasks.append(task)
            agregadas += 1
        }
        if agregadas > 0 {
            document.tasks = tasks
            commit()
        }
    }

    // MARK: - La vista Nota

    /// Las pendientes en el orden de la página: primero las que ya tienen
    /// lugar, después las nuevas por antigüedad.
    func noteLines() -> [TodoTask] {
        document.tasks.enumerated()
            .filter { !$0.element.completed }
            .sorted { a, b in
                switch (a.element.noteOrder, b.element.noteOrder) {
                case let (x?, y?) where x != y: return x < y
                case (_?, nil): return true
                case (nil, _?): return false
                default: return a.offset < b.offset
                }
            }
            .map(\.element)
    }

    /// Cuántas prioridades del período: las que faltan y las ya hechas desde
    /// que empezó (el lunes, o el día 1).
    func focusCount(_ focus: TaskFocus, now: Date = Date()) -> (done: Int, total: Int) {
        let desde = focus.periodStart(now).timeIntervalSince1970 * 1000
        let suyas = document.tasks.filter { $0.focus == focus }
        let pendientes = suyas.filter { !$0.completed }.count
        let hechas = suyas.filter { $0.completed && ($0.completedAt ?? 0) >= desde }.count
        return (hechas, pendientes + hechas)
    }

    /// Escribe una línea nueva justo debajo de `after` (o al final) y devuelve
    /// su id. La página queda numerada en el orden en que se veía.
    @discardableResult
    func insertNoteLine(_ text: String, groupId: String?, after: String?, focus: TaskFocus? = nil) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        var task = TodoTask(text: text, priority: .normal, deadline: nil, groupId: groupId)
        if let focus { task.focus = focus }
        // El orden es el de la página entera: títulos y hechas incluidos.
        var orden = pageLines().map(\.id)
        if let after, let i = orden.firstIndex(of: after) { orden.insert(task.id, at: i + 1) }
        else { orden.append(task.id) }
        var tasks = document.tasks
        tasks.append(task)
        var titles = document.titles
        Self.renumber(orden, tasks: &tasks, titles: &titles)
        if titles != document.titles { document.titles = titles }
        document.tasks = tasks
        commit()
        return task.id
    }

    func toggleTask(_ id: String) {
        var tasks = document.tasks
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        let antes = document
        let nowDone = !tasks[i].completed
        tasks[i].completed = nowDone
        tasks[i].completedAt = nowDone ? Date().timeIntervalSince1970 * 1000 : nil
        Self.repeatIfNeeded(id, completed: nowDone, in: &tasks)
        document.tasks = tasks
        commit()
        registerUndo(nowDone ? "Completar tarea" : "Reabrir tarea", restoring: antes)
    }

    /// Dónde está cada tarea en la lista. Si un id se repite, vale el primero,
    /// igual que al buscarlo de a uno.
    static func indexById(_ tasks: [TodoTask]) -> [String: Int] {
        var lugar: [String: Int] = [:]
        lugar.reserveCapacity(tasks.count)
        for (i, t) in tasks.enumerated() where lugar[t.id] == nil { lugar[t.id] = i }
        return lugar
    }

    /// Una tarea que se repite: al completarla nace la siguiente con su
    /// fecha. Si se deshace, la siguiente se va, salvo que ya la hayas tocado.
    static func repeatIfNeeded(_ id: String, completed: Bool, in tasks: inout [TodoTask]) {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        let tarea = tasks[i]
        if completed {
            guard let cada = tarea.repeats, tarea.nextId == nil else { return }
            var nueva = TodoTask(text: tarea.text, priority: tarea.priority,
                                 deadline: cada.next(after: tarea.deadline), groupId: tarea.groupId)
            nueva.repeats = cada
            if let t = tarea.tier { nueva.tier = t }
            nueva.notes = tarea.notes
            nueva.subtasks = tarea.subtasks.map { Subtask(text: $0.text) }
            tasks[i].nextId = nueva.id
            tasks.append(nueva)
        } else if let siguiente = tarea.nextId {
            let intacta = tasks.first { $0.id == siguiente }
                .map { !$0.completed && !$0.inProgress } ?? false
            if intacta { tasks.removeAll { $0.id == siguiente } }
            // Quitar la siguiente puede haber corrido el lugar de ésta.
            if let j = tasks.firstIndex(where: { $0.id == id }) { tasks[j].nextId = nil }
        }
    }

    /// La última tarjeta que cambió de columna, para que al llegar a la
    /// nueva se ilumine un instante. No se guarda: es sólo para la vista.
    private(set) var lastMoved: (id: String, at: Date)?

    /// Mueve una tarea de columna. Salir de "Hecho" limpia `completedAt`,
    /// para que no siga contando como completada hoy.
    func setColumn(_ column: TaskColumn, for id: String) {
        var tasks = document.tasks
        guard let i = tasks.firstIndex(where: { $0.id == id }),
              tasks[i].column != column else { return }
        lastMoved = (id, Date())
        let estabaHecha = tasks[i].completed
        switch column {
        case .pending:
            tasks[i].completed = false
            tasks[i].completedAt = nil
            tasks[i].inProgress = false
        case .doing:
            tasks[i].completed = false
            tasks[i].completedAt = nil
            tasks[i].inProgress = true
        case .done:
            tasks[i].completed = true
            tasks[i].completedAt = Date().timeIntervalSince1970 * 1000
            tasks[i].inProgress = false
        }
        if (column == .done) != estabaHecha {
            Self.repeatIfNeeded(id, completed: column == .done, in: &tasks)
        }
        document.tasks = tasks
        commit()
    }

    func setNotes(_ text: String, for id: String) {
        var tasks = document.tasks
        guard let i = tasks.firstIndex(where: { $0.id == id }),
              tasks[i].notes != text else { return }
        tasks[i].notes = text
        document.tasks = tasks
        commit()
    }

    /// Las tareas de una columna del tablero, en el mismo orden que la lista:
    /// prioridad primero y, a igual prioridad, las más viejas arriba.
    func column(_ column: TaskColumn, groupId: String? = nil,
                onlyPriority: Bool = false, query: String = "",
                now: Date = Date()) -> [TodoTask] {
        let today = HabitDay.key(now)
        return document.tasks
            .filter { task in
                guard task.column == column else { return false }
                // "Hecho" muestra sólo lo de hoy: si no, la columna crece
                // para siempre y deja de decir nada.
                if column == .done {
                    guard let at = task.completedAt else { return false }
                    return HabitDay.key(Date(timeIntervalSince1970: at / 1000)) == today
                }
                return true
            }
            .filter { groupId == nil || $0.groupId == groupId }
            .filter { !onlyPriority || $0.tier == .key }
            .filter { matches($0, query) }
            .sorted {
                if column == .done { return ($0.completedAt ?? 0) > ($1.completedAt ?? 0) }
                // Si arrastraste algo en esta columna, manda tu orden. Si no,
                // la prioridad. Media columna a mano y media automática sería
                // imposible de leer, así que es todo o nada.
                if let a = $0.sort, let b = $1.sort { return a < b }
                return $0.tierWeight != $1.tierWeight
                    ? $0.tierWeight > $1.tierWeight
                    : $0.createdAt < $1.createdAt
            }
    }

    /// Busca en el texto, en la nota de dentro y en el nombre del grupo:
    /// buscar "antoecom" tiene que encontrar las de ese grupo aunque la
    /// palabra no esté escrita en la tarea.
    private func matches(_ task: TodoTask, _ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return true }
        if task.text.lowercased().contains(q) { return true }
        if task.notes.lowercased().contains(q) { return true }
        if let g = group(task.groupId), g.name.lowercased().contains(q) { return true }
        return false
    }

    /// Mueve `id` justo antes de `target` dentro de `column`. Si `target` es
    /// nil, al final.
    ///
    /// La primera vez numera toda la columna en el orden en que la estabas
    /// viendo, para que arrastrar una tarjeta no reordene las otras siete.
    func reorder(_ id: String, before target: String?, in column: TaskColumn) {
        var visibles = self.column(column).map(\.id)
        guard let desde = visibles.firstIndex(of: id) else { return }
        visibles.remove(at: desde)

        if let target, let hasta = visibles.firstIndex(of: target) {
            visibles.insert(id, at: hasta)
        } else {
            visibles.append(id)
        }

        var tasks = document.tasks
        let lugar = Self.indexById(tasks)
        for (posicion, taskId) in visibles.enumerated() {
            guard let i = lugar[taskId] else { continue }
            tasks[i].sort = Double(posicion)
        }
        document.tasks = tasks
        commit()
    }

    /// Una tarjeta que llega de otra columna se coloca donde la soltaste, y si
    /// la columna ya estaba ordenada a mano se renumera con ella dentro.
    func setColumn(_ column: TaskColumn, for id: String, before target: String?) {
        setColumn(column, for: id)
        guard target != nil || self.column(column).contains(where: { $0.sort != nil }) else { return }
        reorder(id, before: target, in: column)
    }

    func updateTask(_ id: String, text: String, tier: TaskTier?,
                    deadline: String?, groupId: String?) {
        var tasks = document.tasks
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        tasks[i].text = text
        if let tier { tasks[i].tier = tier }
        tasks[i].deadline = deadline
        tasks[i].groupId = groupId
        document.tasks = tasks
        commit()
    }

    /// Cambia un campo suelto de una tarea. Evita tener que reescribir todos
    /// los demás para tocar uno, que es como se pierden cosas.
    func modify(_ id: String, _ change: (inout TodoTask) -> Void) {
        var tasks = document.tasks
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        change(&tasks[i])
        document.tasks = tasks
        commit()
    }

    func removeTask(_ id: String) {
        let antes = document
        document.tasks.removeAll { $0.id == id }
        commit()
        registerUndo("Borrar tarea", restoring: antes)
    }

    func toggleSound() {
        document.soundEnabled.toggle()
        commit()
    }

    // MARK: - Grupos

    func addGroup(name: String, color: String) -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let group = TaskGroup(name: name, color: color)
        document.groups.append(group)
        commit()
        return group.id
    }

    func updateGroup(_ id: String, name: String, color: String) {
        guard let i = document.groups.firstIndex(where: { $0.id == id }) else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        document.groups[i].name = name
        document.groups[i].color = color
        commit()
    }

    /// Borra las completadas. Devuelve cuántas se fueron.
    @discardableResult
    func clearCompleted() -> Int {
        let foto = document
        let antes = document.tasks.count
        document.tasks.removeAll { $0.completed }
        let fueron = antes - document.tasks.count
        if fueron > 0 {
            commit()
            registerUndo("Borrar completadas", restoring: foto)
        }
        return fueron
    }

    /// Pasa varias tareas a un grupo de una vez, con un solo guardado: hacerlo
    /// tarea por tarea serían diez escrituras y diez envíos a la nube.
    func setGroup(_ groupId: String?, for ids: Set<String>) {
        guard !ids.isEmpty else { return }
        var tasks = document.tasks
        for i in tasks.indices where ids.contains(tasks[i].id) { tasks[i].groupId = groupId }
        document.tasks = tasks
        commit()
    }

    /// Reordena los grupos: es el orden de los filtros, de los números al
    /// elegir y de la lista.
    func moveGroup(_ id: String, to index: Int) {
        guard let from = document.groups.firstIndex(where: { $0.id == id }) else { return }
        var groups = document.groups
        let g = groups.remove(at: from)
        groups.insert(g, at: max(0, min(index, groups.count)))
        document.groups = groups
        commit()
    }

    /// Al borrar un grupo, sus tareas quedan sueltas (no se borran).
    func removeGroup(_ id: String) {
        let antes = document
        defer { registerUndo("Borrar grupo", restoring: antes) }
        document.groups.removeAll { $0.id == id }
        var tasks = document.tasks
        for i in tasks.indices where tasks[i].groupId == id { tasks[i].groupId = nil }
        document.tasks = tasks
        commit()
    }

    // MARK: - Diario

    /// Las notas nuevas van arriba, como en la web.
    func addNote(title: String, content: String, on day: Date = Date()) {
        var notes = document.notes
        notes.insert(DiaryNote(title: title, content: content, on: day), at: 0)
        notes.sort { $0.createdAt > $1.createdAt }
        document.notes = notes
        commit()
        onNotesChange?()
    }

    /// Los días con una nota de verdad: una frase, no dos palabras sueltas.
    func diaryDays(minChars: Int = 25) -> Set<String> {
        Set(document.notes
            .filter { $0.content.trimmingCharacters(in: .whitespacesAndNewlines).count >= minChars }
            .map(\.day))
    }

    /// En qué terminó una nota: un paso, soltarlo, o una frase que te llevas.
    func setLanding(_ landing: NoteLanding?, for id: String?) {
        guard let id, let i = document.notes.firstIndex(where: { $0.id == id }) else { return }
        document.notes[i].landing = landing
        commit()
    }

    /// La nota que se acaba de terminar de escribir, para que en la lista
    /// aparezca asentándose como tinta. No se guarda.
    private(set) var settled: (id: String, at: Date)?

    func markSettled(_ id: String?) {
        guard let id else { return }
        settled = (id, Date())
    }

    /// Las notas de un día, la última primero.
    func notes(on day: Date) -> [DiaryNote] {
        let key = HabitDay.key(day)
        return document.notes
            .filter { $0.day == key }
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// Los días que tienen alguna nota, del más reciente al más viejo. Sirve
    /// para saltar al día anterior con algo escrito en vez de ir de a uno.
    func daysWithNotes() -> [Date] {
        var vistos = Set<String>()
        return document.notes
            .sorted { $0.createdAt > $1.createdAt }
            .compactMap { vistos.insert($0.day).inserted ? $0.dayDate : nil }
    }

    func updateNote(_ id: String, title: String, content: String) {
        var notes = document.notes
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        notes[i].title = title
        notes[i].content = content
        notes[i].updatedAt = Date().timeIntervalSince1970 * 1000
        document.notes = notes
        commit()
        onNotesChange?()
    }

    func removeNote(_ id: String) {
        let antes = document
        document.notes.removeAll { $0.id == id }
        commit()
        registerUndo("Borrar nota", restoring: antes)
        onNotesChange?()
    }
}
