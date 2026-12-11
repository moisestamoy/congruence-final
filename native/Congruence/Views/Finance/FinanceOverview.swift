import SwiftUI

// Arriba, cuatro cifras en una fila sin cajas; abajo, en qué se va el mes y
// lo que viene. Reemplazan a las tarjetas grandes, al gráfico del flujo, al
// del año y a las dos listas de categorías que se repetían.

private func signed(_ n: Double, _ doc: FinancesDocument) -> String {
    (n < 0 ? "−" : "") + Money.format(n, doc: doc)
}

private func shortDay(_ key: String) -> String {
    DateFormatter.es("d MMM").string(from: FinDate.date(key))
}

// MARK: - Las cuatro cifras

struct FinanceFigures: View {
    let doc: FinancesDocument
    let onSetBalance: (Double) -> Void
    var onEditAccounts: () -> Void = {}

    @Environment(\.isCompact) private var isCompact
    @State private var showingAccounts = false
    @State private var confirmingIncome = false
    @State private var draft = ""

    /// Lo que falta pagar de este mes según el plan: fijos y diario.
    private var commitments: Double {
        let c = FinanceEngine.calendar.dateComponents([.year, .month], from: Date())
        return FinanceEngine.months(from: c.year!, c.month!, horizon: 1, doc: doc).first
            .map { FinanceEngine.stats(for: $0, doc: doc).planRemaining } ?? 0
    }

