import SwiftUI

/// Las tareas escritas de corrido, como en una nota: una línea por tarea,
/// Enter, y se sigue en la de abajo. Es una sola lista; el grupo no lo decide
/// el lugar donde escribes sino tú, con la etiqueta de cada línea o con
/// "#grupo". Nada pregunta el tipo: se pone después si hace falta.
///
/// Pegar varias líneas (una nota de Apple Notes, por ejemplo) no las mete en
/// una sola tarea: se leen como lista y se ofrece agregarlas todas.
struct NotePage: View {
    /// Sube cuando piden escribir (⌘N, el + del teléfono): el cursor va a la
    /// línea nueva.
    var writeToken = 0
    /// Sólo las prioridades de la semana o del mes; lo que escribas aquí
    /// nace con esa marca.
    var focus: TaskFocus? = nil
    var onEdit: (TodoTask) -> Void = { _ in }

    @Environment(TaskStore.self) private var store
    @Environment(\.isCompact) private var isCompact

    /// Qué línea tiene el cursor: el id de una tarea, o una línea nueva.
    @FocusState private var cursor: String?
    /// Enter en medio de la lista abre una línea nueva justo debajo.
    @State private var gap: Gap?
    @State private var pasted: PastedNote?
    /// El grupo de lo próximo que escribas. Se queda hasta que lo cambies:
    /// varias seguidas del mismo negocio no piden elegirlo cada vez.
    @AppStorage("tasks.note.group") private var nextGroup = ""
    /// Los apartados que dejaste cerrados.
    @AppStorage("tasks.note.collapsed") private var collapsed = ""

    struct Gap: Equatable {
        var groupId: String?
        var after: String
    }

    struct PastedNote: Identifiable {
        let id = UUID()
        var sections: [NoteImport.Section]
        /// Lo que no trae título va al grupo que tenías puesto.
        var groupId: String?
    }

    enum Slot {
        static let end = "nueva"
        static func gap(_ g: Gap) -> String { "hueco|\(g.after)" }
    }

    private var nextGroupId: String? {
        store.group(nextGroup.isEmpty ? nil : nextGroup)?.id
    }

    /// Un grupo con varias tareas se junta bajo su título, como los apartados
    /// de una nota; con una sola, la línea queda suelta con su etiqueta.
    private struct Layout {
        var loose: [TodoTask] = []
        var sections: [(group: TaskGroup, tasks: [TodoTask])] = []
    }

    private func layout(_ lines: [TodoTask]) -> Layout {
        let porGrupo = Dictionary(grouping: lines.filter { $0.groupId != nil }, by: { $0.groupId ?? "" })
        var out = Layout()
        for g in store.document.groups {
            if let suyas = porGrupo[g.id], suyas.count >= 2 { out.sections.append((g, suyas)) }
        }
        let conTitulo = Set(out.sections.map(\.group.id))
        out.loose = lines.filter { !conTitulo.contains($0.groupId ?? "") }
        return out
    }

    private var collapsedIds: Set<String> {
        Set(collapsed.split(separator: "|").map(String.init))
    }

    private func toggleCollapsed(_ id: String) {
        var ids = collapsedIds
        if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
        withAnimation(.smooth(duration: 0.22)) { collapsed = ids.sorted().joined(separator: "|") }
    }

    @ViewBuilder
    private func row(_ task: TodoTask, in visible: [TodoTask], underTitle: Bool) -> some View {
        NoteLine(task: task, quietGroup: underTitle, showsFocus: focus == nil, focus: $cursor,
                 onReturn: { openGap(after: task) },
                 onDeleteEmpty: { remove(task, in: visible) },
                 onMove: { move(from: task.id, by: $0, in: visible) },
                 onPaste: { paste($0, groupId: task.groupId) },
                 onEdit: { onEdit(task) })
        if let g = gap, g.after == task.id {
            NewNoteLine(placeholder: "", slot: Slot.gap(g), focus: $cursor,
                        onCommit: { add($0, groupId: g.groupId, after: g.after, keepWriting: true) },
                        onPaste: { paste($0, groupId: g.groupId) })
                .transition(.opacity)
        }
    }

