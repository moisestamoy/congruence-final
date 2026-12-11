import SwiftUI

/// Tareas: un campo que entiende lo que escribes, la lista ordenada sola por
/// fecha y, al costado, el detalle de la que elegiste.
struct TasksView: View {
    @Environment(DiaryStore.self) private var store
    @Environment(\.isCompact) private var isCompact
    @Environment(\.phonePlus) private var phonePlus
    @Environment(\.isActiveSection) private var isActive

    @State private var draft = ""
    @FocusState private var captureFocused: Bool
    @FocusState private var listFocused: Bool
    @State private var selected: String?
    /// La del detalle. En la Mac va al costado; en el iPhone, en una hoja.
    @State private var opened: String?
    @State private var showDone = false
    @State private var pendingConvert: String?

    private var sideMargin: CGFloat { isCompact ? 18 : 28 }

    var body: some View {
        let _ = DayClock.shared.stamp
        HStack(spacing: 0) {
            main
            if !isCompact, let id = opened, store.tasks.contains(where: { $0.id == id }) {
                TaskDetail(taskId: id, pendingConvert: $pendingConvert, onClose: { close() })
                    .frame(width: 340)
                    .cardSurface(Radius.panel)
                    .padding(.vertical, 16)
                    .padding(.trailing, 16)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: opened)
        #if os(iOS)
        .sheet(item: Binding(
            get: { isCompact ? opened.map(OpenedTask.init) : nil },
            set: { opened = $0?.id }
        )) { o in
            TaskDetail(taskId: o.id, pendingConvert: $pendingConvert, onClose: { close() })
                .presentationDetents([.medium, .large])
        }
        #endif
        .onChange(of: phonePlus.tick) { captureFocused = true }
        .background {
            Button("") { captureFocused = true }
                .keyboardShortcut("n", modifiers: .command)
                .opacity(0)
        }
    }

    private struct OpenedTask: Identifiable { let id: String }

    private func close() {
        opened = nil
        listFocused = true
    }

    // MARK: - Lista

    private var main: some View {
        let grupos = store.openTasks()
        let orden = TaskBucket.allCases.filter { !(grupos[$0] ?? []).isEmpty }
        let plana = orden.flatMap { grupos[$0] ?? [] }
        return VStack(alignment: .leading, spacing: 0) {
            header
            Divider().overlay(Palette.hairlineFaint)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        TaskCapture(text: $draft, focused: $captureFocused) { parsed in
                            if store.addTask(parsed) != nil {
                                draft = ""
                                SoundEffects.shared.play(.pop, enabled: store.document.soundEnabled)
                            }
                        }
                        if plana.isEmpty {
                            Text("Nada pendiente. Escribe arriba lo que tengas en la cabeza.")
                                .font(.system(size: 13))
                                .foregroundStyle(Palette.textFaint)
                                .padding(.top, 8)
                        }
                        ForEach(orden) { b in
                            section(b, grupos[b] ?? [])
                        }
                        doneSection
                    }
                    .padding(.vertical, 24)
                    .frame(maxWidth: 720, alignment: .leading)
                    .padding(.horizontal, sideMargin)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .focusable(!isCompact)
                .focused($listFocused)
                .focusEffectDisabled()
                .onKeyPress(keys: [.upArrow, .downArrow, .space, .return, .delete, .escape]) { press in
                    handle(press.key, in: plana, proxy: proxy)
                }
            }
        }
    }

    private func handle(_ key: KeyEquivalent, in plana: [TodoTask], proxy: ScrollViewProxy) -> KeyPress.Result {
        let i = plana.firstIndex { $0.id == selected }
        switch key {
        case .downArrow, .upArrow:
            guard !plana.isEmpty else { return .ignored }
            let paso = key == .downArrow ? 1 : -1
            let n = i.map { min(max($0 + paso, 0), plana.count - 1) } ?? 0
            selected = plana[n].id
            proxy.scrollTo(plana[n].id)
            if opened != nil { opened = plana[n].id }
        case .space:
            guard let id = selected else { return .ignored }
            withAnimation(.smooth(duration: 0.25)) { store.toggleTask(id) }
        case .return:
            guard let id = selected else { return .ignored }
            opened = id
        case .delete:
            guard let id = selected, let i else { return .ignored }
            let siguiente = plana.indices.contains(i + 1) ? plana[i + 1].id
                : (i > 0 ? plana[i - 1].id : nil)
            withAnimation(.smooth(duration: 0.2)) { store.removeTask(id) }
            if opened == id { opened = nil }
            selected = siguiente
        case .escape:
            if opened != nil { opened = nil } else { selected = nil }
        default:
            return .ignored
        }
        return .handled
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(DateFormatter.es("EEEE, d 'de' MMMM 'de' yyyy").string(from: Date()).sentenceCased)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.textMuted)
            Text("Tareas")
                .font(.system(size: isCompact ? 30 : 34, weight: .bold))
                .tracking(-0.8)
                .foregroundStyle(Palette.text)
        }
        .frame(maxWidth: 720, alignment: .leading)
        .padding(.horizontal, sideMargin)
        .frame(maxWidth: .infinity)
        .padding(.top, isCompact ? 16 : 28)
        .padding(.bottom, 18)
    }

    private func section(_ bucket: TaskBucket, _ items: [TodoTask]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(bucket.label)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(bucket == .overdue ? Palette.negative : Palette.text)
                Text("\(items.count)")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(Palette.textFaint)
            }
            .padding(.leading, 6)
            .padding(.bottom, 4)
            ForEach(items) { t in row(t) }
        }
    }

    private func row(_ t: TodoTask) -> some View {
        TaskRow(task: t,
                group: store.group(t.groupId),
                isSelected: selected == t.id || opened == t.id,
                onToggle: { withAnimation(.smooth(duration: 0.25)) { store.toggleTask(t.id) } },
                onSelect: { selected = t.id; listFocused = true },
                onOpen: { selected = t.id; opened = t.id },
                onConvert: { selected = t.id; pendingConvert = t.id; opened = t.id })
            .id(t.id)
    }

    @ViewBuilder
    private var doneSection: some View {
        let hechas = store.doneTasks()
        if !hechas.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Button {
                    withAnimation(.smooth(duration: 0.25)) { showDone.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .rotationEffect(.degrees(showDone ? 90 : 0))
                        Text("Hechas")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(Palette.textMuted)
                    .padding(.leading, 6)
                    .padding(.bottom, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                if showDone {
                    ForEach(hechas) { t in row(t) }
                }
            }
        }
    }
}