    var body: some View {
        let h = FinanceEngine.holdings(doc: doc)
        let porCobrar = FinanceEngine.pendingIncome(doc: doc).reduce(0) { $0 + $1.event.amount }
        let libre = h.today - commitments
        let o = FinanceEngine.outlook(doc: doc)
        let ritmo = FinanceEngine.dailyPace(doc: doc)

        let celdas: [AnyView] = [
            AnyView(tienes(h)),
            AnyView(figure("Libre seguro", signed(libre, doc),
                           color: libre < 0 ? FinPalette.expense : FinPalette.income,
                           detail: Text(porCobrar > 0 ? "si cobras \(signed(libre + porCobrar, doc))" : "sin cobros pendientes"),
                           help: porCobrar > 0 ? "Marca lo que ya cobraste" : nil,
                           action: porCobrar > 0 ? { confirmingIncome = true } : nil)),
            AnyView(llegas(o, porCobrar: porCobrar)),
            AnyView(alDia(ritmo))
        ]

        Group {
            if isCompact {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 16, alignment: .topLeading),
                                    GridItem(.flexible(), alignment: .topLeading)],
                          alignment: .leading, spacing: 16) {
                    ForEach(celdas.indices, id: \.self) { celdas[$0] }
                }
            } else {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(celdas.indices, id: \.self) { i in
                        if i > 0 {
                            Rectangle().fill(Palette.hairline).frame(width: 1).padding(.vertical, 2)
                        }
                        celdas[i]
                            .padding(.leading, i == 0 ? 0 : 22)
                            .padding(.trailing, 22)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(isPresented: $confirmingIncome) { PendingIncomeSheet() }
    }

    private func figure(_ label: String, _ value: String, color: Color = Palette.text,
                        detail: Text, help: String? = nil, action: (() -> Void)? = nil) -> some View {
        let contenido = VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.textMuted)
            Text(value)
                .font(.system(size: isCompact ? 21 : 25, weight: .semibold))
                .monospacedDigit()
                .tracking(-0.4)
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
                .animation(.smooth(duration: 0.4), value: value)
            detail
                .font(.system(size: 12))
                .foregroundStyle(Palette.textFaint)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        return Group {
            if let action {
                Button(action: action) { contenido }
                    .buttonStyle(.pressable)
                    .help(help ?? "")
            } else {
                contenido
            }
        }
    }

    // MARK: Tienes hoy

    private func tienes(_ h: FinanceEngine.Holdings) -> some View {
        let bancos = doc.config.accounts.count
        var detalle = Text(h.usesAccounts ? "en \(bancos) banco\(bancos == 1 ? "" : "s")" : "toca para corregir")
        if abs(h.unassigned) >= 0.01 {
            detalle = detalle + Text(" · ") + Text("\(signed(h.unassigned, doc)) sin banco").foregroundColor(FinPalette.expense)
        }
        return figure("Tienes hoy", signed(h.today, doc),
                      color: h.today < 0 ? FinPalette.expense : Palette.text,
                      detail: detalle, help: "Ver tus bancos") {
            draft = String(format: "%g", h.today)
            showingAccounts = true
        }
        .popover(isPresented: $showingAccounts, arrowEdge: .bottom) {
            accountsPopover(h).presentationCompactAdaptation(.popover)
        }
    }

    private func accountsPopover(_ h: FinanceEngine.Holdings) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tienes hoy").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text)
            if h.usesAccounts {
                AccountBalancesList(doc: doc) {
                    showingAccounts = false
                    onEditAccounts()
                }
                if abs(h.unassigned) >= 0.01 {
                    Text("Lo \"sin banco\" son gastos o movimientos sin banco asignado: la planilla los cuenta, tus cuentas no.")
                        .font(.system(size: 11)).foregroundStyle(Palette.textFaint)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(spacing: 8) {
                    DarkField(placeholder: "Saldo de hoy", text: $draft, width: 140, kind: .signed)
                        .onSubmit(commit)
                    Button("Guardar", action: commit)
                        .buttonStyle(.pressable)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.accent)
                }
            }
            Divider().overlay(Palette.hairline)
            HStack {
                Text("Compromisos del mes").font(.system(size: 12)).foregroundStyle(Palette.textMuted)
                Spacer()
                Text("−" + Money.format(commitments, doc: doc))
                    .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(Palette.text)
            }
        }
        .padding(16)
        .frame(width: 280, alignment: .leading)
    }

    private func commit() {
        let normal = draft.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
        if let v = Double(draft.replacingOccurrences(of: ",", with: ".")) ?? Double(normal) { onSetBalance(v) }
        showingAccounts = false
    }

    // MARK: Llegas hasta

    @ViewBuilder
    private func llegas(_ o: FinanceEngine.Outlook?, porCobrar: Double) -> some View {
        let sinCobro = porCobrar > 0 ? " si no cobras" : ""
        if let o, let corto = o.shortDate {
            let hoy = FinDate.todayKey()
            let antes = FinanceEngine.calendar.date(byAdding: .day, value: -1, to: FinDate.date(corto))
                .map(HabitDay.key) ?? corto
            figure("Con lo seguro llegas hasta", corto <= hoy ? "Hoy no" : shortDay(antes),
                   color: Palette.warning,
                   detail: Text("el \(DateFormatter.es("d").string(from: FinDate.date(corto))) faltan ")
                       + Text(Money.format(o.shortBy, doc: doc)).foregroundColor(FinPalette.expense)
                       + Text(sinCobro))
        } else if let o {
            figure(porCobrar > 0 ? "Con lo seguro llegas hasta" : "Llegas hasta", "Fin de mes",
                   color: FinPalette.income,
                   detail: Text("cierras con \(signed(porCobrar > 0 ? o.safeEndBalance : o.endBalance, doc))\(sinCobro)"))
        } else {
            figure("Llegas hasta", "—", detail: Text("el ciclo todavía no empezó"))
        }
    }

    // MARK: Al día

    @ViewBuilder
    private func alDia(_ r: FinanceEngine.DailyPace?) -> some View {
        if let r {
            figure(r.daysAhead > 0 ? "Puedes gastar al día" : "Te queda para hoy",
                   signed(r.perDay, doc),
                   color: r.perDay < 0 ? FinPalette.expense : Palette.text,
                   detail: Text("vas a \(Money.format(r.average.rounded(), doc: doc)) al día")
                       + Text(r.daysAhead > 0 ? " · quedan \(r.daysAhead) días" : ""))
        } else {
            figure("Puedes gastar al día", "—", detail: Text("sin presupuesto este mes"))
        }
    }
}

// MARK: - En qué se va el mes

struct FinanceSpending: View {
    let month: MonthProjection
    let doc: FinancesDocument

