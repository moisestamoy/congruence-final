import SwiftUI

/// Las tareas escritas como una nota: un título por grupo y una línea por
/// tarea. Se escribe, Enter, y se sigue en la línea de abajo. Nada pregunta
/// el tipo ni el grupo: el grupo es el título bajo el que escribes, y el tipo
/// se pone después si hace falta.
///
/// Pegar varias líneas (una nota de Apple Notes, por ejemplo) no las mete en
/// una sola tarea: se leen como lista y se ofrece agregarlas todas.
struct NotePage: View {
    /// Sube cuando piden escribir (⌘N, el + del teléfono): el cursor va a la
    /// primera línea nueva.
    var writeToken = 0
    var onEdit: (TodoTask) -> Void = { _ in }

    @Environment(TaskStore.self) private var store
    @Environment(\.isCompact) private var isCompact

    /// Qué línea tiene el cursor: el id de una tarea, o la línea nueva de un
    /// grupo (ver `Slot`).
    @FocusState private var focus: String?
    /// Enter en medio de la lista abre una línea nueva justo debajo.
    @State private var gap: Gap?
    @State private var pasted: PastedNote?
    @State private var newGroup = ""

    struct Gap: Equatable {
        var groupId: String?
        var after: String
    }

    struct PastedNote: Identifiable {
        let id = UUID()
        var sections: [NoteImport.Section]
        /// Dónde se pegó: lo que no trae título va a ese grupo.
        var groupId: String?
    }

    /// Los nombres de foco de las líneas nuevas.
    enum Slot {
        static func end(_ groupId: String?) -> String { "nueva|\(groupId ?? "")" }
        static func gap(_ g: Gap) -> String { "hueco|\(g.groupId ?? "")|\(g.after)" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            ForEach(store.document.groups) { group in
                section(title: group.name, color: Color.tint(group.color), groupId: group.id)
            }
            section(title: "Sin grupo", color: Palette.textFaint, groupId: nil)

            newGroupField
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(item: $pasted) { nota in
            PastedNoteSheet(note: nota)
        }
        .onChange(of: writeToken) {
            focus = Slot.end(store.document.groups.first?.id)
        }
        .onChange(of: focus) { _, nuevo in
            // El hueco se cierra solo cuando el cursor se va a otra parte.
            if let g = gap, nuevo != Slot.gap(g) {
                withAnimation(.smooth(duration: 0.18)) { gap = nil }
            }
        }
    }

    // MARK: - Un grupo

    private func section(title: String, color: Color, groupId: String?) -> some View {
        let lines = store.noteLines(groupId: groupId)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(title)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(groupId == nil ? Palette.textMuted : Palette.text)
                if !lines.isEmpty {
                    Text("\(lines.count)")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Palette.textFaint)
                }
            }
            .padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)

            ForEach(lines) { task in
                NoteLine(task: task, focus: $focus,
                         onReturn: { openGap(after: task.id, groupId: groupId) },
                         onDeleteEmpty: { remove(task, in: lines) },
                         onMove: { move(from: task.id, by: $0, groupId: groupId) },
                         onPaste: { paste($0, groupId: groupId) },
                         onEdit: { onEdit(task) })
                if let g = gap, g.after == task.id {
                    NewNoteLine(placeholder: "", slot: Slot.gap(g), focus: $focus,
                                onCommit: { add($0, groupId: groupId, after: g.after, keepWriting: true) },
                                onPaste: { paste($0, groupId: groupId) })
                        .transition(.opacity)
                }
            }

            NewNoteLine(placeholder: lines.isEmpty ? "Escribe una tarea…" : "",
                        slot: Slot.end(groupId), focus: $focus,
                        onCommit: { add($0, groupId: groupId, after: nil, keepWriting: false) },
                        onPaste: { paste($0, groupId: groupId) })
        }
    }

    /// Un título nuevo al pie de la página: escribirlo y Enter crea el grupo.
    private var newGroupField: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Palette.textFaint)
                .frame(width: 6)
            TextField("", text: $newGroup, prompt: Text("Nuevo grupo").foregroundStyle(Palette.textFaint))
                .textFieldStyle(.plain)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.text)
                .onSubmit {
                    let usados = Set(store.document.groups.map(\.color))
                    let color = TasksDocument.groupPalette.first { !usados.contains($0) } ?? TasksDocument.groupPalette[0]
                    if let id = store.addGroup(name: newGroup, color: color) {
                        newGroup = ""
                        focus = Slot.end(id)
                    }
                }
        }
        .padding(.top, 4)
    }

    // MARK: - Lo que hacen las teclas

    private func openGap(after id: String, groupId: String?) {
        let g = Gap(groupId: groupId, after: id)
        withAnimation(.smooth(duration: 0.18)) { gap = g }
        // El campo todavía no existe en este paso: el foco va en el siguiente.
        DispatchQueue.main.async { focus = Slot.gap(g) }
    }

    private func add(_ raw: String, groupId: String?, after: String?, keepWriting: Bool) {
        // "#grupo" manda la línea a ese grupo, igual que en el resto de la app.
        let (text, tagged) = store.resolveHashtags(raw)
        let destino = tagged ?? groupId
        guard let id = store.insertNoteLine(text, groupId: destino, after: tagged == nil ? after : nil) else {
            // Enter en una línea vacía del medio la cierra, como en una nota.
            if keepWriting { gap = nil; focus = after }
            return
        }
        if keepWriting, tagged == nil {
            let g = Gap(groupId: groupId, after: id)
            gap = g
            DispatchQueue.main.async { focus = Slot.gap(g) }
        }
    }

    private func remove(_ task: TodoTask, in lines: [TodoTask]) {
        let i = lines.firstIndex { $0.id == task.id } ?? 0
        let destino = i > 0 ? lines[i - 1].id : Slot.end(task.groupId)
        store.removeTask(task.id)
        focus = destino
    }

    /// Flecha arriba y abajo recorren la página entera, de grupo en grupo.
    private func move(from id: String, by step: Int, groupId: String?) {
        var orden: [String] = []
        for g in store.document.groups.map({ Optional($0.id) }) + [nil] {
            orden += store.noteLines(groupId: g).map(\.id)
            orden.append(Slot.end(g))
        }
        guard let i = orden.firstIndex(of: id), orden.indices.contains(i + step) else { return }
        focus = orden[i + step]
    }

    private func paste(_ text: String, groupId: String?) {
        let sections = NoteImport.parse(text, knownGroups: store.document.groups.map(\.name))
        guard !sections.isEmpty else { return }
        pasted = PastedNote(sections: sections, groupId: groupId)
    }
}

