import SwiftUI

/// El tablero: pendiente, en progreso y hecho, con arrastre entre columnas.
///
/// Es la segunda vista de Tareas, no un reemplazo. La lista sigue siendo la
/// que ordena por prioridad de punta a punta; el tablero sirve para mover
/// cosas de estado y ver de un vistazo qué hay empezado.
struct KanbanBoard: View {
    let filterGroupId: String?
    let onlyPriority: Bool
    var query: String = ""
    @Binding var composing: TaskColumn?
    /// La tarjeta abierta, si hay alguna. Vive acá arriba para que sólo haya
    /// una abierta y para que un clic fuera pueda cerrarla.
    @Binding var openTask: String?
    @Binding var selected: String?
    let onEdit: (TodoTask) -> Void
    /// Tocar el vacío de una columna escribe una tarea que nace ahí.
    let onCompose: (TaskColumn) -> Void

    @Environment(TaskStore.self) private var store
    @Environment(\.isCompact) private var isCompact
    /// En el teléfono se ve una columna a la vez; ésta es la que se ve.
    @AppStorage("tasksPhoneColumn") private var phoneColumnRaw = TaskColumn.pending.rawValue

    var body: some View {
        if isCompact { phoneBoard } else { desktopBoard }
    }

    // MARK: - Teléfono

    private var phoneColumn: TaskColumn { TaskColumn(rawValue: phoneColumnRaw) ?? .pending }