    @Environment(FinanceStore.self) private var store
    @State private var editing: String?
    @State private var draft = ""

    private struct Cat: Identifiable {
        let id: String
        var spent: Double
        var merged: [String] = []
    }

    private struct Fixed: Identifiable {
        let event: FinancialEvent
        let date: String
        let paid: Bool
        var id: String { "\(event.id)|\(date)" }
    }

    /// Una categoría que empieza con el nombre de otra ("Comida fuera" y
    /// "Comida") se cuenta junto con ella.
    private static func merge(_ gastos: [String: Double]) -> [Cat] {
        let nombres = gastos.keys.sorted { $0.count < $1.count }
        var out: [String: Cat] = [:]
        for n in nombres {
            if let base = out.keys.first(where: { n.hasPrefix($0 + " ") }) {
                out[base]!.spent += gastos[n] ?? 0
                out[base]!.merged.append(n)
            } else {
                out[n] = Cat(id: n, spent: gastos[n] ?? 0)
            }
        }
        return out.values.sorted { $0.spent > $1.spent }
    }

    var body: some View {
        let hoy = FinDate.todayKey()
        let ym = month.id
        let dias = Set(month.days.map(\.date))
        let reales = doc.realExpenses.filter { dias.contains($0.date) }
        let hastaHoy = reales.filter { $0.date <= hoy }
        let despues = reales.filter { $0.date > hoy }.sorted { $0.date < $1.date }
        let cats = Self.merge(Dictionary(hastaHoy.map { ($0.category, $0.amount) }, uniquingKeysWith: +))
        let variable = hastaHoy.reduce(0) { $0 + $1.amount }
        let presupuesto = FinanceEngine.prepared(doc).budget(for: ym)
        let fijos = month.days.flatMap { d in
            FinanceEngine.events(doc: doc, on: d.date).filter { $0.type == .expense }
                .map { Fixed(event: $0, date: d.date, paid: doc.paidFixed.contains("\($0.id)|\(ym)")) }
        }
        let totalFijos = fijos.reduce(0) { $0 + $1.event.amount }
        let totalDespues = despues.reduce(0) { $0 + $1.amount }
        let total = variable + totalFijos + totalDespues
        let esteMes = hoy.hasPrefix(ym)
        let esperado: Double? = esteMes
            ? presupuesto * Double(Int(hoy.suffix(2)) ?? 0) / Double(month.days.count) : nil

        VStack(alignment: .leading, spacing: 0) {
            OverviewHeader(title: "En qué se va \(DateFormatter.es("MMMM").string(from: FinDate.date(ym + "-01")))",
                           trailing: Text(Money.format(total, doc: doc)).foregroundColor(FinPalette.expense))

            group("Del día a día", presupuesto > 0
                  ? "\(Money.format(variable, doc: doc)) de \(Money.format(presupuesto, doc: doc))"
                  : Money.format(variable, doc: doc))
            if presupuesto > 0 {
                PaceBar(value: variable / presupuesto, marker: esperado.map { $0 / presupuesto })
                    .padding(.bottom, 6)
                if let esperado, abs(variable - esperado) >= 1 {
                    Text(variable > esperado
                         ? "Vas \(Money.format(variable - esperado, doc: doc)) por encima de lo esperado a esta altura (la raya)."
                         : "Vas \(Money.format(esperado - variable, doc: doc)) por debajo de lo esperado a esta altura (la raya).")
                        .font(.system(size: 12)).foregroundStyle(Palette.textFaint)
                        .padding(.bottom, 6)
                }
            }
            if cats.isEmpty {
                line { Text("Nada anotado todavía.").foregroundStyle(Palette.textFaint) }
            }
            ForEach(cats) { c in categoryRow(c) }

            if !fijos.isEmpty {
                let pagado = fijos.filter(\.paid).reduce(0) { $0 + $1.event.amount }
                group("Fijos", pagado >= totalFijos ? "todo pagado"
                      : "\(Money.format(totalFijos - pagado, doc: doc)) por pagar")
                ForEach(fijos) { f in fixedRow(f, hoy: hoy, ym: ym) }
            }

            if !despues.isEmpty {
                group("Anotados para más adelante", Money.format(totalDespues, doc: doc))
                ForEach(despues) { g in
                    line {
                        Text(Self.title(g.note, g.category)).foregroundStyle(Palette.text)
                        Text(shortDay(g.date)).font(.system(size: 12)).foregroundStyle(Palette.textFaint)
                        Spacer(minLength: 8)
                        amount(g.amount)
                    }
                }
            }
        }
    }

