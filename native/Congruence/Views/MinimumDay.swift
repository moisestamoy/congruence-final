import SwiftUI

/// La línea bajo "Cómo llegas hoy": ofrece el día de mínimos cuando el cuerpo
/// llega en rojo, y mientras está activo deja volver al día normal.
struct MinimumDayBar: View {
    let active: Bool
    let onStart: () -> Void
    let onEnd: () -> Void
    let onEdit: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: active ? "leaf.fill" : "leaf")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(active ? Palette.positive : Palette.textMuted)
            if active {
                Text("Día de mínimos")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.text)
                Spacer(minLength: 6)
                Button("Volver al día normal", action: onEnd)
                    .buttonStyle(.pressable)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.accent)
            } else {
                Button(action: onStart) {
                    Text("Hacer de hoy un día de mínimos")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .padding(.horizontal, 14)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: Radius.row).fill(Palette.nested))
        .overlay(RoundedRectangle(cornerRadius: Radius.row).stroke(Palette.hairlineFaint, lineWidth: 1))
        .contextMenu { Button("Editar esenciales…", action: onEdit) }
    }
}

/// Qué hábitos se piden aun en un día malo. Se elige una vez y se recuerda.
struct MinimumDaySheet: View {
    let day: String
    @Environment(HabitStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var essentials: Set<String> = []

    private var active: Bool { store.isMinimumDay(on: day) }

    var body: some View {
        SheetShell(title: "Día de mínimos", canSave: true, onCancel: { dismiss() }, onSave: save,
                   confirmLabel: active ? "Guardar" : "Empezar") {
            VStack(alignment: .leading, spacing: 16) {
                Text("Marca lo esencial. Hoy sólo se pide eso; el resto queda en descanso y no baja tu estabilidad ni corta la racha.")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.textMuted)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(spacing: 0) {
                    ForEach(store.habits) { habit in
                        Toggle(isOn: Binding(
                            get: { essentials.contains(habit.id) },
                            set: { if $0 { essentials.insert(habit.id) } else { essentials.remove(habit.id) } }
                        )) {
                            HStack(spacing: 8) {
                                if let icon = habit.icon, !icon.isEmpty { Text(icon).font(.system(size: 14)) }
                                Text(habit.title.unshouted)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Palette.text)
                                    .lineLimit(1)
                            }
                        }
                        .toggleStyle(.switch)
                        .tint(Palette.accent)
                        .padding(.vertical, 9)
                        if habit.id != store.habits.last?.id {
                            Divider().overlay(Palette.hairlineFaint)
                        }
                    }
                }

                Text("Se recuerda para la próxima vez.")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.textFaint)
            }
        }
        .sheetWidth(420)
        .onAppear { essentials = Set(store.habits.filter(\.isEssential).map(\.id)) }
    }

    private func save() {
        store.setEssentials(essentials)
        // Si ya estaba activo, se rehace con la lista nueva.
        if active { store.endMinimumDay(on: day) }
        store.startMinimumDay(on: day)
        dismiss()
    }
}