    /// Tres columnas en 360 puntos serían tres cintas. Arriba se elige cuál
    /// ver; soltar una tarjeta sobre el nombre de otra la manda ahí.
    private var phoneBoard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(TaskColumn.allCases, id: \.self) { column in
                    PhoneColumnTab(column: column,
                                   count: tasks(column).count,
                                   isSelected: phoneColumn == column) {
                        withAnimation(.smooth(duration: 0.2)) { phoneColumnRaw = column.rawValue }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            ScrollView {
                KanbanColumn(
                    column: phoneColumn,
                    tasks: tasks(phoneColumn),
                    composing: $composing,
                    openTask: $openTask,
                    selected: $selected,
                    onEdit: onEdit,
                    onCompose: { onCompose(phoneColumn) }
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
    }

    // MARK: - Escritorio

    private var desktopBoard: some View {
        ScrollView {
            ZStack(alignment: .top) {
                // Todo lo que no es columna cierra lo que estés escribiendo.
                // Va como botón y no como gesto sobre un `Color.clear`: dentro
                // de un ScrollView el gesto no llegaba.
                Button {
                    withAnimation(.smooth(duration: 0.2)) {
                        composing = nil
                        openTask = nil
                    }
                } label: {
                    Color.clear.contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .disabled(composing == nil && openTask == nil)

            HStack(alignment: .top, spacing: 16) {
                ForEach(TaskColumn.allCases, id: \.self) { column in
                    KanbanColumn(
                        column: column,
                        tasks: store.column(column, groupId: filterGroupId,
                                            onlyPriority: onlyPriority, query: query),
                        composing: $composing,
                        openTask: $openTask,
                        selected: $selected,
                        onEdit: onEdit,
                        onCompose: { onCompose(column) }
                    )
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
            }
            .frame(maxWidth: .infinity, minHeight: 640, alignment: .top)
        }
        // El tablero se maneja con el teclado: flechas para moverte, con ⌘
        // para mover la tarjeta, Enter para abrirla. Vivir todo el día en el
        // Mac y tener que arrastrar cada cosa con el ratón es lento.
        .focusable()
        .focusEffectDisabled()
        .onKeyPress { tecla in handle(tecla) }
    }

    // MARK: - Teclado

    /// En el orden en que se ven: partido por tipo salvo en Hecho. Así las
    /// flechas bajan por lo que tienes delante.
    private func tasks(_ column: TaskColumn) -> [TodoTask] {
        let list = store.column(column, groupId: filterGroupId, onlyPriority: onlyPriority, query: query)
        return column == .done ? list : TaskStore.byTier(list).flatMap(\.tasks)
    }

    /// Dónde está la selección: columna y posición.
    private var cursor: (column: TaskColumn, index: Int)? {
        guard let selected else { return nil }
        for columna in TaskColumn.allCases {
            if let i = tasks(columna).firstIndex(where: { $0.id == selected }) {
                return (columna, i)
            }
        }
        return nil
    }

    private func handle(_ press: KeyPress) -> KeyPress.Result {
        let manda = press.modifiers.contains(.command)

        // Sin nada elegido, la primera flecha elige la primera tarjeta que haya.
        guard let (columna, i) = cursor else {
            guard [.upArrow, .downArrow, .leftArrow, .rightArrow].contains(press.key) else {
                return .ignored
            }
            selected = TaskColumn.allCases.compactMap { tasks($0).first?.id }.first
            return .handled
        }
        let lista = tasks(columna)

        switch press.key {
        case .upArrow, .downArrow:
            let paso = press.key == .upArrow ? -1 : 1
            if manda {
                // Mover la tarjeta, no la selección.
                let destino = i + paso
                guard lista.indices.contains(destino) else { return .handled }
                withAnimation(.smooth(duration: 0.25)) {
                    store.reorder(lista[i].id,
                                  before: paso < 0 ? lista[destino].id
                                        : lista.indices.contains(destino + 1) ? lista[destino + 1].id : nil,
                                  in: columna)
                }
            } else if lista.indices.contains(i + paso) {
                selected = lista[i + paso].id
            }
            return .handled

        case .leftArrow, .rightArrow:
            let paso = press.key == .leftArrow ? -1 : 1
            guard let actual = TaskColumn.allCases.firstIndex(of: columna),
                  TaskColumn.allCases.indices.contains(actual + paso) else { return .handled }
            let destino = TaskColumn.allCases[actual + paso]
            if manda {
                if destino == .done {
                    SoundEffects.shared.play(.bell, enabled: store.document.soundEnabled)
                } else if lista[i].completed {
                    SoundEffects.shared.play(.pop, enabled: store.document.soundEnabled)
                }
                withAnimation(.smooth(duration: 0.3)) {
                    store.setColumn(destino, for: lista[i].id, before: tasks(destino).first?.id)
                }
            } else {
                let vecina = tasks(destino)
                selected = vecina.isEmpty ? selected : vecina[min(i, vecina.count - 1)].id
            }
            return .handled

        case .return:
            withAnimation(.smooth(duration: 0.22)) {
                openTask = openTask == lista[i].id ? nil : lista[i].id
            }
            return .handled

        case .escape:
            selected = nil
            openTask = nil
            return .handled

        default:
            // P, N, S: Prioritaria, No brain, Secundaria a la tarjeta elegida.
            let tipo: TaskTier? = switch press.characters.lowercased() {
            case "p": .key
            case "n": .easy
            case "s": .minor
            default: nil
            }
            guard let tipo, !manda, openTask == nil else { return .ignored }
            SoundEffects.shared.play(.pop, enabled: store.document.soundEnabled)
            withAnimation(.smooth(duration: 0.3)) { store.modify(lista[i].id) { $0.tier = tipo } }
            return .handled
        }
    }
}

/// Una pestaña del tablero en el teléfono: el nombre de la columna y cuántas
/// tiene. También recibe tarjetas, así moverlas no exige abrir un menú.
private struct PhoneColumnTab: View {
    let column: TaskColumn
    let count: Int
    let isSelected: Bool
    let action: () -> Void

    @Environment(TaskStore.self) private var store
    @State private var targeted = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(column.label)
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.8)
                    .textCase(.uppercase)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text("\(count)")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Palette.textFaint)
            }
            .foregroundStyle(isSelected ? Palette.text : Palette.textFaint)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(
                RoundedRectangle(cornerRadius: Radius.control)
                    .fill(targeted ? Palette.accent.opacity(0.14)
                          : isSelected ? Palette.fill(0.07) : .clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Radius.control)
                    .stroke(targeted ? Palette.accent.opacity(0.5) : Palette.hairlineFaint, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first else { return false }
            if column == .done {
                SoundEffects.shared.play(.bell, enabled: store.document.soundEnabled)
            }
            withAnimation(.smooth(duration: 0.32)) { store.setColumn(column, for: id) }
            return true
        } isTargeted: { targeted = $0 }
    }
}

private struct KanbanColumn: View {
    let column: TaskColumn
    let tasks: [TodoTask]
    @Binding var composing: TaskColumn?
    @Binding var openTask: String?
    @Binding var selected: String?
    let onEdit: (TodoTask) -> Void
    let onCompose: () -> Void

    @Environment(TaskStore.self) private var store
    @Environment(\.isCompact) private var isCompact
    @State private var targeted = false
    @State private var confirmingClear = false

    /// El límite de lo que de verdad puede estar en curso a la vez.
    private static let wipLimit = 3

    private var overloaded: Bool {
        column == .doing && tasks.count > Self.wipLimit
    }

    /// En progreso hay algo que no es prioritario y en Pendiente espera una
    /// prioritaria.
    private var keyWaiting: Bool {
        column == .doing && tasks.contains { $0.tier != .key }
            && store.column(.pending).contains { $0.tier == .key }
    }

    private var accent: Color {
        switch column {
        case .pending: return Palette.textFaint
        case .doing:   return Palette.accent
        case .done:    return Palette.positive
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // En el teléfono la pestaña de arriba ya dice cuál es y cuántas
            // tiene; el título sólo aparece si trae algo más.
            if !isCompact || overloaded || (column == .done && !tasks.isEmpty) {
                HStack(spacing: 7) {
                    Circle().fill(accent).frame(width: 5, height: 5)
                    Text(column.label).microLabelStyle(Palette.textMuted, size: 9)
                    Text("\(tasks.count)")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(overloaded ? Palette.warning : Palette.textFaint)
                    if overloaded {
                        // No es un bloqueo: es que ocho cosas "en progreso" son
                        // cero cosas en progreso, y esta app se llama Congruence.
                        Text("· demasiadas a la vez")
                            .font(.system(size: 9))
                            .foregroundStyle(Palette.warning.opacity(0.75))
                    }
                    Spacer()
                    if column == .done, !tasks.isEmpty {
                        Button("Limpiar") { confirmingClear = true }
                            .buttonStyle(.pressable)
                            .font(.system(size: 9, weight: .bold))
                            .tracking(0.8)
                            .textCase(.uppercase)
                            .foregroundStyle(Palette.textFaint)
                            .help("Borrar las tareas completadas")
                    }
                }
                .padding(.horizontal, 4)
            }

            if keyWaiting {
                // Un empujón, no un bloqueo: empezaste algo que no es lo que
                // más mueve mientras lo que más mueve espera.
                HStack(spacing: 5) {
                    Image(systemName: TaskTier.key.symbol).font(.system(size: 8, weight: .bold))
                    Text("Hay prioritarias esperando en Pendiente")
                        .font(.system(size: 10))
                }
                .foregroundStyle(Color.tint(TaskTier.key.hex).opacity(0.85))
                .padding(.horizontal, 4)
            }

            VStack(spacing: 10) {
                if composing == column {
                    TaskComposer(column: column, composing: $composing, compact: true)
                }

                // Hecho va por hora de terminado; lo demás, partido por tipo
                // para que lo que da palanca quede arriba y a la vista.
                if column == .done {
                    ForEach(Array(tasks.enumerated()), id: \.element.id) { indice, task in
                        card(task).staggeredAppear(indice)
                    }
                } else {
                    ForEach(TaskStore.byTier(tasks), id: \.tier) { entry in
                        VStack(alignment: .leading, spacing: 8) {
                            TierHeader(tier: entry.tier, count: entry.tasks.count)
                                .padding(.horizontal, 4)
                                .padding(.top, 4)
                            ForEach(Array(entry.tasks.enumerated()), id: \.element.id) { indice, task in
                                card(task).staggeredAppear(indice)
                            }
                        }
                    }
                }

                if tasks.isEmpty && composing != column {
                    Button(action: onCompose) {
                        Text(column == .done ? "Nada terminado hoy" : "Vacío")
                            .font(.system(size: 12, weight: .light, design: .serif))
                            .italic()
                            .foregroundStyle(Palette.textFaint.opacity(0.8))
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 130)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .help("Clic para escribir una tarea aquí")
                    // Cuando una columna se vacía, el texto llega despacio:
                    // un respiro, no un aviso.
                    .transition(.opacity.animation(.easeInOut(duration: 0.9).delay(0.3)))
                } else if composing != column {
                    // Debajo de las tarjetas también se escribe.
                    Button(action: onCompose) {
                        Color.clear
                            .frame(maxWidth: .infinity)
                            .frame(height: 54)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .help("Clic para escribir una tarea aquí")
                }
            }
        }
        .padding(10)
        // Una columna vacía sigue siendo un blanco al que soltar, así que
        // guarda un alto mínimo; de ahí crece con lo que tenga.
        .frame(maxWidth: .infinity, minHeight: 190, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: Radius.card)
                .fill(targeted ? accent.opacity(0.09) : Palette.fill(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Radius.card)
                .stroke(targeted ? accent.opacity(0.45)
                        : overloaded ? Palette.warning.opacity(0.3) : Palette.hairlineFaint,
                        lineWidth: targeted ? 1.5 : 1)
        )
        .animation(.smooth(duration: 0.18), value: targeted)
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first else { return false }
            if column == .done {
                SoundEffects.shared.play(.bell, enabled: store.document.soundEnabled)
            } else if store.document.tasks.first(where: { $0.id == id })?.completed == true {
                // Sacar algo de "Hecho" es deshacer: el mismo pop que en la lista.
                SoundEffects.shared.play(.pop, enabled: store.document.soundEnabled)
            }
            withAnimation(.smooth(duration: 0.32)) {
                store.setColumn(column, for: id)
            }
            return true
        } isTargeted: { targeted = $0 }
        .confirmationDialog(clearPrompt, isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Borrar", role: .destructive) {
                SoundEffects.shared.play(.pop, enabled: store.document.soundEnabled)
                withAnimation(.smooth(duration: 0.3)) { store.clearCompleted() }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Se borran para siempre, no sólo de esta columna.")
        }
    }

    private func card(_ task: TodoTask) -> some View {
        TaskCard(task: task, group: store.group(task.groupId),
                 openTask: $openTask,
                 selected: $selected,
                 muted: column == .done,
                 column: column,
                 onEdit: { onEdit(task) })
    }

    /// Limpiar borra TODAS las completadas, no sólo las de hoy: las viejas son
    /// las que se acumulan sin que las veas. El aviso lo dice con números.
    private var clearPrompt: String {
        let total = store.document.tasks.filter(\.completed).count
        let hoy = tasks.count
        return total == hoy
            ? "¿Borrar \(hoy) tarea\(hoy == 1 ? "" : "s") completada\(hoy == 1 ? "" : "s")?"
            : "¿Borrar \(total) completadas? \(hoy) son de hoy."
    }
}

/// Una tarjeta del tablero. Al hacer clic se abre y deja escribir dentro.
struct TaskCard: View {
    let task: TodoTask
    let group: TaskGroup?
    @Binding var openTask: String?
    @Binding var selected: String?
    var muted = false
    /// La columna en la que vive, para poder recolocar lo que le suelten.
    var column: TaskColumn = .pending
    let onEdit: () -> Void

    @Environment(TaskStore.self) private var store
    @State private var draft = ""
    @State private var hovering = false
    /// Algo viene cayendo justo encima: se abre hueco arriba.
    @State private var dropAbove = false
    @FocusState private var writing: Bool
    /// Recién llegada de otra columna: se ilumina un instante.
    @State private var arrived = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.focusTask) private var focusTask
    @Environment(\.taskSelection) private var selection

    private var expanded: Bool { openTask == task.id }
    /// Elegida para moverla junto con otras.
    private var picked: Bool { selection.contains(task.id) }

    private var allStepsDone: Bool {
        !task.subtasks.isEmpty && task.subtasks.allSatisfy(\.done)
    }

    private var arrivalTint: Color {
        group.map { Color.tint($0.color) } ?? Palette.accent
    }
    private var isSelected: Bool { selected == task.id }

    /// De dónde salió, si salió del diario.
    private var originLine: String? {
        guard let id = task.fromNote,
              let nota = store.document.notes.first(where: { $0.id == id })
        else { return nil }
        return "De tu nota del \(DateFormatter.es("d 'de' MMMM").string(from: nota.date))"
    }

    private var accent: Color {
        task.tier.map { Color.tint($0.hex) } ?? Palette.accent
    }

    private var isOverdue: Bool {
        guard let d = task.deadline, !task.completed else { return false }
        return d < HabitDay.key(HabitDay.current())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(task.text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(muted ? Palette.textFaint : Palette.text)
                .strikethrough(muted, color: Palette.textFaint)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)

            if expanded {
                if let origen = originLine {
                    Text(origen)
                        .font(.system(size: 10, design: .serif))
                        .italic()
                        .foregroundStyle(Palette.textFaint)
                }
                notesEditor
                SubtaskList(task: task)
                Divider().overlay(Palette.hairlineFaint)
                TaskOptionsRow(task: task)
            } else if !task.notes.isEmpty {
                Text(task.notes)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.textFaint)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Sin tipo, los tres van en su propia fila y con nombre: al lado
            // de la fecha no entraban.
            if task.tier == nil && !muted && !selection.isActive {
                QuickTierButtons(taskId: task.id)
            }

            if group != nil || task.deadline != nil || task.staleDays() != nil
                || !task.subtasks.isEmpty || task.repeats != nil {
                HStack(spacing: 6) {
                    if task.repeats != nil {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Palette.textFaint)
                            .help(task.repeats?.label ?? "")
                    }
                    if let group {
                        GroupTag(group: group).opacity(muted ? 0.65 : 1)
                    }
                    if !task.subtasks.isEmpty && !expanded {
                        SubtaskProgress(subtasks: task.subtasks)
                    }
                    Spacer(minLength: 4)
                    if let dias = task.staleDays(), !muted {
                        StaleChip(days: dias)
                    }
                    if let deadline = task.deadline, !muted {
                        DeadlineChip(deadline: deadline)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(muted ? Palette.nested : Palette.surfaceRaised,
                    in: RoundedRectangle(cornerRadius: Radius.control))
        .overlay(alignment: .leading) {
            // La barra de prioridad, en el borde de la tarjeta.
            if let tier = task.tier {
                UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: 10)
                    .fill(Color.tint(tier.hex).opacity(muted ? 0.4 : tier == .key ? 1 : 0.6))
                    .frame(width: 3)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: Radius.control)
            .stroke(picked ? Palette.accent
                    : isSelected ? Palette.accent.opacity(0.7)
                    : hovering ? Palette.hairline : Palette.hairlineFaint,
                    lineWidth: isSelected || picked ? 1.5 : 1))
        .background(picked ? Palette.accent.opacity(0.08) : .clear,
                    in: RoundedRectangle(cornerRadius: Radius.control))
        .overlay(alignment: .topTrailing) {
            if selection.isActive {
                SelectionMark(isOn: picked)
                    .padding(8)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .shadow(color: Palette.cardShadowSoft, radius: hovering ? 6 : 2, y: 1)
        // Al llegar a una columna nueva, una estela del color de su grupo
        // que se apaga.
        .shadow(color: arrived ? arrivalTint.opacity(0.55) : .clear, radius: arrived ? 16 : 0)
        .overlay(RoundedRectangle(cornerRadius: Radius.control)
            .stroke(arrivalTint.opacity(arrived ? 0.7 : 0), lineWidth: 1.5))
        .onAppear {
            guard let movida = store.lastMoved, movida.id == task.id,
                  Date().timeIntervalSince(movida.at) < 1.5 else { return }
            arrived = true
            withAnimation(.easeOut(duration: 1.1).delay(0.25)) { arrived = false }
        }
        // Al terminar el último paso, la tarjeta late una vez.
        .keyframeAnimator(initialValue: 1.0, trigger: reduceMotion ? false : allStepsDone) { vista, escala in
            vista.scaleEffect(escala)
        } keyframes: { _ in
            SpringKeyframe(allStepsDone ? 1.035 : 1.0, duration: 0.16)
            SpringKeyframe(1.0, duration: 0.35, spring: .bouncy)
        }
        // Mientras algo viene cayendo encima, la tarjeta baja y le abre lugar.
        .padding(.top, dropAbove ? 16 : 0)
        .overlay(alignment: .top) {
            // La línea marca dónde va a caer, que es lo único que hace falta
            // saber mientras arrastras.
            if dropAbove {
                Capsule().fill(Palette.accent)
                    .frame(height: 3)
                    .offset(y: 5)
                    .transition(.opacity)
            }
        }
        .dropDestination(for: String.self) { ids, _ in
            guard let arrastrada = ids.first, arrastrada != task.id else { return false }
            withAnimation(.smooth(duration: 0.28)) {
                // Soltarla junto a otra la deja en la sección de esa otra.
                if let t = task.tier, column != .done,
                   store.document.tasks.first(where: { $0.id == arrastrada })?.tier != t {
                    store.modify(arrastrada) { $0.tier = t }
                }
                if store.document.tasks.first(where: { $0.id == arrastrada })?.column == column {
                    store.reorder(arrastrada, before: task.id, in: column)
                } else {
                    if column == .done {
                        SoundEffects.shared.play(.bell, enabled: store.document.soundEnabled)
                    }
                    store.setColumn(column, for: arrastrada, before: task.id)
                }
            }
            return true
        } isTargeted: { dropAbove = $0 }
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: dropAbove)
        .contentShape(RoundedRectangle(cornerRadius: Radius.control))
        .onHover { hovering = $0 }
        .onTapGesture {
            if selection.handleTap(task.id) { return }
            selected = task.id
            toggleExpanded()
        }
        // Se puede cerrar desde fuera (un clic en el fondo, otra tarjeta), así
        // que la nota se guarda al cerrarse, no en el botón.
        .onChange(of: expanded) { _, abierta in
            if abierta {
                draft = task.notes
                writing = true
            } else {
                store.setNotes(draft.trimmingCharacters(in: .whitespacesAndNewlines),
                               for: task.id)
            }
        }
        .contextMenu {
            Button("Editar…", action: onEdit)
            Button(expanded ? "Cerrar nota" : "Escribir dentro") { toggleExpanded() }
            if !task.completed {
                Button("Enfocar") { focusTask(task.id) }
            }
            Divider()
            SelectionMenuItems(taskId: task.id)
            Divider()
            ForEach(TaskColumn.allCases, id: \.self) { c in
                if c != task.column {
                    Button("Mover a \(c.label)") {
                        withAnimation(.smooth(duration: 0.32)) { store.setColumn(c, for: task.id) }
                    }
                }
            }
            Divider()
            Button("Borrar", role: .destructive) {
                SoundEffects.shared.play(.pop, enabled: store.document.soundEnabled)
                withAnimation(.smooth(duration: 0.25)) { store.removeTask(task.id) }
            }
        }
        .draggable(task.id) {
            // Lo que se ve mientras arrastras: la tarjeta levantada, ya sin
            // el detalle de adentro.
            Text(task.text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.text)
                .lineLimit(2)
                .padding(12)
                .frame(maxWidth: 240, alignment: .leading)
                .background(muted ? Palette.nested : Palette.surfaceRaised,
                    in: RoundedRectangle(cornerRadius: Radius.control))
                .overlay(RoundedRectangle(cornerRadius: Radius.control).stroke(accent.opacity(0.5), lineWidth: 1.5))
                // Levantada: con sombra y un poco inclinada, como una tarjeta
                // de verdad entre los dedos.
                .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
                .rotationEffect(.degrees(reduceMotion ? 0 : -2.5))
                .padding(18)
        }
        // Entra y sale con una caída corta: al soltarla en Hecho, la tarjeta
        // se encoge y se apaga en lugar de desaparecer de golpe.
        .transition(.asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.96)),
            removal: .opacity.combined(with: .scale(scale: 0.92))
        ))
        .animation(.smooth(duration: 0.2), value: hovering)
    }

    private var notesEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                if draft.isEmpty {
                    Text("Escribe aquí")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.textFaint.opacity(0.6))
                        .padding(.top, 6)
                        .padding(.leading, 4)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $draft)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.text)
                    .scrollContentBackground(.hidden)
                    .focused($writing)
                    .frame(height: 74)
            }
            .padding(.horizontal, 4)
            .background(Palette.inputBackground, in: RoundedRectangle(cornerRadius: Radius.inner))
            .overlay(RoundedRectangle(cornerRadius: Radius.inner).stroke(Palette.hairlineFaint, lineWidth: 1))

            HStack(spacing: 10) {
                Spacer()
                Button("Listo") { closeNotes() }
                    .buttonStyle(.pressable)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Palette.accent)
            }
        }
    }

    private func toggleExpanded() {
        withAnimation(.smooth(duration: 0.22)) {
            openTask = expanded ? nil : task.id
        }
    }

    private func closeNotes() {
        withAnimation(.smooth(duration: 0.22)) { openTask = nil }
    }
}

