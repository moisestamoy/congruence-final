import SwiftUI

/// Una tarea: el nombre arriba y, abajo en gris, cuándo y de qué grupo. Los
/// botones aparecen al pasar el puntero; quieta, la fila es sólo texto.
struct TaskRow: View {
    let task: TodoTask
    let group: TaskGroup?
    let isSelected: Bool
    let onToggle: () -> Void
    let onSelect: () -> Void
    let onOpen: () -> Void
    var onConvert: () -> Void = {}

    @Environment(DiaryStore.self) private var store
    @Environment(\.isCompact) private var isCompact
    @State private var hovering = false

    private var overdue: Bool {
        !task.completed && TaskBucket.of(task) == .overdue
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button(action: onToggle) {
                ZStack {
                    Circle()
                        .stroke(task.completed ? Palette.accent : Palette.hairline, lineWidth: 1.5)
                    if task.completed {
                        Circle().fill(Palette.accent)
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Palette.onAccent)
                    }
                }
                .frame(width: 18, height: 18)
                .padding(.top, 1)
                .contentShape(Circle().inset(by: -6))
            }
            .buttonStyle(.pressable)
            .accessibilityLabel(task.completed ? "Marcar pendiente" : "Marcar hecha")

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if task.important {
                        Text("!")
                            .font(.system(size: 13, weight: .heavy))
                            .foregroundStyle(Palette.warning)
                    }
                    Text(task.text)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(task.completed ? Palette.textFaint : Palette.text)
                        .lineLimit(2)
                        .animatedStrike(task.completed, color: Palette.textFaint)
                }
                if let detalle {
                    Text(detalle)
                        .font(.system(size: 12))
                        .foregroundStyle(overdue ? Palette.negative : Palette.textFaint)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if hovering && !isCompact {
                HStack(spacing: 4) {
                    Menu {
                        TaskDateMenu(task: task)
                    } label: {
                        icon("calendar")
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Fecha")
                    Button(action: onOpen) { icon("chevron.right") }
                        .buttonStyle(.pressable)
                        .help("Abrir")
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: Radius.row)
                .fill(isSelected ? Palette.fill(0.06) : (hovering ? Palette.fill(0.03) : .clear))
        )
        .contentShape(RoundedRectangle(cornerRadius: Radius.row))
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
        .onTapGesture(count: 2) { onOpen() }
        .simultaneousGesture(TapGesture().onEnded {
            if isCompact { onOpen() } else { onSelect() }
        })
        .contextMenu {
            Button(task.completed ? "Marcar pendiente" : "Marcar hecha", action: onToggle)
            Divider()
            TaskDateMenu(task: task)
            Divider()
            Button(task.important ? "Quitar importante" : "Importante") {
                store.updateTask(task.id, "Importante") { $0.important.toggle() }
            }
            if !store.groups.isEmpty {
                Menu("Mover a grupo") {
                    Button("Ninguno") { store.updateTask(task.id, "Mover a grupo") { $0.groupId = nil } }
                    Divider()
                    ForEach(store.groups) { g in
                        Button(g.name) { store.updateTask(task.id, "Mover a grupo") { $0.groupId = g.id } }
                    }
                }
            }
            Divider()
            Button("Convertir en hábito…", action: onConvert)
            Button("Abrir", action: onOpen)
            Divider()
            Button("Eliminar", role: .destructive) {
                withAnimation(.smooth(duration: 0.2)) { store.removeTask(task.id) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Palette.textMuted)
            .frame(width: 24, height: 24)
            .background(Circle().fill(Palette.fill(0.05)))
            .contentShape(Circle())
    }

    /// "Mañana · 10:00 · Casa".
    private var detalle: String? {
        var partes: [String] = []
        if task.someday { partes.append("Algún día") }
        if let d = task.deadline, !task.completed {
            let nombre = TaskDateLabel.text(d)
            // En "Hoy" ya se sabe que es hoy: alcanza con la hora.
            if !(nombre == "Hoy" && task.time != nil) { partes.append(nombre) }
        }
        if let h = task.time { partes.append(h) }
        if let g = group { partes.append(g.name) }
        if task.habitId != nil { partes.append("Ahora es un hábito") }
        return partes.isEmpty ? nil : partes.joined(separator: " · ")
    }
}

/// Las fechas rápidas: lo mismo en el clic derecho, en el botón de la fila y
/// en el detalle.
struct TaskDateMenu: View {
    let task: TodoTask
    @Environment(DiaryStore.self) private var store

    var body: some View {
        let hoy = Calendar.current.startOfDay(for: HabitDay.current())
        let dia = { (n: Int) in HabitDay.key(Calendar.current.date(byAdding: .day, value: n, to: hoy)!) }
        let hoyDia = Calendar.current.component(.weekday, from: hoy)   // 1 = domingo
        let lunes = (9 - hoyDia) % 7 == 0 ? 7 : (9 - hoyDia) % 7
        Button("Hoy") { store.setDate(dia(0), for: task.id) }
        Button("Mañana") { store.setDate(dia(1), for: task.id) }
        Button("La semana que viene") { store.setDate(dia(lunes), for: task.id) }
        Button("Algún día") { store.setDate(nil, someday: true, for: task.id) }
        if task.deadline != nil || task.someday {
            Button("Quitar fecha") { store.setDate(nil, for: task.id) }
        }
    }
}
