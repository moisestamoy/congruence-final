import SwiftUI

/// El diario: lo que escribes de cada día. Tiene su propia página, fuera de
/// Tareas, porque no es algo que se cumple ni se tacha.
struct DiaryView: View {
    @Environment(TaskStore.self) private var store
    @Environment(\.isCompact) private var isCompact
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.phonePlus) private var phonePlus

    /// El día que estás mirando.
    @State private var diaryDay = HabitDay.current()
    /// Hacia dónde gira la hoja al cambiar de día.
    @State private var flipForward = true
    /// Sube cada vez que algo pide escribir; el compositor lo mira para tomar
    /// el foco.
    @State private var noteFocusToken = 0

    private var sideMargin: CGFloat { isCompact ? 18 : 28 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(DateFormatter.es("EEEE, d 'de' MMMM 'de' yyyy").string(from: Date()).sentenceCased)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.textMuted)
                Text("Diario")
                    .font(.system(size: isCompact ? 30 : 34, weight: .black))
                    .tracking(-0.8)
                    .foregroundStyle(Palette.text)
            }
            .frame(maxWidth: 672, alignment: .leading)
            .padding(.horizontal, sideMargin)
            .frame(maxWidth: .infinity)
            .padding(.top, isCompact ? 16 : 28)
            .padding(.bottom, 18)

            Divider().overlay(Palette.hairlineFaint)

            ScrollView {
                page
                    .padding(.vertical, 28)
                    .frame(maxWidth: 672, alignment: .leading)
                    .padding(.horizontal, sideMargin)
                    .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        // El + del teléfono y ⌘N: a escribir en el día de hoy.
        .onChange(of: phonePlus.tick) { write() }
        .background {
            Button("") { write() }
                .keyboardShortcut("n", modifiers: .command)
                .opacity(0)
        }
    }

    private func write() {
        if !isToday { diaryDay = HabitDay.current() }
        noteFocusToken += 1
    }

    private var page: some View {
        let notes = store.notes(on: diaryDay)
        return VStack(alignment: .leading, spacing: 12) {
            diaryHeader

            NoteComposer(day: diaryDay, focusToken: noteFocusToken)

            if notes.isEmpty {
                VStack(spacing: 10) {
                    empty(isToday ? "Nada todavía." : "Ese día no quedó nada escrito.") {
                        noteFocusToken += 1
                    }
                    // Ir de a un día hasta la última nota pueden ser cien
                    // clics, así que el día vacío ofrece el salto.
                    if let anterior = previousDayWithNotes {
                        Button {
                            withAnimation(.smooth(duration: 0.25)) { diaryDay = anterior }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.uturn.backward")
                                    .font(.system(size: 9, weight: .bold))
                                Text("Ir al \(DateFormatter.es("d 'de' MMMM").string(from: anterior))")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundStyle(Palette.accent)
                            .padding(.horizontal, 12)
                            .frame(height: 26)
                            .background(Capsule().fill(Palette.accent.opacity(0.09)))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.pressable)
                    }
                }
                .frame(maxWidth: .infinity)
            } else {
                ForEach(Array(notes.enumerated()), id: \.element.id) { indice, note in
                    NoteCard(note: note)
                        .staggeredAppear(indice)
                        .transition(.asymmetric(
                            insertion: .move(edge: .top).combined(with: .opacity),
                            removal: .opacity.combined(with: .scale(scale: 0.96))))
                }
            }
        }
        .animation(.smooth(duration: 0.22), value: HabitDay.key(diaryDay))
    }

    /// El día anterior más cercano que sí tenga algo escrito.
    private var previousDayWithNotes: Date? {
        let actual = HabitDay.key(diaryDay)
        return store.daysWithNotes().first { HabitDay.key($0) < actual }
    }

    private var isToday: Bool {
        HabitDay.key(diaryDay) == HabitDay.key(HabitDay.current())
    }

    /// El diario va por día. Antes era una pila plana de notas sin tiempo, y
    /// un diario sin días no es un diario: es un cajón.
    private var diaryHeader: some View {
        HStack(spacing: 10) {
            // La fecha gira como la hoja de un calendario de escritorio.
            ZStack(alignment: .leading) {
                (Text(dayLabel)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Palette.text)
                    + Text(isToday ? ", \(DateFormatter.es("d 'de' MMMM").string(from: diaryDay))" : "")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Palette.textFaint))
                    .id(HabitDay.key(diaryDay))
                    .transition(reduceMotion ? .opacity : .pageFlip(forward: flipForward))
            }

            Spacer()

            if !isToday {
                Button("Hoy") { withAnimation { diaryDay = HabitDay.current() } }
                    .buttonStyle(.pressable)
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1)
                    .textCase(.uppercase)
                    .foregroundStyle(Palette.accent)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(Capsule().fill(Palette.accent.opacity(0.1)))
            }

            dayStep(-1, "chevron.left")
            dayStep(1, "chevron.right")
                .disabled(isToday)
                .opacity(isToday ? 0.3 : 1)
        }
        .padding(.bottom, 2)
    }

    private var dayLabel: String {
        if isToday { return "Hoy" }
        let ayer = HabitDay.key(HabitDay.adding(-1, to: HabitDay.current()))
        if HabitDay.key(diaryDay) == ayer { return "Ayer" }
        return DateFormatter.es("EEEE d 'de' MMMM").string(from: diaryDay).sentenceCased
    }

    private func dayStep(_ offset: Int, _ symbol: String) -> some View {
        Button {
            flipForward = offset > 0
            withAnimation(.smooth(duration: 0.45)) {
                diaryDay = HabitDay.adding(offset, to: diaryDay)
            }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Palette.textMuted)
                .frame(width: 26, height: 24)
                .background(Capsule().fill(Palette.fill(0.045)))
                .overlay(Capsule().stroke(Palette.hairlineFaint, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
    }


    private func empty(_ text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 17, weight: .light, design: .serif))
                .italic()
                .foregroundStyle(Palette.textFaint)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 200)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .help("Clic para escribir")
    }
}