    var body: some View {
        let lines = store.noteLines().filter { focus == nil || $0.focus == focus }
        let plan = layout(lines)
        let cerrados = collapsedIds
        // El orden en que se ven: por ahí caminan las flechas.
        let visible = plan.loose + plan.sections.flatMap { cerrados.contains($0.group.id) ? [] : $0.tasks }
        VStack(alignment: .leading, spacing: 2) {
            ForEach(plan.loose) { task in
                row(task, in: visible, underTitle: false)
            }

            ForEach(plan.sections, id: \.group.id) { s in
                let cerrado = cerrados.contains(s.group.id)
                SectionTitle(group: s.group, count: s.tasks.count, collapsed: cerrado,
                             onAdd: {
                                 // Una línea nueva al final del grupo, abriéndolo si estaba cerrado.
                                 if cerrado { toggleCollapsed(s.group.id) }
                                 if let ultima = s.tasks.last { openGap(after: ultima) }
                             }) {
                    toggleCollapsed(s.group.id)
                }
                .padding(.top, 16)
                if !cerrado {
                    ForEach(s.tasks) { task in
                        row(task, in: visible, underTitle: true)
                    }
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                NewNoteLine(placeholder: lines.isEmpty ? (focus == nil ? "Escribe una tarea y pulsa Enter" : "Escribe una prioridad y pulsa Enter") : (focus == nil ? "Otra tarea…" : "Otra prioridad…"),
                            slot: Slot.end, focus: $cursor,
                            onCommit: { add($0, groupId: nextGroupId, after: nil, keepWriting: false) },
                            onPaste: { paste($0, groupId: nextGroupId) })
                GroupChoice(groupId: nextGroupId, emptyLabel: "Grupo") { nextGroup = $0 ?? "" }
            }
            .padding(.top, plan.sections.isEmpty ? 0 : 16)

            // Como en una nota: un clic en el blanco de abajo deja el cursor
            // en la línea nueva, sin tener que apuntar al renglón.
            Color.clear
                .frame(maxWidth: .infinity, minHeight: 460)
                .contentShape(Rectangle())
                .onTapGesture { cursor = Slot.end }
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(item: $pasted) { nota in
            PastedNoteSheet(note: nota)
        }
        .onChange(of: writeToken) { cursor = Slot.end }
        .onChange(of: cursor) { _, nuevo in
            // El hueco se cierra solo cuando el cursor se va a otra parte.
            if let g = gap, nuevo != Slot.gap(g) {
                withAnimation(.smooth(duration: 0.18)) { gap = nil }
            }
        }
    }

    // MARK: - Lo que hacen las teclas

    /// La línea que se abre debajo hereda el grupo de la de arriba: es lo que
    /// venías escribiendo.
    private func openGap(after task: TodoTask) {
        let g = Gap(groupId: task.groupId, after: task.id)
        withAnimation(.smooth(duration: 0.18)) { gap = g }
        // El campo todavía no existe en este paso: el foco va en el siguiente.
        DispatchQueue.main.async { cursor = Slot.gap(g) }
    }

    private func add(_ raw: String, groupId: String?, after: String?, keepWriting: Bool) {
        // "#grupo" pone la línea en ese grupo, igual que en el resto de la app.
        // "!s" y "!m" la vuelven prioridad de la semana o del mes.
        let (sinMarca, marcada) = TaskFocus.strip(raw)
        let (text, tagged) = store.resolveHashtags(sinMarca)
        guard let id = store.insertNoteLine(text, groupId: tagged ?? groupId, after: after,
                                            focus: marcada ?? focus) else {
            // Enter en una línea vacía del medio la cierra, como en una nota.
            if keepWriting { gap = nil; cursor = after }
            return
        }
        if keepWriting {
            let g = Gap(groupId: tagged ?? groupId, after: id)
            gap = g
            DispatchQueue.main.async { cursor = Slot.gap(g) }
        }
    }

    private func remove(_ task: TodoTask, in lines: [TodoTask]) {
        let i = lines.firstIndex { $0.id == task.id } ?? 0
        let destino = i > 0 ? lines[i - 1].id : Slot.end
        store.removeTask(task.id)
        cursor = destino
    }

    /// Flecha arriba y abajo recorren la lista; la última baja a la línea nueva.
    private func move(from id: String, by step: Int, in lines: [TodoTask]) {
        let orden = lines.map(\.id) + [Slot.end]
        guard let i = orden.firstIndex(of: id), orden.indices.contains(i + step) else { return }
        cursor = orden[i + step]
    }

    private func paste(_ text: String, groupId: String?) {
        let sections = NoteImport.parse(text, knownGroups: store.document.groups.map(\.name))
        guard !sections.isEmpty else { return }
        pasted = PastedNote(sections: sections, groupId: groupId)
    }
}

/// El título de un apartado. Tocarlo lo abre o lo cierra.
private struct SectionTitle: View {
    let group: TaskGroup
    let count: Int
    let collapsed: Bool
    var onAdd: () -> Void = {}
    let onToggle: () -> Void

    @Environment(\.isCompact) private var isCompact
    @State private var hovering = false

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 6) {
                Text(group.name)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Color.tint(group.color))
                if collapsed {
                    Text("\(count)")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(Palette.textFaint)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Palette.textFaint)
                    .rotationEffect(.degrees(collapsed ? 0 : 90))
                    .opacity(hovering || collapsed ? 1 : 0)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Agregar a este grupo sin bajar hasta su última línea.
        .overlay(alignment: .trailing) {
            Button(action: onAdd) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.tint(group.color))
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.tint(group.color).opacity(0.12)))
                    .contentShape(Circle())
            }
            .buttonStyle(.pressable)
            .opacity(hovering || isCompact ? 1 : 0)
            .help("Agregar una tarea a \(group.name)")
            .accessibilityLabel("Agregar una tarea a \(group.name)")
        }
        .onHover { hovering = $0 }
        .accessibilityLabel("\(group.name), \(count) tareas")
        .accessibilityHint(collapsed ? "Abrir" : "Cerrar")
    }
}

