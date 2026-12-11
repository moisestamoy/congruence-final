import Foundation

/// Las tareas viven en el mismo documento que el Diario (`tasks_data`), así
/// que las edita este store: un documento, un dueño, y la sincronización y el
/// deshacer que ya tiene sirven sin cambios.
extension DiaryStore {
    var tasks: [TodoTask] { document.tasks }
    var groups: [TaskGroup] { document.groups }

    func group(_ id: String?) -> TaskGroup? {
        guard let id else { return nil }
        return groups.first { $0.id == id }
    }

    /// Las abiertas, en el orden en que se leen dentro de su grupo: las
    /// importantes arriba, después por hora y por fecha, y por último las
    /// más nuevas.
    func openTasks(today: Date = HabitDay.current()) -> [TaskBucket: [TodoTask]] {
        let abiertas = tasks.filter { !$0.completed }
        var porGrupo = Dictionary(grouping: abiertas) { TaskBucket.of($0, today: today) }
        for (k, v) in porGrupo {
            porGrupo[k] = v.sorted { a, b in
                if (a.deadline ?? "~") != (b.deadline ?? "~") { return (a.deadline ?? "~") < (b.deadline ?? "~") }
                if a.important != b.important { return a.important }
                if (a.time ?? "~") != (b.time ?? "~") { return (a.time ?? "~") < (b.time ?? "~") }
                return a.createdAt > b.createdAt
            }
        }
        return porGrupo
    }

    /// Las terminadas, la última primero.
    func doneTasks(limit: Int = 30) -> [TodoTask] {
        Array(tasks.filter(\.completed)
            .sorted { ($0.completedAt ?? 0) > ($1.completedAt ?? 0) }
            .prefix(limit))
    }

    @discardableResult
    func addTask(_ parsed: TaskParse) -> TodoTask? {
        let texto = parsed.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !texto.isEmpty else { return nil }
        var groupId = parsed.groupId
        var nuevo: TaskGroup?
        if groupId == nil, let nombre = parsed.newGroupName {
            if let g = groups.first(where: { TaskParse.fold($0.name) == TaskParse.fold(nombre) }) {
                groupId = g.id
            } else {
                let g = TaskGroup(name: nombre, color: TaskGroup.palette[groups.count % TaskGroup.palette.count])
                groupId = g.id
                nuevo = g
            }
        }
        let tarea = TodoTask(text: texto, deadline: parsed.deadline, time: parsed.time,
                             groupId: groupId, important: parsed.important, someday: parsed.someday)
        edit("Nueva tarea") { doc in
            if let nuevo { doc.groups.append(nuevo) }
            doc.tasks.insert(tarea, at: 0)
        }
        return tarea
    }

    /// Cambia una tarea. `name` es lo que se lee en Deshacer; sin nombre no
    /// se anota (escribir letra por letra no debería llenar el deshacer).
    func updateTask(_ id: String, _ name: String? = nil, _ change: (inout TodoTask) -> Void) {
        var lista = document.tasks
        guard let i = lista.firstIndex(where: { $0.id == id }) else { return }
        change(&lista[i])
        edit(name) { $0.tasks = lista }
    }

    func toggleTask(_ id: String) {
        updateTask(id, "Marcar tarea") { t in
            t.completed.toggle()
            t.completedAt = t.completed ? Date().timeIntervalSince1970 * 1000 : nil
        }
    }

    /// Fecha nueva: un día, "algún día" o ninguna.
    func setDate(_ key: String?, someday: Bool = false, for id: String) {
        updateTask(id, "Cambiar fecha") { t in
            t.deadline = someday ? nil : key
            t.someday = someday
            if key == nil || someday { t.time = nil }
        }
    }

    func removeTask(_ id: String) {
        edit("Borrar tarea") { $0.tasks.removeAll { $0.id == id } }
    }

    /// La tarea pasa a ser un hábito de verdad, en Hábitos, y ella queda hecha.
    func convertToHabit(_ id: String, weekly: Int, pillar: PillarId?, habits: HabitStore) {
        guard let tarea = tasks.first(where: { $0.id == id }) else { return }
        var habit = Habit(id: UUID().uuidString, title: tarea.text.uppercased(),
                          subtitle: tarea.notes.isEmpty ? nil : tarea.notes,
                          type: .boolean, goal: 1, unit: nil,
                          color: group(tarea.groupId)?.color ?? "#22d3ee", icon: nil,
                          identityAxis: nil, logs: [:], isDemo: false)
        habit.weeklyTarget = weekly >= 7 ? nil : max(1, weekly)
        habit.pillar = pillar
        habits.add(habit)
        updateTask(id, "Convertir en hábito") { t in
            t.habitId = habit.id
            t.completed = true
            t.completedAt = Date().timeIntervalSince1970 * 1000
        }
    }
}
