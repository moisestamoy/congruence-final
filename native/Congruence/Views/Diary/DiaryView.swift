import SwiftUI

/// El diario: lo que escribes de cada día. No es algo que se cumple ni se tacha.
struct DiaryView: View {
    @Environment(DiaryStore.self) private var store
    @Environment(HabitStore.self) private var habits
    /// La invitación a volverlo hábito se ofrece una vez.
    @AppStorage("diary.habitOffer.dismissed") private var offerDismissed = false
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
        // Depende del día: si cambia con la app abierta, se vuelve a dibujar.
        let _ = DayClock.shared.stamp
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
                VStack(alignment: .leading, spacing: 18) {
                    page
                    if habits.diaryHabit == nil && !offerDismissed { habitOffer }
                }
                    .padding(.vertical, 28)
                    .frame(maxWidth: 672, alignment: .leading)
                    .padding(.horizontal, sideMargin)
                    .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        // El + del teléfono y ⌘N: a escribir en el día de hoy.
        .onChange(of: phonePlus.tick) { write() }
        // Día nuevo con el Diario abierto: si estabas en hoy, sigues en hoy.
        .onChange(of: DayClock.shared.habitDay) { antes, _ in
            if HabitDay.key(diaryDay) == antes { diaryDay = HabitDay.current() }
        }
        // Vienes de tocar el hábito del Diario: el cursor ya te espera.
        .onAppear {
            guard UserDefaults.standard.bool(forKey: "diary.writeNow") else { return }
            UserDefaults.standard.set(false, forKey: "diary.writeNow")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { write() }
        }
        .background {
            Group {
                Button("") { write() }
                    .keyboardShortcut("n", modifiers: .command)
                    .opacity(0)
                Button("") { withAnimation { diaryDay = HabitDay.current() } }
                    .keyboardShortcut("t", modifiers: .command)
                    .opacity(0)
                // Con ⌥ además de ⌘: ⌘← y ⌘→ solos mueven el cursor al escribir.
                Button("") { step(-1) }
                    .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                    .opacity(0)
                Button("") { if !isToday { step(1) } }
                    .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                    .opacity(0)
            }
            .onlyInActiveSection()
        }
    }

    /// Abajo de las notas, nunca en la caja de escribir: ahí no va nada que
    /// se parezca a una obligación.
    private var habitOffer: some View {
        HStack(spacing: 12) {
            Image(systemName: "book.closed")
                .font(.system(size: 13))
                .foregroundStyle(Palette.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("¿Quieres que escribir cuente como hábito?")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.text)
                Text("Se cumple solo el día que escribes. Nada que marcar.")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.textFaint)
            }
            Spacer(minLength: 8)
            Button("Ahora no") { withAnimation(.smooth(duration: 0.2)) { offerDismissed = true } }
                .buttonStyle(.pressable)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.textMuted)
            Button("Crear hábito") { createHabit() }
                .buttonStyle(.pressable)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Palette.accent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: Radius.card).fill(Palette.fill(0.035)))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(Palette.hairlineFaint, lineWidth: 1))
    }

    private func createHabit() {
        var habit = Habit(id: UUID().uuidString, title: "NOTA DIARIA",
                          subtitle: "Bajar a tierra lo que traigo en la cabeza",
                          type: .boolean, goal: 1, unit: nil, color: "#818cf8", icon: "📓",
                          identityAxis: .emotional, logs: [:], isDemo: false)
        habit.pillar = .mental
        habit.setDiary(true, since: HabitDay.key(HabitDay.current()))
        withAnimation(.smooth(duration: 0.25)) { habits.add(habit) }
        SoundEffects.shared.play(.bell, enabled: store.document.soundEnabled)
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

    private func step(_ offset: Int) {
        flipForward = offset > 0
        withAnimation(.smooth(duration: 0.45)) {
            diaryDay = HabitDay.adding(offset, to: diaryDay)
        }
    }

    private func dayStep(_ offset: Int, _ symbol: String) -> some View {
        Button {
            step(offset)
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
        .accessibilityLabel(offset < 0 ? "Día anterior" : "Día siguiente")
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
