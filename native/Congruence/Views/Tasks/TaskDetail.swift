import SwiftUI

/// El detalle de una tarea, al costado de la lista (en el iPhone, en una
/// hoja). Todo se guarda al momento: no hay botón de guardar.
struct TaskDetail: View {
    let taskId: String
    /// La tarea que pidió "Convertir en hábito" desde el clic derecho: al
    /// abrirse, el detalle muestra el cuadro directamente.
    @Binding var pendingConvert: String?
    let onClose: () -> Void

    @Environment(DiaryStore.self) private var store
    @Environment(HabitStore.self) private var habits

    @State private var title = ""
    @State private var notes = ""
    @State private var picking = false
    @State private var pickedDay = Date()
    @State private var converting = false

    private var task: TodoTask? { store.tasks.first { $0.id == taskId } }

    var body: some View {
        if let task {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    topBar(task)
                    TextField("Tarea", text: $title, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(Palette.text)
                        .onChange(of: title) { _, nuevo in
                            let t = nuevo.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !t.isEmpty else { return }
                            store.updateTask(taskId) { $0.text = t }
                        }
                    chips(task)
                    Divider().overlay(Palette.hairlineFaint)
                    ZStack(alignment: .topLeading) {
                        if notes.isEmpty {
                            Text("Notas…")
                                .font(.system(size: 13))
                                .foregroundStyle(Palette.textFaint)
                                .padding(.top, 1)
                                .allowsHitTesting(false)
                        }
                        TextEditor(text: $notes)
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.text)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 120)
                            .padding(.leading, -5)
                            .onChange(of: notes) { _, nuevo in
                                store.updateTask(taskId) { $0.notes = nuevo }
                            }
                    }
                    Divider().overlay(Palette.hairlineFaint)
                    actions(task)
                }
                .padding(20)
            }
            .onAppear { load(task); checkConvert() }
            .onChange(of: taskId) { load(self.task); checkConvert() }
            .onChange(of: pendingConvert) { checkConvert() }
            .onEscape(onClose)
        }
    }

    private func checkConvert() {
        guard pendingConvert == taskId else { return }
        pendingConvert = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { converting = true }
    }

    private func load(_ t: TodoTask?) {
        title = t?.text ?? ""
        notes = t?.notes ?? ""
        pickedDay = t?.deadline.map(FinDate.date) ?? HabitDay.current()
    }

    private func topBar(_ task: TodoTask) -> some View {
        HStack {
            Button {
                withAnimation(.smooth(duration: 0.25)) { store.toggleTask(taskId) }
            } label: {
                Label(task.completed ? "Hecha" : "Marcar hecha",
                      systemImage: task.completed ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(task.completed ? Palette.accent : Palette.textMuted)
            }
            .buttonStyle(.pressable)
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.textMuted)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Palette.fill(0.05)))
            }
            .buttonStyle(.pressable)
            .help("Cerrar (Esc)")
        }
    }

    // MARK: - Pastillas

    private func chips(_ task: TodoTask) -> some View {
        FlowRow(spacing: 6) {
            Menu {
                TaskDateMenu(task: task)
                Divider()
                Button("Elegir día…") { picking = true }
            } label: {
                pill(task.someday ? "Algún día" : (task.deadline.map { TaskDateLabel.text($0) } ?? "Fecha"),
                     symbol: "calendar", on: task.deadline != nil || task.someday)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .popover(isPresented: $picking) {
                VStack(spacing: 10) {
                    DatePicker("", selection: $pickedDay, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .labelsHidden()
                    Button("Listo") {
                        store.setDate(HabitDay.key(pickedDay), for: taskId)
                        picking = false
                    }
                    .buttonStyle(.pressable)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                }
                .padding(14)
            }

            Menu {
                Button("Sin hora") { store.updateTask(taskId, "Cambiar hora") { $0.time = nil } }
                Divider()
                ForEach(["08:00", "09:00", "10:00", "12:00", "15:00", "17:00", "19:00", "21:00"], id: \.self) { h in
                    Button(h) {
                        store.updateTask(taskId, "Cambiar hora") { t in
                            t.time = h
                            if t.deadline == nil { t.deadline = HabitDay.key(HabitDay.current()); t.someday = false }
                        }
                    }
                }
            } label: {
                pill(task.time ?? "Hora", symbol: "clock", on: task.time != nil)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()

            Button {
                store.updateTask(taskId, "Importante") { $0.important.toggle() }
            } label: {
                pill("Importante", symbol: "exclamationmark", on: task.important, tint: Palette.warning)
            }
            .buttonStyle(.pressable)

            if !store.groups.isEmpty {
                Menu {
                    Button("Ninguno") { store.updateTask(taskId, "Mover a grupo") { $0.groupId = nil } }
                    Divider()
                    ForEach(store.groups) { g in
                        Button(g.name) { store.updateTask(taskId, "Mover a grupo") { $0.groupId = g.id } }
                    }
                } label: {
                    pill(store.group(task.groupId)?.name ?? "Grupo", symbol: "folder",
                         on: task.groupId != nil, tint: store.group(task.groupId).map { Color.tint($0.color) } ?? Palette.accent)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            }
        }
    }

    private func pill(_ text: String, symbol: String, on: Bool, tint: Color = Palette.accent) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
            Text(text).font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(on ? tint : Palette.textMuted)
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(Capsule().fill(on ? tint.opacity(0.12) : Palette.fill(0.04)))
        .overlay(Capsule().stroke(on ? tint.opacity(0.3) : Palette.hairlineFaint, lineWidth: 1))
        .contentShape(Capsule())
    }

    // MARK: - Acciones

    private func actions(_ task: TodoTask) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if task.habitId == nil {
                actionButton("Convertir en hábito…", symbol: "arrow.triangle.2.circlepath") { converting = true }
                    .popover(isPresented: $converting) {
                        ConvertToHabit(taskId: taskId, title: task.text) { converting = false }
                    }
            } else {
                Text("Ya es un hábito en Hábitos.")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.textFaint)
                    .padding(.vertical, 6)
            }
            actionButton("Eliminar", symbol: "trash", tint: Palette.negative) {
                onClose()
                withAnimation(.smooth(duration: 0.2)) { store.removeTask(taskId) }
            }
        }
    }

    private func actionButton(_ label: String, symbol: String, tint: Color = Palette.textMuted,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tint)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 7)
                .padding(.horizontal, 8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .hoverHighlight(Radius.inner)
    }
}