/// La etiqueta del grupo al que pertenece la tarea.
struct GroupTag: View {
    let group: TaskGroup

    var body: some View {
        let tint = Color.tint(group.color)
        HStack(spacing: 4) {
            Circle().fill(tint).frame(width: 4, height: 4)
            Text(group.name)
                .font(.system(size: 9, weight: .bold))
                .tracking(0.4)
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 6)
        .frame(height: 17)
        .background(Capsule().fill(tint.opacity(0.11)))
    }
}


/// Los mismos ajustes que al crear una tarea, pero sobre una que ya existe.
/// Viven dentro de la tarjeta abierta: si la abriste para escribirle, también
/// vas a querer marcarla o moverla de grupo sin abrir otra cosa.
struct TaskOptionsRow: View {
    let task: TodoTask

    @Environment(TaskStore.self) private var store

    private var deadline: Binding<Date?> {
        Binding(
            get: { task.deadline.map(FinDate.date) },
            set: { nueva in
                store.modify(task.id) { $0.deadline = nueva.map(HabitDay.key) }
            }
        )
    }

    private var groupId: Binding<String?> {
        Binding(
            get: { task.groupId },
            set: { nuevo in store.modify(task.id) { $0.groupId = nuevo } }
        )
    }

    var body: some View {
        HStack(spacing: 4) {
            Spacer(minLength: 0)
            TierOptions(tier: task.tier) { t in
                withAnimation(.smooth(duration: 0.3)) { store.modify(task.id) { $0.tier = t } }
            }
            Rectangle().fill(Palette.hairlineFaint)
                .frame(width: 1, height: 14)
                .padding(.horizontal, 4)
            DeadlineField(date: deadline)
            GroupPicker(groupId: groupId, groups: store.document.groups)
            // Un toque cambia cada cuánto vuelve: nunca, día, semana, mes.
            FlatOption(label: task.repeats?.label ?? "Repetir",
                       isSelected: task.repeats != nil,
                       icon: "arrow.clockwise") {
                store.modify(task.id) { $0.repeats = nextRepeat(after: task.repeats) }
            }
            .help("Al completarla, vuelve sola con la fecha siguiente")
            Spacer(minLength: 0)
        }
        .frame(height: 34)
    }