// MARK: - Una línea

/// Si lo escrito trae saltos de línea, qué fue: Enter, o un pegado de varias.
private enum Typed {
    case text(String)
    case returned(String)
    case pasted(String)

    init(_ value: String) {
        guard value.contains(where: \.isNewline) else { self = .text(value); return }
        let lineas = value.split(whereSeparator: \.isNewline)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        if lineas.count > 1 { self = .pasted(value) }
        else { self = .returned(lineas.first.map(String.init) ?? "") }
    }
}

private struct NoteLine: View {
    let task: TodoTask
    var focus: FocusState<String?>.Binding
    let onReturn: () -> Void
    let onDeleteEmpty: () -> Void
    let onMove: (Int) -> Void
    let onPaste: (String) -> Void
    let onEdit: () -> Void

    @Environment(TaskStore.self) private var store
    @Environment(\.isCompact) private var isCompact
    @State private var draft = ""
    @State private var hovering = false

    private var isFocused: Bool { focus.wrappedValue == task.id }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button {
                SoundEffects.shared.play(.pop, enabled: store.document.soundEnabled)
                withAnimation(.smooth(duration: 0.3)) { store.toggleTask(task.id) }
            } label: {
                Circle()
                    .stroke(task.tier.map { Color.tint($0.hex) } ?? Palette.hairline, lineWidth: 1.5)
                    .frame(width: 16, height: 16)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
            .padding(.leading, -5)
            .accessibilityLabel("Completar \(task.text)")

            TextField("", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .foregroundStyle(Palette.text)
                .lineLimit(1...6)
                .focused(focus, equals: task.id)
                .onChange(of: draft) { anterior, nuevo in typed(nuevo, before: anterior) }
                .onSubmit { commit(); onReturn() }
                .onKeyPress(.delete) {
                    guard draft.isEmpty else { return .ignored }
                    onDeleteEmpty()
                    return .handled
                }
                .onKeyPress(.upArrow) { onMove(-1); return .handled }
                .onKeyPress(.downArrow) { onMove(1); return .handled }

            trailing
        }
        .padding(.vertical, isCompact ? 5 : 2)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onAppear { draft = task.text }
        // Un cambio que llega de otro lado (la nube, la hoja de edición) se
        // refleja, salvo mientras estás escribiendo en esta línea.
        .onChange(of: task.text) { _, nuevo in if !isFocused { draft = nuevo } }
        .onChange(of: isFocused) { _, ahora in if !ahora { leave() } }
        .contextMenu {
            Button("Editar…", action: onEdit)
            Menu("Tipo") {
                ForEach(TaskTier.allCases, id: \.self) { t in
                    Button(t.label) { store.modify(task.id) { $0.tier = t } }
                }
            }
            Menu("Mover a") {
                ForEach(store.document.groups) { g in
                    Button(g.name) { store.setGroup(g.id, for: [task.id]) }
                }
                Button("Sin grupo") { store.setGroup(nil, for: [task.id]) }
            }
            Divider()
            Button("Borrar", role: .destructive) { store.removeTask(task.id) }
        }
    }

    /// Lo que no estorba al escribir: la fecha, si tiene, y al pasar el ratón
    /// el acceso al detalle.
    @ViewBuilder
    private var trailing: some View {
        if let deadline = task.deadline {
            let vencida = deadline < FinDate.todayKey()
            Text(DateFormatter.es("d MMM").string(from: FinDate.date(deadline)))
                .font(.system(size: 11, weight: vencida ? .semibold : .regular))
                .foregroundStyle(vencida ? Palette.negative : Palette.textFaint)
                .fixedSize()
        }
        if hovering || isCompact {
            Button(action: onEdit) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Palette.textFaint)
                    .frame(width: 24, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .help("Tipo, fecha, notas y pasos")
            .accessibilityLabel("Detalle de \(task.text)")
        }
    }

