import SwiftUI

/// Empezar de cero, en un solo lugar: desde qué mes cuenta la app y qué se
/// borra para llegar limpio a ese día. Antes había que reiniciar Finanzas
/// por un lado y borrar marcas de hábitos a mano por otro, y un mes mal
/// elegido dejaba la cuenta corriendo desde donde no querías.
struct FreshStartSheet: View {
    enum HabitChoice: String, CaseIterable {
        case keep, clearLogs, removeAll

        var label: String {
            switch self {
            case .keep:      return "No tocar"
            case .clearLogs: return "Borrar marcas"
            case .removeAll: return "Borrar hábitos"
            }
        }

        var hint: String {
            switch self {
            case .keep:      return "Los hábitos y su historial quedan como están."
            case .clearLogs: return "Quedan tus hábitos, sin ningún día marcado: racha y estadísticas arrancan en cero."
            case .removeAll: return "Se borran los hábitos y su historial. Los creas de nuevo cuando empieces."
            }
        }
    }

    @Environment(FinanceStore.self) private var finances
    @Environment(HabitStore.self) private var habits
    @Environment(\.dismiss) private var dismiss

    /// El mes que corre o el que viene: no hay otro "empezar" razonable, y
    /// con dos opciones no se puede elegir un año equivocado.
    private let options: [(year: Int, month: Int)]
    @State private var pick: Int
    @State private var resetFinances = true
    @State private var budgetText: String
    @State private var balanceText = ""
    @State private var habitChoice: HabitChoice = .clearLogs
    @State private var confirming = false

    init(budget: Double) {
        let c = FinanceEngine.calendar.dateComponents([.year, .month], from: Date())
        let este = (year: c.year!, month: c.month!)
        let proximo = FinanceEngine.next(este.year, este.month)
        options = [este, (year: proximo.0, month: proximo.1)]
        // Desde el 25, lo natural es empezar el mes que viene.
        let t = MonthStart.target()
        _pick = State(initialValue: t.month == este.month ? 0 : 1)
        _budgetText = State(initialValue: MonthTable.plain(budget))
    }

    private var start: (year: Int, month: Int) { options[pick] }
    private var startTitle: String { FinDate.monthTitle(start.year, start.month).lowercased() }

    private var budget: Double? {
        guard let v = Double(budgetText.replacingOccurrences(of: ",", with: ".")), v > 0 else { return nil }
        return v
    }

    private var balance: Double {
        Double(balanceText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) ?? 0
    }

    private var canApply: Bool {
        (resetFinances && budget != nil) || (!resetFinances && habitChoice != .keep)
    }

    var body: some View {
        SheetShell(title: "Empezar de cero", canSave: canApply,
                   onCancel: { dismiss() }, onSave: { confirming = true },
                   confirmLabel: "Empezar de cero…") {
            VStack(alignment: .leading, spacing: 22) {
                block("Desde cuándo cuenta") {
                    HStack(spacing: 8) {
                        ForEach(options.indices, id: \.self) { i in
                            Chip(label: FinDate.monthTitle(options[i].year, options[i].month),
                                 isSelected: pick == i, fillsWidth: true) { pick = i }
                        }
                    }
                    .selectionGroup()
                    Text("Todo se mide desde el 1 de \(startTitle). Los días anteriores no cuentan.")
                        .font(.system(size: 11)).foregroundStyle(Palette.textFaint)
                }

                block("Finanzas") {
                    Toggle(isOn: $resetFinances) {
                        Text("Borrar movimientos, fijos y metas")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Palette.text)
                    }
                    .toggleStyle(.switch)
                    .tint(Palette.accent)
                    if resetFinances {
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Presupuesto del mes").microLabelStyle(Palette.textFaint, size: 9)
                                DarkField(placeholder: "1500", text: $budgetText, kind: .amount)
                            }
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Saldo con el que empiezas").microLabelStyle(Palette.textFaint, size: 9)
                                DarkField(placeholder: "0", text: $balanceText, kind: .signed)
                            }
                        }
                    }
                }

                block("Hábitos") {
                    HStack(spacing: 8) {
                        ForEach(HabitChoice.allCases, id: \.self) { c in
                            Chip(label: c.label, isSelected: habitChoice == c, fillsWidth: true) { habitChoice = c }
                        }
                    }
                    .selectionGroup()
                    Text(habitChoice.hint)
                        .font(.system(size: 11)).foregroundStyle(Palette.textFaint)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text("Diario y pilares no se tocan. Antes de borrar queda una copia en tu equipo, en la carpeta de respaldos.")
                    .font(.system(size: 11)).foregroundStyle(Palette.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .confirmationDialog("¿Empezar de cero desde \(startTitle)?", isPresented: $confirming) {
            Button("Sí, empezar de cero", role: .destructive, action: apply)
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text(summary)
        }
    }

    private var summary: String {
        var partes: [String] = []
        if resetFinances { partes.append("se borra todo el historial de Finanzas") }
        switch habitChoice {
        case .keep: break
        case .clearLogs: partes.append("se borran las marcas de todos los hábitos")
        case .removeAll: partes.append("se borran todos los hábitos")
        }
        return partes.joined(separator: " y ").sentenceCased + ", también de la nube."
    }

    private func apply() {
        if habitChoice != .keep {
            habits.backupFile(to: Self.backupFolder())
            habits.startOver(removingHabits: habitChoice == .removeAll)
        }
        if resetFinances, let budget {
            // Guarda su propia copia antes de borrar.
            finances.resetAll(year: start.year, month: start.month, budget: budget, initialBalance: balance)
        }
        dismiss()
    }

    private static func backupFolder() -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Congruence/backups/antes-de-empezar-de-cero-\(f.string(from: Date()))", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @ViewBuilder
    private func block<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).microLabelStyle(Palette.textMuted, size: 10)
            content()
        }
    }
}