    private func nextRepeat(after r: TaskRepeat?) -> TaskRepeat? {
        switch r {
        case nil:      return .daily
        case .daily:   return .weekly
        case .weekly:  return .monthly
        case .monthly: return nil
        }
    }
}


/// La fecha de una tarea, legible de un vistazo. Antes era texto gris del
/// mismo peso que todo lo demás, y en un tablero "vence hoy" y "vencida"
/// tienen que gritar.
struct DeadlineChip: View {
    let deadline: String

    private enum Urgency { case overdue, today, tomorrow, later }

    private var urgency: Urgency {
        let hoy = HabitDay.key(HabitDay.current())
        let mañana = HabitDay.key(HabitDay.adding(1, to: HabitDay.current()))
        if deadline < hoy { return .overdue }
        if deadline == hoy { return .today }
        if deadline == mañana { return .tomorrow }
        return .later
    }

    private var label: String {
        switch urgency {
        case .overdue:  return "Vencida"
        case .today:    return "Hoy"
        case .tomorrow: return "Mañana"
        case .later:    return DateFormatter.es("d MMM").string(from: FinDate.date(deadline))
        }
    }

    private var tint: Color {
        switch urgency {
        case .overdue:  return Palette.negative
        case .today:    return Palette.warning
        case .tomorrow: return Palette.accent
        case .later:    return Palette.textFaint
        }
    }

