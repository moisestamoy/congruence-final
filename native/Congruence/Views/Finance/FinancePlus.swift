import SwiftUI

// Lo que se suma a la planilla sin taparla: la línea para anotar y el día
// desplegable. Con "Diseño anterior" encendido en Configuración, nada de esto
// aparece y Finanzas queda como antes.

enum FinanceLayout {
    /// Encendido: Finanzas como era antes de la línea, la franja y el panel.
    static let classicKey = "fin.classic"
}

// MARK: - La línea para anotar

/// "café 3,5 ayer revolut" + Enter: el gasto queda anotado sin abrir nada.
/// Debajo se ve lo que entendió antes de guardarlo.
struct FinanceQuickLine: View {
    @Environment(FinanceStore.self) private var store
    @Environment(DiaryStore.self) private var diary
    @AppStorage("fin.lastAccount") private var lastAccount = ""
    @State private var text = ""
    @State private var saved: String?
    @FocusState private var focused: Bool

    private var parsed: QuickExpense.Parsed? {
        guard !text.isEmpty else { return nil }
        let doc = store.document
        return QuickExpense.parse(text, accounts: doc.config.accounts,
                                  learned: QuickExpense.learnedCategories(doc.realExpenses))
    }

    var body: some View {
        let p = parsed
        HStack(spacing: 8) {
            Image(systemName: p != nil ? "checkmark.circle.fill" : "plus")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(p != nil ? FinPalette.income : FinPalette.accent)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 16)
            ZStack(alignment: .leading) {
                if text.isEmpty {
                    Text(saved ?? "Anotar: café 3,5 ayer revolut")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(saved != nil ? FinPalette.income : Palette.textFaint.opacity(0.8))
                        .lineLimit(1)
                        .allowsHitTesting(false)
                }
                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.text)
                    .focused($focused)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit(save)
                    .accessibilityLabel("Anotar un gasto")
            }
            if let p {
                Text(preview(p))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.textMuted)
                    .lineLimit(1)
                    .fixedSize()
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(Palette.inputBackground, in: RoundedRectangle(cornerRadius: Radius.row))
        .overlay(RoundedRectangle(cornerRadius: Radius.row)
            .stroke(p != nil ? FinPalette.income.opacity(0.55) : FinPalette.accent.opacity(focused ? 0.5 : 0.25),
                    lineWidth: 1))
        .animation(.smooth(duration: 0.2), value: p)
        .help("Escribe el gasto como lo dirías y Enter: \"café 3,5 ayer revolut\"")
    }

    /// "ayer · 3,50 · 🍔 Comida · Revolut".
    private func preview(_ p: QuickExpense.Parsed) -> String {
        var partes: [String] = []
        if let dia = p.date {
            let ayer = FinDate.todayKey(Calendar.current.date(byAdding: .day, value: -1, to: Date())!)
            partes.append(dia == ayer ? "ayer" : DateFormatter.es("d MMM").string(from: FinDate.date(dia)))
        }
        partes.append(MonthTable.plain(p.amount))
        partes.append(p.category)
        if let banco = p.account.flatMap({ id in store.document.config.accounts.first { $0.id == id } }) {
            partes.append(banco.name)
        }
        return partes.joined(separator: " · ")
    }

    private func save() {
        guard let p = parsed else { return }
        let cuentas = store.document.config.accounts
        // Sin banco nombrado, el de la última vez: sin banco el saldo de ninguno se movería.
        let banco = p.account ?? cuentas.first { $0.id == lastAccount }?.id
        store.add(date: p.date ?? FinDate.todayKey(), type: .expense, amount: p.amount,
                  category: p.category, isRecurring: false, note: p.what, account: banco)
        if let banco { lastAccount = banco }
        SoundEffects.shared.play(.pop, enabled: diary.document.soundEnabled)
        saved = "Anotado: \(preview(p))"
        text = ""
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.5))
            withAnimation(.smooth(duration: 0.3)) { saved = nil }
        }
    }
}

// MARK: - Un día abierto en la planilla

/// Los movimientos de un día, debajo de su fila. Tocar uno abre su edición
/// en la hoja de siempre; "Anotar en este día" abre un gasto con esa fecha.
struct DayInlineDetail: View {
    let date: String
    let onAdd: () -> Void
    let onOpen: () -> Void

    @Environment(FinanceStore.self) private var store

    var body: some View {
        let movimientos = store.transactions(on: date)
        let cuentas = store.document.config.accounts
        VStack(alignment: .leading, spacing: 7) {
            if movimientos.isEmpty {
                Text("Nada anotado este día.")
                    .font(.system(size: 12)).foregroundStyle(Palette.textFaint)
            }
            ForEach(movimientos) { m in
                Button(action: onOpen) {
                    HStack(spacing: 8) {
                        let titulo = m.note?.isEmpty == false ? m.note! : nil
                        Text(titulo ?? "Sin descripción")
                            .font(.system(size: 12))
                            .italic(titulo == nil)
                            .foregroundStyle(titulo == nil ? Palette.textFaint : Palette.text)
                            .lineLimit(1)
                        Text([m.category, cuentas.first { $0.id == m.account }?.name]
                                .compactMap { $0 }.joined(separator: " · ")
                                + (m.source == .event && m.type == .expense ? " · planificado" : ""))
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.textFaint)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text((m.type == .income ? "+" : "-") + MonthTable.plain(m.amount))
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(m.type == .income ? FinPalette.income : FinPalette.expense)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
            }
            Button(action: onAdd) {
                Label("Anotar en este día", systemImage: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(FinPalette.accent)
            }
            .buttonStyle(.pressable)
            .padding(.top, 2)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.inputBackground.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.row))
    }
}
