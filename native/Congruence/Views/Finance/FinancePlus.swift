import SwiftUI

// Lo que rodea a la planilla sin tocarla: la línea para anotar, la franja de
// arriba y el panel del costado. Con "Diseño anterior" encendido en
// Configuración, nada de esto aparece y Finanzas queda como antes.

enum FinanceLayout {
    /// Encendido: Finanzas como era antes de la línea, la franja y el panel.
    static let classicKey = "fin.classic"
    static let sidePanelKey = "fin.sidePanel"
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

// MARK: - La franja de arriba

/// Tres datos que la planilla tiene pero hay que buscar: cuánto puedes gastar
/// hoy, el saldo más bajo que viene y el próximo pago grande.
struct FinanceSummaryStrip: View {
    let lowest: DayProjection?
    let doc: FinancesDocument

    private func money(_ n: Double) -> String { (n < 0 ? "-" : "") + Money.format(abs(n), doc: doc) }

    var body: some View {
        let hoy = FinanceEngine.allowance(doc: doc)
        let grande = FinanceEngine.upcoming(doc: doc, days: 14)
            .filter { !$0.isIncome }
            .max { $0.amount < $1.amount }
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { tiles(hoy, grande) }
            VStack(spacing: 8) { tiles(hoy, grande) }
        }
    }

    @ViewBuilder
    private func tiles(_ hoy: FinanceEngine.Allowance?, _ grande: FinanceEngine.Upcoming?) -> some View {
        if let hoy {
            tile("Hoy puedes gastar", money(hoy.today),
                 hoy.daysLeft == 1 ? "\(money(max(0, hoy.remaining))) para hoy"
                                   : "\(money(max(0, hoy.remaining + hoy.spentToday))) para \(hoy.daysLeft) días",
                 color: hoy.today >= 0 ? FinPalette.income : FinPalette.expense)
        }
        if let lowest {
            tile("Saldo más bajo", money(lowest.balance),
                 "el " + DateFormatter.es("d MMM").string(from: FinDate.date(lowest.date)),
                 color: lowest.balance >= 0 ? Palette.text : FinPalette.expense)
        }
        if let grande {
            tile("Próximo pago grande", "-" + Money.format(grande.amount, doc: doc),
                 "\(grande.title.unshouted), " + DateFormatter.es("d MMM").string(from: FinDate.date(grande.date)),
                 color: FinPalette.expense)
        }
    }

    private func tile(_ label: String, _ value: String, _ detail: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label).microLabelStyle(Palette.textFaint, size: 9).fixedSize()
            Text(value)
                .font(.system(size: 19, weight: .bold, design: .monospaced))
                .foregroundStyle(color)
                .contentTransition(.numericText())
                .lineLimit(1)
                .fixedSize()
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(Palette.textMuted)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
        .frame(maxWidth: .infinity)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(Palette.hairlineFaint, lineWidth: 1))
    }
}

// MARK: - El panel del costado

/// Ritmo del mes, lo que viene en 7 días y los gastos anotados con fecha
/// futura, que casi siempre son pagos planificados.
struct FinanceSidePanel: View {
    let doc: FinancesDocument
    var onHide: (() -> Void)?

    @Environment(FinanceStore.self) private var store
    /// Los gastos futuros que dijiste dejar como están.
    @AppStorage("fin.fixedDismissed") private var dismissedRaw = ""

    private func money(_ n: Double) -> String { Money.format(n, doc: doc) }
    private func shortDate(_ k: String) -> String { DateFormatter.es("d MMM").string(from: FinDate.date(k)) }