/// La etiqueta de grupo de una línea. Tocarla lo cambia.
private struct GroupChoice: View {
    let groupId: String?
    var emptyLabel = "Grupo"
    /// Sin grupo, la etiqueta sólo aparece al pasar el ratón: una línea
    /// suelta no tiene por qué llevar nada colgado.
    var showsEmpty = true
    let onPick: (String?) -> Void

    @Environment(TaskStore.self) private var store

    var body: some View {
        let group = store.group(groupId)
        Menu {
            ForEach(store.document.groups) { g in
                Button(g.name) { onPick(g.id) }
            }
            Divider()
            Button("Sin grupo") { onPick(nil) }
        } label: {
            if let group {
                GroupTag(group: group)
            } else {
                Text(emptyLabel)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Palette.textFaint)
                    .padding(.horizontal, 7)
                    .frame(height: 18)
                    .overlay(Capsule().stroke(Palette.hairline, style: StrokeStyle(lineWidth: 1, dash: [2, 2])))
                    .opacity(showsEmpty ? 1 : 0)
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        #if os(macOS)
        .menuIndicator(.hidden)
        #endif
        .fixedSize()
        .help(group == nil ? "Ponerle grupo" : "Cambiar de grupo")
        .accessibilityLabel(group.map { "Grupo \($0.name)" } ?? "Sin grupo")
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
    /// Bajo el título de su grupo la etiqueta sobra.
    var quietGroup = false
    /// En las pestañas Semana y Mes la marca sobra: todas la tienen.
    var showsFocus = true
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
            Menu("Prioridad") {
                ForEach(TaskFocus.allCases, id: \.self) { f in
                    Button(f.menuLabel) { store.modify(task.id) { $0.focus = f } }
                }
                if task.focus != nil {
                    Divider()
                    Button("Quitar prioridad") { store.modify(task.id) { $0.focus = nil } }
                }
            }
            Divider()
            Button("Borrar", role: .destructive) { store.removeTask(task.id) }
        }
    }

    /// Lo que no estorba al escribir: la fecha, si tiene, y al pasar el ratón
    /// el acceso al detalle.
    @ViewBuilder
    private var trailing: some View {
        if let f = task.focus, showsFocus {
            Text(f.label)
                .font(.system(size: 9, weight: .bold))
                .tracking(0.4)
                .foregroundStyle(Palette.accent)
                .padding(.horizontal, 6)
                .frame(height: 16)
                .background(Capsule().fill(Palette.accent.opacity(0.12)))
                .fixedSize()
                .help("Prioridad de \(f.menuLabel.lowercased())")
        }
        if let deadline = task.deadline {
            let vencida = deadline < FinDate.todayKey()
            Text(DateFormatter.es("d MMM").string(from: FinDate.date(deadline)))
                .font(.system(size: 11, weight: vencida ? .semibold : .regular))
                .foregroundStyle(vencida ? Palette.negative : Palette.textFaint)
                .fixedSize()
        }
        // Bajo el título de su grupo la etiqueta no va: ya lo dice el título.
        // Cambiarla queda en el clic derecho, "Mover a".
        if !quietGroup {
            GroupChoice(groupId: task.groupId, showsEmpty: hovering || isCompact || isFocused) { nuevo in
                store.setGroup(nuevo, for: [task.id])
            }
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
        let (sinMarca, marcada) = TaskFocus.strip(draft)
        let (text, tagged) = store.resolveHashtags(sinMarca)
        guard !text.isEmpty else { return }
        guard text != task.text || tagged != nil || marcada != nil else { return }
        store.modify(task.id) {
            $0.text = text
            if let tagged { $0.groupId = tagged }
            if let marcada { $0.focus = marcada }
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