    var body: some View {
        Text(label)
            .font(.system(size: 9, weight: .bold))
            .tracking(0.4)
            .textCase(.uppercase)
            .foregroundStyle(urgency == .later ? Palette.textFaint : tint)
            .padding(.horizontal, 6)
            .frame(height: 17)
            .background(
                Capsule().fill(urgency == .later ? .clear : tint.opacity(0.13))
            )
            .help(DateFormatter.es("EEEE d 'de' MMMM").string(from: FinDate.date(deadline)))
    }
}


/// Los pasos de una tarea, dentro de la tarjeta abierta.
struct SubtaskList: View {
    let task: TodoTask

    @Environment(TaskStore.self) private var store
    @State private var nuevo = ""
    @State private var hovering: String?
    @FocusState private var escribiendo: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(task.subtasks) { paso in
                HStack(spacing: 8) {
                    Button { toggle(paso) } label: {
                        Image(systemName: paso.done ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 12))
                            .foregroundStyle(paso.done ? Palette.positive : Palette.textFaint)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)

                    Text(paso.text)
                        .font(.system(size: 12))
                        .foregroundStyle(paso.done ? Palette.textFaint : Palette.text)
                        .strikethrough(paso.done, color: Palette.textFaint)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 4)

                    if hovering == paso.id {
                        Button { remove(paso) } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(Palette.textFaint)
                                .frame(width: 14, height: 14)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.pressable)
                    }
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
                .onHover { hovering = $0 ? paso.id : (hovering == paso.id ? nil : hovering) }
            }

            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(escribiendo ? Palette.accent : Palette.textFaint)
                    .frame(width: 12)
                ZStack(alignment: .leading) {
                    if nuevo.isEmpty {
                        Text(task.subtasks.isEmpty ? "Dividir en pasos" : "Añadir paso")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.textFaint.opacity(0.8))
                            .allowsHitTesting(false)
                    }
                    TextField("", text: $nuevo)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.text)
                        .focused($escribiendo)
                        .onSubmit(add)
                }
            }
            .padding(.vertical, 2)
        }
        .animation(.smooth(duration: 0.2), value: task.subtasks)
    }

    /// Enter añade y deja el cursor ahí: los pasos se escriben de corrido.
    private func add() {
        let texto = nuevo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !texto.isEmpty else { return }
        store.modify(task.id) { $0.subtasks.append(Subtask(text: texto)) }
        nuevo = ""
        escribiendo = true
    }

    private func toggle(_ paso: Subtask) {
        store.modify(task.id) { t in
            var pasos = t.subtasks
            guard let i = pasos.firstIndex(where: { $0.id == paso.id }) else { return }
            pasos[i].done.toggle()
            t.subtasks = pasos
        }
        if !paso.done {
            SoundEffects.shared.play(.key, enabled: store.document.soundEnabled)
        }
    }

    private func remove(_ paso: Subtask) {
        store.modify(task.id) { t in t.subtasks.removeAll { $0.id == paso.id } }
    }
}