    static func title(_ note: String?, _ category: String) -> String {
        if let n = note?.trimmingCharacters(in: .whitespaces), !n.isEmpty { return n.unshouted }
        return category
    }

    private func group(_ title: String, _ trailing: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text)
            Spacer()
            Text(trailing).font(.system(size: 12)).monospacedDigit().foregroundStyle(Palette.textMuted)
        }
        .padding(.top, 18).padding(.bottom, 6)
    }

    private func line<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(Palette.hairlineFaint).frame(height: 1)
            HStack(alignment: .firstTextBaseline, spacing: 8) { content() }
                .font(.system(size: 14))
                .padding(.vertical, 9)
        }
    }

    private func amount(_ n: Double, faded: Bool = false) -> some View {
        Text(Money.format(n, doc: doc))
            .font(.system(size: 14, weight: .semibold)).monospacedDigit()
            .foregroundStyle(faded ? Palette.textFaint : Palette.text)
    }

    private func categoryRow(_ c: Cat) -> some View {
        let limite = doc.categoryBudgets[c.id] ?? 0
        let pct = limite > 0 ? c.spent / limite : 0
        return VStack(spacing: 0) {
            line {
                Text(c.id).foregroundStyle(Palette.text).lineLimit(1)
                if !c.merged.isEmpty {
                    Text("incluye " + c.merged.map { String($0.dropFirst(c.id.count + 1)) }.joined(separator: ", "))
                        .font(.system(size: 12)).foregroundStyle(Palette.textFaint).lineLimit(1)
                }
                Spacer(minLength: 8)
                if editing == c.id {
                    DarkField(placeholder: "Límite", text: $draft, width: 80, kind: .amount)
                        .onSubmit { commit(c.id) }
                    Button("Listo") { commit(c.id) }
                        .buttonStyle(.pressable)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.accent)
                } else {
                    Button {
                        draft = limite > 0 ? String(Int(limite)) : ""
                        editing = c.id
                    } label: {
                        Text(limite > 0 ? "de \(Money.format(limite, doc: doc))" : "ponerle límite")
                            .font(.system(size: 12)).foregroundStyle(Palette.textFaint)
                    }
                    .buttonStyle(.pressable)
                    .help("Límite mensual de esta categoría")
                    amount(c.spent)
                }
            }
            if limite > 0 {
                PaceBar(value: pct, height: 3)
                    .padding(.bottom, 6)
            }
        }
    }

    private func fixedRow(_ f: Fixed, hoy: String, ym: String) -> some View {
        Button {
            withAnimation(.smooth(duration: 0.3)) { store.togglePaid(f.event.id, yearMonth: ym) }
        } label: {
            line {
                Text(Self.title(f.event.note, f.event.category))
                    .foregroundStyle(f.paid ? Palette.textMuted : Palette.text).lineLimit(1)
                if !f.paid {
                    Text(shortDay(f.date)).font(.system(size: 12))
                        .foregroundStyle(f.date < hoy ? Palette.warning : Palette.textFaint)
                }
                Spacer(minLength: 8)
                Text(f.paid ? "pagado" : "marcar pagado")
                    .font(.system(size: 12))
                    .foregroundStyle(f.paid ? FinPalette.income : Palette.textFaint)
                amount(f.event.amount, faded: f.paid)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .help(f.paid ? "Desmarcar" : "Marcar como pagado")
    }

    private func commit(_ name: String) {
        if let v = Double(draft.replacingOccurrences(of: ",", with: ".")), v >= 0 {
            store.setCategoryBudget(name, v)
        }
        editing = nil
    }
}

// MARK: - Lo que viene

struct FinanceComing: View {
    let doc: FinancesDocument
    @State private var confirmingIncome = false

    var body: some View {
        let lista = FinanceEngine.coming(doc: doc)
        let o = FinanceEngine.outlook(doc: doc)
        let hoy = FinDate.todayKey()
        VStack(alignment: .leading, spacing: 0) {
            OverviewHeader(title: "Lo que viene", trailing: Text("hasta fin de mes").foregroundColor(Palette.textMuted))
                .padding(.bottom, 6)
            if lista.isEmpty {
                Text("Nada más este mes.")
                    .font(.system(size: 14)).foregroundStyle(Palette.textFaint)
                    .padding(.vertical, 10)
            }
            ForEach(lista) { c in
                let fila = VStack(spacing: 0) {
                    Rectangle().fill(Palette.hairlineFaint).frame(height: 1)
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(c.date <= hoy ? "atrasado" : shortDay(c.date))
                            .font(.system(size: 12))
                            .foregroundStyle(c.date <= hoy ? Palette.warning : Palette.textMuted)
                            .frame(width: 58, alignment: .leading)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(FinanceSpending.title(c.title, ""))
                                .font(.system(size: 14)).foregroundStyle(Palette.text).lineLimit(1)
                            if c.pending {
                                Text("por cobrar").font(.system(size: 11)).foregroundStyle(Palette.warning)
                            }
                        }
                        Spacer(minLength: 8)
                        Text((c.isIncome ? "+" : "−") + Money.format(c.amount, doc: doc))
                            .font(.system(size: 14, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(c.isIncome ? FinPalette.income : Palette.text)
                    }
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                if c.pending {
                    Button { confirmingIncome = true } label: { fila }
                        .buttonStyle(.pressable)
                        .help("Marca lo que ya cobraste")
                } else {
                    fila
                }
            }
            if let o {
                Rectangle().fill(Palette.text.opacity(0.8)).frame(height: 1).padding(.top, 14)
                endLine("Cierras el mes con", o.endBalance, strong: true)
                    .padding(.top, 10)
                if o.pending > 0 {
                    endLine("Si no cobras lo pendiente", o.safeEndBalance, strong: false)
                        .padding(.top, 4)
                }
            }
        }
        .sheet(isPresented: $confirmingIncome) { PendingIncomeSheet() }
    }

    private func endLine(_ label: String, _ n: Double, strong: Bool) -> some View {
        HStack {
            Text(label).font(.system(size: 14)).foregroundStyle(strong ? Palette.text : Palette.textMuted)
            Spacer()
            Text(signed(n, doc))
                .font(.system(size: 14, weight: .semibold)).monospacedDigit()
                .foregroundStyle(n < 0 ? FinPalette.expense : FinPalette.income)
                .contentTransition(.numericText())
        }
    }
}

// MARK: - Piezas comunes

private struct OverviewHeader: View {
    let title: String
    let trailing: Text

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Palette.text)
                Spacer()
                trailing.font(.system(size: 14, weight: .semibold)).monospacedDigit()
            }
            .padding(.bottom, 10)
            Rectangle().fill(Palette.text.opacity(0.8)).frame(height: 1)
        }
    }
}

/// Una barra fina de avance; con `marker`, una raya donde deberías ir.
private struct PaceBar: View {
    let value: Double
    var marker: Double? = nil
    var height: CGFloat = 6

    var body: some View {
        let color = value > 1 ? FinPalette.expense
            : (marker.map { value > $0 } ?? (value >= 0.8)) ? Palette.warning : Palette.textMuted
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.fill(0.08))
                Capsule().fill(color).frame(width: g.size.width * min(max(value, 0), 1))
                if let marker {
                    Rectangle().fill(Palette.text)
                        .frame(width: 2, height: height + 8)
                        .offset(x: g.size.width * min(max(marker, 0), 1) - 1)
                }
            }
        }
        .frame(height: height)
        .padding(.vertical, marker == nil ? 0 : 4)
        .animation(.smooth(duration: 0.4), value: value)
    }
}