    private func typed(_ nuevo: String, before anterior: String) {
        switch Typed(nuevo) {
        case .text:
            break
        case .returned(let linea):
            draft = linea
            commit()
            onReturn()
        case .pasted(let todo):
            // Lo pegado no era para esta línea: se devuelve como estaba.
            draft = anterior
            onPaste(String(todo.dropFirst(todo.hasPrefix(anterior) ? anterior.count : 0)))
        }
    }

    private func commit() {
        let (text, tagged) = store.resolveHashtags(draft)
        guard !text.isEmpty else { return }
        guard text != task.text || tagged != nil else { return }
        store.modify(task.id) {
            $0.text = text
            if let tagged { $0.groupId = tagged; $0.noteOrder = nil }
        }
        draft = text
    }

    /// Al salir: lo escrito se guarda; una línea que quedó vacía se borra.
    private func leave() {
        if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            store.removeTask(task.id)
        } else {
            commit()
        }
    }
}

/// La línea en blanco donde se escribe una tarea nueva.
private struct NewNoteLine: View {
    let placeholder: String
    let slot: String
    var focus: FocusState<String?>.Binding
    let onCommit: (String) -> Void
    let onPaste: (String) -> Void

    @Environment(\.isCompact) private var isCompact
    @State private var draft = ""

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle()
                .stroke(Palette.hairline.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [2, 3]))
                .frame(width: 16, height: 16)
                .frame(width: 26, height: 26)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                .padding(.leading, -5)
                .accessibilityHidden(true)

            TextField("", text: $draft, prompt: Text(placeholder).foregroundStyle(Palette.textFaint), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .foregroundStyle(Palette.text)
                .lineLimit(1...6)
                .focused(focus, equals: slot)
                .onChange(of: draft) { anterior, nuevo in
                    switch Typed(nuevo) {
                    case .text: break
                    case .returned(let linea): submit(linea)
                    case .pasted(let todo):
                        draft = anterior
                        onPaste(String(todo.dropFirst(todo.hasPrefix(anterior) ? anterior.count : 0)))
                    }
                }
                .onSubmit { submit(draft) }
                .accessibilityLabel("Nueva tarea")
        }
        .padding(.vertical, isCompact ? 5 : 2)
        .contentShape(Rectangle())
        .onTapGesture { focus.wrappedValue = slot }
        // Lo que quedó escrito al irse a otra línea también cuenta.
        .onChange(of: focus.wrappedValue == slot) { _, ahora in
            if !ahora, !draft.trimmingCharacters(in: .whitespaces).isEmpty { submit(draft) }
        }
    }

    private func submit(_ text: String) {
        draft = ""
        onCommit(text)
    }
}

// MARK: - Lo pegado

/// Antes de agregar una nota pegada: qué se entendió, para confirmarlo.
private struct PastedNoteSheet: View {
    let note: NotePage.PastedNote

    @Environment(TaskStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    private var total: Int { note.sections.reduce(0) { $0 + $1.tasks.count } }

    var body: some View {
        SheetShell(title: total == 1 ? "Agregar 1 tarea" : "Agregar \(total) tareas",
                   canSave: total > 0, onCancel: { dismiss() }, onSave: save) {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(Array(note.sections.enumerated()), id: \.offset) { _, s in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(destination(s).name)
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(Palette.text)
                            if destination(s).isNew {
                                Text("grupo nuevo").microLabelStyle(Palette.accent, size: 8)
                            }
                            Text("\(s.tasks.count)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Palette.textFaint)
                        }
                        ForEach(Array(s.tasks.enumerated()), id: \.offset) { _, t in
                            Text(t)
                                .font(.system(size: 12))
                                .foregroundStyle(Palette.textMuted)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    /// A qué grupo va una sección: uno que ya existe, uno nuevo con ese
    /// título, o el grupo donde pegaste si no traía título.
    private func destination(_ s: NoteImport.Section) -> (name: String, id: String?, isNew: Bool) {
        guard let titulo = s.group else {
            let g = store.group(note.groupId)
            return (g?.name ?? "Sin grupo", g?.id, false)
        }
        if let g = store.document.groups.first(where: { $0.name.compare(titulo, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) {
            return (g.name, g.id, false)
        }
        return (titulo, nil, true)
    }

    private func save() {
        var nuevas: [(text: String, groupId: String?, tier: TaskTier?, deadline: String?)] = []
        for s in note.sections {
            var d = destination(s)
            if d.isNew {
                let usados = Set(store.document.groups.map(\.color))
                let color = TasksDocument.groupPalette.first { !usados.contains($0) } ?? TasksDocument.groupPalette[0]
                d.id = store.addGroup(name: d.name, color: color)
            }
            nuevas += s.tasks.map { (text: $0, groupId: d.id, tier: nil, deadline: nil) }
        }
        store.addTasks(nuevas)
        dismiss()
    }
}
