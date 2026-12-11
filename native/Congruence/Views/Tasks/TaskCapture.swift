import SwiftUI

/// El campo de "Nueva tarea". Mientras escribes muestra debajo lo que
/// entendió, así sabes antes de pulsar Enter si "mañana 10am" quedó como
/// fecha o como texto.
struct TaskCapture: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    let onSubmit: (TaskParse) -> Void

    @Environment(DiaryStore.self) private var store
    @Environment(\.isCompact) private var isCompact

    private var parsed: TaskParse { TaskParse.parse(text, groups: store.groups) }

    var body: some View {
        let p = parsed
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.textFaint)
                    .frame(width: 18, height: 18)
                TextField(isCompact ? "Nueva tarea — \"mañana 10am #casa\""
                                    : "Nueva tarea — \"llamar al contador mañana 10am #casa\"", text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.text)
                    .focused(focused)
                    .onSubmit {
                        onSubmit(p)
                        focused.wrappedValue = true
                    }
                    .onEscape { text = ""; focused.wrappedValue = false }
            }
            if !text.isEmpty && p.understoodSomething {
                Text("→ " + summary(p))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.textMuted)
                    .padding(.leading, 28)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: Radius.row).fill(Palette.inputBackground.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: Radius.row)
            .stroke(focused.wrappedValue ? Palette.accent.opacity(0.4) : Palette.hairlineFaint, lineWidth: 1))
        .animation(.easeOut(duration: 0.15), value: p.understoodSomething && !text.isEmpty)
    }

    private func summary(_ p: TaskParse) -> String {
        var partes: [String] = []
        if p.someday { partes.append("Algún día") }
        if let d = p.deadline { partes.append(TaskDateLabel.text(d)) }
        if let h = p.time { partes.append(h) }
        if let g = store.group(p.groupId) { partes.append(g.name) }
        else if let n = p.newGroupName {
            let existe = store.groups.contains { TaskParse.fold($0.name) == TaskParse.fold(n) }
            partes.append(existe ? n : "\(n) (grupo nuevo)")
        }
        if p.important { partes.append("Importante") }
        return partes.joined(separator: " · ")
    }
}
