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
    var onOpenGoals: () -> Void = {}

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
        let mes = currentMonth

        let celdas: [AnyView] = [
            AnyView(tienes(h)),
            AnyView(gastado(mes)),
            AnyView(ingresos(mes, porCobrar: porCobrar)),
            AnyView(ahorro(h))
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

    private var currentMonth: MonthProjection? {
        let c = FinanceEngine.calendar.dateComponents([.year, .month], from: Date())
        return FinanceEngine.months(from: c.year!, c.month!, horizon: 1, doc: doc).first
    }

    // MARK: Gastado, ingresos y ahorro

    private func gastado(_ mes: MonthProjection?) -> some View {
        let hoy = FinDate.todayKey()
        let dias = Set(mes?.days.map(\.date) ?? [])
        let gastado = doc.realExpenses.filter { dias.contains($0.date) && $0.date <= hoy }
            .reduce(0) { $0 + $1.amount }
        let presupuesto = mes.map { FinanceEngine.prepared(doc).budget(for: $0.id) } ?? 0
        return figure("Gastado este mes", Money.format(gastado, doc: doc),
                      color: presupuesto > 0 && gastado > presupuesto ? FinPalette.expense : Palette.text,
                      detail: Text(presupuesto > 0 ? "de \(Money.format(presupuesto, doc: doc)) del día a día" : "del día a día"))
    }

    private func ingresos(_ mes: MonthProjection?, porCobrar: Double) -> some View {
        let entro = mes.map { FinanceEngine.stats(for: $0, doc: doc).incomeSoFar } ?? 0
        let objetivo = doc.config.raw["monthlyIncomeGoal"]?.doubleValue ?? 0
        var detalle = objetivo > 0 ? Text("de \(Money.format(objetivo, doc: doc))") : Text("cobrado")
        if porCobrar > 0 {
            detalle = detalle + Text(" · \(Money.format(porCobrar, doc: doc)) por cobrar")
        }
        return figure("Ingresos del mes", Money.format(entro, doc: doc),
                      color: objetivo > 0 && entro >= objetivo ? FinPalette.income : Palette.text,
                      detail: detalle,
                      help: porCobrar > 0 ? "Marca lo que ya cobraste" : nil,
                      action: porCobrar > 0 ? { confirmingIncome = true } : nil)
    }

    private func ahorro(_ h: FinanceEngine.Holdings) -> some View {
        let year = String(FinanceEngine.calendar.component(.year, from: Date()))
        let ahorrado = h.today + doc.savingsEntries.filter { $0.date.hasPrefix(year) }.reduce(0) { $0 + $1.amount }
        let meta = doc.annualGoal
        let pct = meta > 0 ? Int((max(ahorrado, 0) / meta * 100).rounded()) : 0
        return figure("Ahorro", signed(ahorrado, doc),
                      detail: Text("de \(Money.format(meta, doc: doc)) · \(pct) %"),
                      help: "Metas y aportes", action: onOpenGoals)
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

}

// MARK: - En qué se va el mes

/// "🍔 comida fuera" → "Comida fuera": sin el emoji y con mayúscula inicial.
func financeLabel(_ s: String) -> String {
    let sinEmoji = String(s.unicodeScalars.drop { !($0.properties.isAlphabetic || $0.properties.numericType != nil) })
        .trimmingCharacters(in: .whitespaces)
    let base = sinEmoji.isEmpty ? s : sinEmoji
    let limpio = base == base.uppercased() && base.count > 3 ? base.lowercased() : base
    return limpio.prefix(1).uppercased() + limpio.dropFirst()
}

struct FinanceSpending: View {
    let month: MonthProjection
    let doc: FinancesDocument

    @Environment(FinanceStore.self) private var store
    @State private var editing: String?
    @State private var draft = ""
    @State private var showingFixed = false

    private struct Cat: Identifiable {
        let id: String
        var spent: Double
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
            } else {
                out[n] = Cat(id: n, spent: gastos[n] ?? 0)
            }
        }
        return out.values.sorted { $0.spent > $1.spent }
    }

    static func title(_ note: String?, _ category: String) -> String {
        if let n = note?.trimmingCharacters(in: .whitespaces), !n.isEmpty { return financeLabel(n) }
        return financeLabel(category)
    }

    var body: some View {
        let hoy = FinDate.todayKey()
        let ym = month.id
        let dias = Set(month.days.map(\.date))
        let hastaHoy = doc.realExpenses.filter { dias.contains($0.date) && $0.date <= hoy }
        let cats = Self.merge(Dictionary(hastaHoy.map { ($0.category, $0.amount) }, uniquingKeysWith: +))
        let variable = hastaHoy.reduce(0) { $0 + $1.amount }
        let presupuesto = FinanceEngine.prepared(doc).budget(for: ym)
        let fijos = month.days.flatMap { d in
            FinanceEngine.events(doc: doc, on: d.date).filter { $0.type == .expense }
                .map { Fixed(event: $0, date: d.date, paid: doc.paidFixed.contains("\($0.id)|\(ym)")) }
        }
        let totalFijos = fijos.reduce(0) { $0 + $1.event.amount }
        let porPagar = fijos.filter { !$0.paid }
        let esteMes = hoy.hasPrefix(ym)
        let esperado: Double? = esteMes
            ? presupuesto * Double(Int(hoy.suffix(2)) ?? 0) / Double(month.days.count) : nil

        VStack(alignment: .leading, spacing: 0) {
            OverviewHeader(title: "En qué se va \(DateFormatter.es("MMMM").string(from: FinDate.date(ym + "-01")))",
                           trailing: Text(Money.format(variable + totalFijos, doc: doc)))

            // El día a día: lo gastado frente al presupuesto, con una raya
            // donde deberías ir a esta altura del mes.
            HStack(alignment: .firstTextBaseline) {
                Text("Día a día").font(.system(size: 13)).foregroundStyle(Palette.textMuted)
                Spacer()
                if presupuesto > 0 {
                    Text(Money.format(variable, doc: doc))
                        .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(Palette.text)
                    + Text(" de \(Money.format(presupuesto, doc: doc))")
                        .font(.system(size: 13)).foregroundColor(Palette.textFaint)
                }
            }
            .padding(.top, 16).padding(.bottom, 8)
            if presupuesto > 0 {
                PaceBar(value: variable / presupuesto, marker: esperado.map { $0 / presupuesto }, height: 4)
                    .help(esperado.map { e in
                        variable > e ? "\(Money.format(variable - e, doc: doc)) por encima de lo esperado a hoy (la raya)"
                                     : "\(Money.format(e - variable, doc: doc)) por debajo de lo esperado a hoy (la raya)"
                    } ?? "")
                    .padding(.bottom, 10)
            }
            if cats.isEmpty {
                Text("Nada anotado todavía.")
                    .font(.system(size: 14)).foregroundStyle(Palette.textFaint)
                    .padding(.vertical, 10)
            }
            ForEach(cats) { c in categoryRow(c) }

            if !fijos.isEmpty {
                Button {
                    withAnimation(.smooth(duration: 0.25)) { showingFixed.toggle() }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("Fijos").font(.system(size: 13)).foregroundStyle(Palette.textMuted)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Palette.textFaint)
                            .rotationEffect(.degrees(showingFixed || !porPagar.isEmpty ? 90 : 0))
                        Spacer()
                        Text(porPagar.isEmpty ? "todo pagado · \(Money.format(totalFijos, doc: doc))"
                             : "\(Money.format(porPagar.reduce(0) { $0 + $1.event.amount }, doc: doc)) por pagar")
                            .font(.system(size: 13)).monospacedDigit()
                            .foregroundStyle(Palette.textFaint)
                    }
                    .padding(.top, 22).padding(.bottom, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                // Lo pagado se pliega; lo que falta se ve siempre.
                ForEach(fijos.filter { showingFixed || !$0.paid }) { f in fixedRow(f, hoy: hoy, ym: ym) }
            }
        }
    }

    private func row<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(Palette.hairlineFaint).frame(height: 1)
            HStack(alignment: .firstTextBaseline, spacing: 10) { content() }
                .font(.system(size: 14))
                .padding(.vertical, 10)
        }
    }

    private func categoryRow(_ c: Cat) -> some View {
        let limite = doc.categoryBudgets[c.id] ?? 0
        return VStack(spacing: 0) {
            row {
                Text(financeLabel(c.id)).foregroundStyle(Palette.text).lineLimit(1)
                Spacer(minLength: 8)
                if editing == c.id {
                    DarkField(placeholder: "Límite al mes", text: $draft, width: 110, kind: .amount)
                        .onSubmit { commit(c.id) }
                    Button("Listo") { commit(c.id) }
                        .buttonStyle(.pressable)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.accent)
                } else {
                    if limite > 0 {
                        Text("de \(Money.format(limite, doc: doc))")
                            .font(.system(size: 12)).foregroundStyle(Palette.textFaint)
                    }
                    Text(Money.format(c.spent, doc: doc))
                        .monospacedDigit()
                        .foregroundStyle(limite > 0 && c.spent > limite ? FinPalette.expense : Palette.text)
                }
            }
            if limite > 0 && editing != c.id {
                PaceBar(value: c.spent / limite, height: 2).padding(.bottom, 8)
            }
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button(limite > 0 ? "Cambiar límite…" : "Poner límite…") {
                draft = limite > 0 ? String(Int(limite)) : ""
                editing = c.id
            }
            if limite > 0 {
                Button("Quitar límite") { store.setCategoryBudget(c.id, 0) }
            }
        }
        .help("Clic derecho para poner un límite")
    }

    private func fixedRow(_ f: Fixed, hoy: String, ym: String) -> some View {
        Button {
            withAnimation(.smooth(duration: 0.3)) { store.togglePaid(f.event.id, yearMonth: ym) }
        } label: {
            row {
                Image(systemName: f.paid ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13))
                    .foregroundStyle(f.paid ? Palette.textFaint : Palette.textMuted)
                Text(Self.title(f.event.note, f.event.category))
                    .foregroundStyle(f.paid ? Palette.textFaint : Palette.text).lineLimit(1)
                Spacer(minLength: 8)
                if !f.paid {
                    Text(shortDay(f.date)).font(.system(size: 12))
                        .foregroundStyle(f.date < hoy ? Palette.warning : Palette.textFaint)
                }
                Text(Money.format(f.event.amount, doc: doc))
                    .monospacedDigit()
                    .foregroundStyle(f.paid ? Palette.textFaint : Palette.text)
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
            OverviewHeader(title: "Lo que viene", trailing: Text(""))
            if lista.isEmpty {
                Text("Nada más este mes.")
                    .font(.system(size: 14)).foregroundStyle(Palette.textFaint)
                    .padding(.vertical, 12)
            }
            ForEach(lista) { c in
                let fila = VStack(spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text(c.date <= hoy ? "Atrasado" : shortDay(c.date))
                            .font(.system(size: 13)).monospacedDigit()
                            .foregroundStyle(c.date <= hoy ? Palette.warning : Palette.textFaint)
                            .frame(width: 60, alignment: .leading)
                        Text(financeLabel(c.title))
                            .font(.system(size: 14)).foregroundStyle(Palette.text).lineLimit(1)
                        if c.pending {
                            Text("por cobrar")
                                .font(.system(size: 12)).foregroundStyle(Palette.textFaint)
                        }
                        Spacer(minLength: 8)
                        Text((c.isIncome ? "+" : "−") + Money.format(c.amount, doc: doc))
                            .font(.system(size: 14)).monospacedDigit()
                            .foregroundStyle(c.isIncome ? FinPalette.income : Palette.text)
                    }
                    .padding(.vertical, 10)
                    Rectangle().fill(Palette.hairlineFaint).frame(height: 1)
                }
                .contentShape(Rectangle())
                if c.pending {
                    Button { confirmingIncome = true } label: { fila }
                        .buttonStyle(.pressable)
                        .help("Marca lo que ya cobraste")
                } else {
                    fila
                }
            }
            if let o {
                VStack(spacing: 6) {
                    endLine(o.pending > 0 ? "Fin de mes, si cobras" : "Fin de mes", o.endBalance, strong: true)
                    if o.pending > 0 {
                        endLine("Fin de mes, si no cobras", o.safeEndBalance, strong: false)
                    }
                }
                .padding(.top, 18)
            }
        }
        .sheet(isPresented: $confirmingIncome) { PendingIncomeSheet() }
    }

    private func endLine(_ label: String, _ n: Double, strong: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.system(size: 13)).foregroundStyle(strong ? Palette.text : Palette.textMuted)
            Spacer()
            Text(signed(n, doc))
                .font(.system(size: strong ? 16 : 14, weight: strong ? .semibold : .regular)).monospacedDigit()
                .foregroundStyle(n < 0 ? FinPalette.expense : (strong ? Palette.text : Palette.textMuted))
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
                trailing.font(.system(size: 15, weight: .semibold)).monospacedDigit()
                    .foregroundColor(Palette.text)
            }
            .padding(.bottom, 12)
            Rectangle().fill(Palette.hairline).frame(height: 1)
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
            : (marker.map { value > $0 + 0.02 } ?? (value >= 0.8)) ? Palette.warning : Palette.textMuted
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.fill(0.07))
                Capsule().fill(color).frame(width: g.size.width * min(max(value, 0), 1))
                if let marker {
                    Rectangle().fill(Palette.text)
                        .frame(width: 1.5, height: height + 8)
                        .offset(x: g.size.width * min(max(marker, 0), 1) - 1)
                }
            }
        }
        .frame(height: height)
        .padding(.vertical, marker == nil ? 0 : 4)
        .animation(.smooth(duration: 0.4), value: value)
    }
}