    var body: some View {
        let proximos = FinanceEngine.upcoming(doc: doc, days: 7)
        let descartados = Set(dismissedRaw.split(separator: ",").map(String.init))
        let hoy = FinDate.todayKey()
        let futuros = doc.realExpenses.filter { $0.date > hoy && !descartados.contains($0.id) }
            .sorted { $0.date < $1.date }

        VStack(alignment: .leading, spacing: 14) {
            if let onHide {
                HStack {
                    Spacer()
                    Button(action: onHide) {
                        Image(systemName: "sidebar.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Palette.textFaint)
                            .frame(width: 28, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .help("Ocultar el panel: la planilla ocupa todo")
                    .accessibilityLabel("Ocultar panel")
                }
                .padding(.bottom, -8)
            }
            pace
            card("Próximos 7 días") {
                if proximos.isEmpty {
                    Text("Nada planificado.").font(.system(size: 12)).foregroundStyle(Palette.textFaint)
                } else {
                    ForEach(proximos) { u in
                        HStack(spacing: 8) {
                            Text(shortDate(u.date)).font(.system(size: 11)).foregroundStyle(Palette.textFaint)
                                .frame(width: 44, alignment: .leading)
                            Text(u.title.unshouted).font(.system(size: 12)).foregroundStyle(Palette.text)
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            Text((u.isIncome ? "+" : "-") + MonthTable.plain(u.amount))
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundStyle(u.isIncome ? FinPalette.income : FinPalette.expense)
                        }
                    }
                }
            }
            if !futuros.isEmpty { futureCard(futuros) }
        }
    }

    /// Lo gastado del presupuesto variable frente a lo esperable a esta altura.
    private var pace: some View {
        let cal = FinanceEngine.calendar
        let c = cal.dateComponents([.year, .month, .day], from: Date())
        let ym = String(format: "%04d-%02d", c.year!, c.month!)
        let hoy = FinDate.todayKey()
        let presupuesto = FinanceEngine.prepared(doc).budget(for: ym)
        let gastado = doc.realExpenses.filter { $0.date.hasPrefix(ym) && $0.date <= hoy }.reduce(0) { $0 + $1.amount }
        let dias = FinanceEngine.daysIn(c.year!, c.month!)
        let esperado = presupuesto * Double(c.day! - 1) / Double(dias)
        let diferencia = gastado - esperado
        return card("Ritmo del mes") {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.fill(0.06))
                    Capsule().fill(diferencia > 0 ? Palette.warning : FinPalette.income)
                        .frame(width: geo.size.width * min(1, presupuesto > 0 ? gastado / presupuesto : 0))
                    Rectangle().fill(Palette.text)
                        .frame(width: 2, height: 14)
                        .offset(x: geo.size.width * min(1, presupuesto > 0 ? esperado / presupuesto : 0) - 1)
                }
            }
            .frame(height: 8)
            .padding(.vertical, 3)
            Text("\(money(gastado)) de \(money(presupuesto)) variables. "
                 + (abs(diferencia) < 1 ? "Vas justo al ritmo."
                    : "Vas \(money(abs(diferencia))) \(diferencia > 0 ? "por encima" : "por debajo") de lo esperado a esta altura."))
                .font(.system(size: 12))
                .foregroundStyle(Palette.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func futureCard(_ gastos: [DailyRealExpense]) -> some View {
        let total = gastos.reduce(0) { $0 + $1.amount }
        let nombres = gastos.prefix(3).map { ($0.note?.isEmpty == false ? $0.note! : $0.category).unshouted }
        return VStack(alignment: .leading, spacing: 10) {
            Text(gastos.count == 1
                 ? "\(nombres[0]) (\(money(total))) está anotado como gasto del \(shortDate(gastos[0].date)). ¿Es un pago planificado?"
                 : "\(nombres.joined(separator: ", ")) (\(money(total))) están anotados como gastos con fecha futura. ¿Son pagos planificados?")
                .font(.system(size: 12))
                .foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
            Text("Siguen restando del saldo ese día, pero ya no cuentan en tu presupuesto variable.")
                .font(.system(size: 10))
                .foregroundStyle(Palette.textFaint)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Button {
                    withAnimation(.smooth(duration: 0.3)) { store.moveToFixed(gastos.map(\.id)) }
                } label: {
                    Text("Pasar a planificados")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(Capsule().fill(FinPalette.recurring))
                }
                Button("Dejar así") {
                    withAnimation(.smooth(duration: 0.3)) {
                        let ids = gastos.map(\.id).joined(separator: ",")
                        dismissedRaw = dismissedRaw.isEmpty ? ids : dismissedRaw + "," + ids
                    }
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.textMuted)
            }
            .buttonStyle(.pressable)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(FinPalette.recurring.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(FinPalette.recurring.opacity(0.3), lineWidth: 1))
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }

    private func card<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.text)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(Palette.hairlineFaint, lineWidth: 1))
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
