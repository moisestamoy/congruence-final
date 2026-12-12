import SwiftUI

/// Modo foco: cuando hay hábitos que casi nunca salen, propone archivarlos y
/// quedarte con lo que sí sostienes. Archivar guarda todo el historial; se
/// restauran desde Configuración.
struct FocusModeCard: View {
    @Environment(HabitStore.self) private var store
    /// Hasta qué día (AAAA-MM-DD) no se vuelve a proponer.
    @AppStorage("habits.focus.snoozedUntil") private var snoozedUntil = ""
    @State private var expanded = false

    private static let snoozeDays = 14

    var body: some View {
        let _ = DayClock.shared.stamp
        let hoy = HabitDay.current()
        let lista = snoozedUntil > HabitDay.key(hoy) ? [] : FocusMode.suggestions(store.habits, today: hoy)
        if !lista.isEmpty {
            card(lista, today: hoy)
                .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .top)),
                                        removal: .scale(scale: 0.94).combined(with: .opacity)))
        }
    }

    private func card(_ lista: [FocusMode.Suggestion], today: Date) -> some View {
        let quedan = store.habits.count - lista.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "scope")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                Text("Modo foco")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Palette.text)
                Spacer(minLength: 0)
                Button {
                    withAnimation(.smooth(duration: 0.25)) { expanded.toggle() }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .foregroundStyle(Palette.textFaint)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(expanded ? "Ocultar cuáles" : "Ver cuáles")
            }

            Text(lista.count == 1
                 ? "1 hábito casi no sale: menos del 20 % en 30 días. Archívalo y quédate con \(quedan) que sí sostienes."
                 : "\(lista.count) hábitos casi no salen: menos del 20 % en 30 días. Archívalos y quédate con \(quedan) que sí sostienes.")
                .font(.system(size: 12))
                .foregroundStyle(Palette.textMuted)
                .fixedSize(horizontal: false, vertical: true)

            if expanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(lista) { s in
                        HStack(spacing: 6) {
                            Text(s.habit.icon ?? "•").font(.system(size: 11))
                            Text(s.habit.title.unshouted)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Palette.text)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text("\(Int((s.rate * 100).rounded())) %")
                                .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(Palette.textFaint)
                        }
                    }
                }
                .transition(.opacity)
            }

            HStack(spacing: 14) {
                Button {
                    SoundEffects.shared.play(.bell, enabled: true)
                    withAnimation(.smooth(duration: 0.3)) { store.archive(lista.map(\.id)) }
                } label: {
                    Text(lista.count == 1 ? "Archivar" : "Archivar \(lista.count)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Palette.onAccent)
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(Capsule().fill(Palette.accent))
                }
                Button("Ahora no") {
                    withAnimation(.smooth(duration: 0.3)) {
                        snoozedUntil = HabitDay.key(HabitDay.adding(Self.snoozeDays, to: today))
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(Palette.textFaint)
            }
            .buttonStyle(.pressable)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.row).fill(Palette.nested))
        .overlay(RoundedRectangle(cornerRadius: Radius.row).stroke(Palette.hairlineFaint, lineWidth: 1))
    }
}