/// Cuánto va de una tarea con pasos, para la tarjeta cerrada.
struct SubtaskProgress: View {
    let subtasks: [Subtask]

    private var hechos: Int { subtasks.filter(\.done).count }

    var body: some View {
        HStack(spacing: 5) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.fill(0.10))
                    Capsule().fill(Palette.positive.opacity(0.8))
                        .frame(width: geo.size.width * CGFloat(hechos) / CGFloat(max(subtasks.count, 1)))
                }
            }
            .frame(width: 34, height: 3)
            .animation(.spring(response: 0.45, dampingFraction: 0.7), value: hechos)
            Text("\(hechos)/\(subtasks.count)")
                .contentTransition(.numericText())
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(hechos == subtasks.count ? Palette.positive : Palette.textFaint)
        }
        .help("\(hechos) de \(subtasks.count) pasos hechos")
    }
}


// MARK: - Enfocar

/// Abrir una tarea en foco, desde cualquier tarjeta.
private struct FocusTaskKey: EnvironmentKey {
    static let defaultValue: (String) -> Void = { _ in }
}

extension EnvironmentValues {
    var focusTask: (String) -> Void {
        get { self[FocusTaskKey.self] }
        set { self[FocusTaskKey.self] = newValue }
    }
}

/// Una sola tarea en el centro, el resto del tablero desenfocado detrás.
///
/// Cuenta el tiempo hacia arriba, no hacia abajo: una cuenta atrás es una
/// fecha límite más, y esto es para quedarse, no para correr.
struct FocusTaskView: View {
    let taskId: String
    let onClose: () -> Void