/// El cuadro chico para pasar una tarea a Hábitos.
struct ConvertToHabit: View {
    let taskId: String
    let title: String
    let onDone: () -> Void

    @Environment(DiaryStore.self) private var store
    @Environment(HabitStore.self) private var habits
    @State private var weekly = 7
    @State private var pillar: PillarId?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Convertir en hábito")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Palette.text)
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(Palette.textMuted)
                .lineLimit(2)
            VStack(alignment: .leading, spacing: 6) {
                Text("Cuántas veces por semana")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.textMuted)
                HStack(spacing: 4) {
                    ForEach(1...7, id: \.self) { n in
                        Chip(label: n == 7 ? "Diario" : "\(n)", isSelected: weekly == n) { weekly = n }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Pilar")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.textMuted)
                FlowRow(spacing: 4) {
                    ForEach(PillarId.allCases) { p in
                        Chip(label: p.label, isSelected: pillar == p) { pillar = pillar == p ? nil : p }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancelar", action: onDone)
                    .buttonStyle(.pressable)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.textMuted)
                Button("Crear hábito") {
                    store.convertToHabit(taskId, weekly: weekly, pillar: pillar, habits: habits)
                    SoundEffects.shared.play(.bell, enabled: store.document.soundEnabled)
                    onDone()
                }
                .buttonStyle(.pressable)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Palette.accent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 320)
    }
}

/// Una fila que salta de línea cuando no entra.
struct FlowRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ancho = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, alto: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let t = s.sizeThatFits(.unspecified)
            if x > 0 && x + t.width > ancho { x = 0; y += alto + spacing; alto = 0 }
            x += t.width + spacing
            alto = max(alto, t.height)
            maxX = max(maxX, x - spacing)
        }
        return CGSize(width: min(maxX, ancho), height: y + alto)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, alto: CGFloat = 0
        for s in subviews {
            let t = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + t.width > bounds.maxX { x = bounds.minX; y += alto + spacing; alto = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(t))
            x += t.width + spacing
            alto = max(alto, t.height)
        }
    }
}
