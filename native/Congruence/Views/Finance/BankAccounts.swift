import SwiftUI

/// Una fila del editor de bancos: el nombre y el saldo, como texto mientras
/// se escribe.
struct AccountRow: Identifiable, Equatable {
    var id = UUID().uuidString
    /// El id del banco si ya existía; `nil` si es nuevo.
    var accountId: String?
    var name = ""
    var amount = ""

    /// Acepta "1500", "1.500", "1500,50" y "1500.50".
    var value: Double? { AccountRow.number(amount) }

    static func number(_ texto: String) -> Double? {
        let t = texto.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        if let v = Double(t.replacingOccurrences(of: ",", with: ".")) { return v }
        return Double(t.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: "."))
    }

    static func total(_ filas: [AccountRow]) -> Double {
        filas.reduce(0) { $0 + ($1.name.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : ($1.value ?? 0)) }
    }
}

/// Nombre y saldo de cada banco, con el total abajo. Se usa al preparar el
/// mes y en la hoja "Bancos".
struct AccountsEditor: View {
    @Binding var rows: [AccountRow]
    let doc: FinancesDocument

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach($rows) { $row in
                HStack(spacing: 8) {
                    DarkField(placeholder: "Banco", text: $row.name)
                    DarkField(placeholder: "Saldo", text: $row.amount, width: 130, kind: .signed)
                    Button {
                        withAnimation(.smooth(duration: 0.2)) { rows.removeAll { $0.id == row.id } }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Palette.textFaint)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("Quitar \(row.name.isEmpty ? "banco" : row.name)")
                }
            }

            HStack {
                Button {
                    withAnimation(.smooth(duration: 0.2)) { rows.append(AccountRow()) }
                } label: {
                    Text("+ Banco")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(FinPalette.accent)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(FinPalette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: Radius.control))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                Spacer()
                if !rows.isEmpty {
                    Text("Total ").font(.system(size: 11)).foregroundStyle(Palette.textFaint)
                    + Text(Money.format(AccountRow.total(rows), doc: doc))
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(Palette.text)
                }
            }
            .padding(.top, 2)
        }
    }
}

/// Tus bancos y el saldo de cada uno. Guardar ajusta también el saldo
/// general a la suma: si dices cuánto hay en cada cuenta, eso es lo que hay.
struct AccountsSheet: View {
    @Environment(FinanceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [AccountRow] = []

    /// Si el ciclo todavía no empezó, los saldos son los del día en que
    /// empieza; si ya corre, los de hoy.
    private var asOf: String {
        let hoy = FinDate.todayKey()
        if let inicio = store.document.config.cycleStartYearMonth.map({ $0 + "-01" }), inicio > hoy { return inicio }
        return hoy
    }

    var body: some View {
        SheetShell(title: "Bancos", canSave: true, onCancel: { dismiss() }, onSave: save) {
            VStack(alignment: .leading, spacing: 14) {
                Text(asOf > FinDate.todayKey()
                     ? "Cuánto vas a tener en cada cuenta al empezar. Después, cada movimiento que anotes con su cuenta la mueve sola."
                     : "Cuánto tienes hoy en cada cuenta. Cada movimiento que anotes con su cuenta la mueve sola.")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
                AccountsEditor(rows: $rows, doc: store.document)
                if rows.isEmpty {
                    Text("Sin bancos, Finanzas lleva un solo saldo, como hasta ahora.")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.textFaint)
                }
            }
        }
        .onAppear {
            let actuales = FinanceEngine.accountBalances(doc: store.document)
            rows = store.document.config.accounts.map { cuenta in
                let saldo = actuales.first { $0.id == cuenta.id }?.balance ?? cuenta.balance
                return AccountRow(accountId: cuenta.id, name: cuenta.name, amount: MonthTable.plain(saldo))
            }
            if rows.isEmpty { rows = [AccountRow(), AccountRow()] }
        }
    }

    private func save() {
        let validas = rows.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
        store.setAccounts(validas.map { (id: $0.accountId, name: $0.name, balance: $0.value ?? 0) }, asOf: asOf)
        if !validas.isEmpty { store.setCurrentBalance(AccountRow.total(validas)) }
        dismiss()
    }
}

/// El saldo de cada banco, en la tarjeta del saldo. Tocarlo abre "Bancos".
struct AccountBalancesList: View {
    let doc: FinancesDocument
    let onEdit: () -> Void

    var body: some View {
        let saldos = FinanceEngine.accountBalances(doc: doc)
        Button(action: onEdit) {
            VStack(spacing: 5) {
                if saldos.isEmpty {
                    HStack {
                        Text("Separar por bancos")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Palette.textFaint)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(Palette.textFaint)
                    }
                } else {
                    ForEach(saldos) { s in
                        HStack {
                            Text(s.name)
                                .font(.system(size: 11))
                                .foregroundStyle(s.id.isEmpty ? Palette.textFaint : Palette.textMuted)
                                .lineLimit(1)
                            Spacer()
                            Text((s.balance < 0 ? "-" : "") + Money.format(abs(s.balance), doc: doc))
                                .font(.system(size: 11, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(s.balance < 0 ? FinPalette.expense : Palette.text)
                        }
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .help(saldos.isEmpty ? "Lleva el saldo de cada banco por separado" : "Editar bancos")
    }
}