    @Environment(TaskStore.self) private var store
    @State private var started = Date()
    @State private var done = false

    private var task: TodoTask? { store.document.tasks.first { $0.id == taskId } }

    var body: some View {
        if let task {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("En foco").microLabelStyle(Palette.accent, size: 10)
                    Spacer()
                    TimelineView(.periodic(from: started, by: 1)) { ctx in
                        Text(elapsed(ctx.date))
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Palette.textFaint)
                            .contentTransition(.numericText())
                    }
                }
                Text(task.text)
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(done ? Palette.textFaint : Palette.text)
                    .animatedStrike(done, color: Palette.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
                if !task.notes.isEmpty {
                    Text(task.notes)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                SubtaskList(task: task)
                HStack(spacing: 16) {
                    Button {
                        SoundEffects.shared.play(.bell, enabled: store.document.soundEnabled)
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { done = true }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                            withAnimation(.smooth(duration: 0.32)) {
                                store.setColumn(.done, for: task.id)
                            }
                            onClose()
                        }
                    } label: {
                        HStack(spacing: 8) {
                            DrawnCheck(checked: done, size: 16, tint: Palette.positive)
                            Text("Hecho").font(.system(size: 12, weight: .bold))
                        }
                        .foregroundStyle(Palette.positive)
                        .padding(.horizontal, 16).frame(height: 36)
                        .background(Capsule().fill(Palette.positive.opacity(0.12)))
                    }
                    .buttonStyle(.pressable)
                    Button("Salir", action: onClose)
                        .buttonStyle(.pressable)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.textMuted)
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                }
            }
            .padding(30)
            .frame(maxWidth: 560)
            .background(RoundedRectangle(cornerRadius: Radius.panel).fill(Palette.surfaceRaised))
            .overlay(RoundedRectangle(cornerRadius: Radius.panel).stroke(Palette.accent.opacity(0.35), lineWidth: 1))
            .shadow(color: .black.opacity(0.4), radius: 40, y: 20)
            .padding(24)
            .sensoryFeedback(.success, trigger: done) { _, ahora in ahora }
            .onAppear {
                // Enfocar algo pendiente es empezarlo.
                if task.column == .pending { store.setColumn(.doing, for: task.id) }
            }
        }
    }

    private func elapsed(_ now: Date) -> String {
        let s = Int(now.timeIntervalSince(started))
        return s < 3600 ? String(format: "%d:%02d", s / 60, s % 60)
                        : String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
    }
}
