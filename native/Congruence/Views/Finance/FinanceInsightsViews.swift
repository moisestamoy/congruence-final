import SwiftUI

// Lo que va debajo de "En qué se va" y "Lo que viene", y el "¿Y si…?" de la
// planilla. El mismo estilo: filas con una raya fina, sin cajas ni emojis.

private func day(_ key: String) -> String {
    DateFormatter.es("d MMM").string(from: FinDate.date(key))
}

private func money(_ n: Double, _ doc: FinancesDocument) -> String {
    (n < 0 ? "−" : "") + Money.format(n, doc: doc)
}

private func percent(_ x: Double) -> String {
    "\(Int((x * 100).rounded())) %"
}

private struct SubHeader: View {
    let title: String
    var trailing: String = ""
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.textMuted)
            Spacer()
            Text(trailing).font(.system(size: 12)).monospacedDigit().foregroundStyle(Palette.textFaint)
        }
        .padding(.top, 22)
        .padding(.bottom, 4)
    }
}

/// Una fila: a la izquierda lo que es, a la derecha cuánto; debajo, una
/// aclaración en gris si hace falta.
private struct InsightRow<Trailing: View>: View {
    var lead: String? = nil
    var leadColor: Color = Palette.textFaint
    let title: String
    var note: String? = nil
    var sub: String? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                if let lead {
                    Text(lead).font(.system(size: 13)).monospacedDigit().foregroundStyle(leadColor)
                        .frame(width: 60, alignment: .leading)
                }
                Text(title).font(.system(size: 14)).foregroundStyle(Palette.text).lineLimit(1)
                if let note {
                    Text(note).font(.system(size: 12)).foregroundStyle(Palette.textFaint).lineLimit(1)
                }
                Spacer(minLength: 8)
                trailing
            }
            if let sub {
                Text(sub).font(.system(size: 12)).foregroundStyle(Palette.textFaint)
                    .padding(.leading, lead == nil ? 0 : 74)
                    .padding(.top, 3)
            }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairlineFaint).frame(height: 1) }
    }
}

private struct Amount: View {
    let text: String
    var color: Color = Palette.text
    var body: some View {
        Text(text).font(.system(size: 14)).monospacedDigit().foregroundStyle(color)
    }
}

// MARK: - ¿Y si…?

/// Encima de la planilla: escribes "moto 500 el 20" y la planilla lo cuenta
/// sin guardarlo. Con clic derecho, se anota de verdad.
struct ScenarioBar: View {
    @Binding var scenarios: [FinanceEngine.Scenario]
    let impact: FinanceEngine.ScenarioImpact?
    let doc: FinancesDocument

    @Environment(FinanceStore.self) private var store
    @Environment(\.isCompact) private var isCompact
    @State private var writing = false
    @State private var text = ""
    @State private var failed = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                if writing {
                    TextField("moto 500 el 20  ·  +300 el 25  ·  netflix 13 cada mes", text: $text)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .focused($focused)
                        .onAppear { focused = true }
                        .onSubmit(add)
                        #if os(macOS)
                        .onExitCommand { writing = false; text = "" }
                        #endif
                        .padding(.vertical, 8)
                        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
                        .frame(maxWidth: 460)
                    if failed {
                        Text("Falta el monto").font(.system(size: 12)).foregroundStyle(Palette.warning)
                    }
                    Button("Listo") { add(); writing = false }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.textMuted)
                        .buttonStyle(.pressable)
                } else {
                    Button {
                        writing = true
                        focused = true
                    } label: {
                        Text("¿Y si…?")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Palette.textMuted)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .help("Prueba un gasto o un ingreso en la planilla sin guardarlo")
                }
                Spacer(minLength: 0)
                if !scenarios.isEmpty {
                    Button("Quitar todo") { withAnimation(.smooth) { scenarios.removeAll() } }
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.textFaint)
                        .buttonStyle(.pressable)
                }
            }

            if !scenarios.isEmpty {
                FlowRow(spacing: 18) {
                    ForEach(scenarios) { s in chip(s) }
                }
                if let impact { summary(impact) }
            }
        }
        .animation(.smooth(duration: 0.25), value: scenarios)
        .animation(.smooth(duration: 0.2), value: writing)
    }

    private func add() {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        if let s = FinanceEngine.parseScenario(text) {
            scenarios.append(s)
            text = ""
            failed = false
        } else {
            failed = true
        }
    }

    private func chip(_ s: FinanceEngine.Scenario) -> some View {
        HStack(spacing: 6) {
            Text(s.label).foregroundStyle(Palette.text)
            Text((s.isIncome ? "+" : "−") + Money.format(s.amount, doc: doc))
                .monospacedDigit()
                .foregroundStyle(s.isIncome ? FinPalette.income : Palette.text)
            Text(s.monthly ? "cada mes desde el \(day(s.date))" : day(s.date))
                .foregroundStyle(Palette.textFaint)
            Button {
                scenarios.removeAll { $0.id == s.id }
            } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Palette.textFaint)
                    .padding(4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .help("Quitar")
        }
        .font(.system(size: 13))
        .contextMenu {
            Button("Anotarlo de verdad") {
                store.add(date: s.date, type: s.isIncome ? .income : .expense, amount: s.amount,
                          category: s.isIncome ? "Ingresos" : "📦 Otros", isRecurring: s.monthly, note: s.label)
                scenarios.removeAll { $0.id == s.id }
            }
        }
    }

    @ViewBuilder
    private func summary(_ i: FinanceEngine.ScenarioImpact) -> some View {
        let texto: Text = {
            if let neg = i.firstNegative {
                return Text("Con esto quedarías en negativo el \(day(neg)).").foregroundColor(FinPalette.expense)
            }
            if abs(i.lowAfter.balance - i.lowBefore.balance) < 0.5 {
                return Text("Tu saldo más bajo no cambia: \(money(i.lowAfter.balance, doc)) el \(day(i.lowAfter.date)).")
                    .foregroundColor(Palette.textMuted)
            }
            return Text("Tu saldo más bajo pasa de \(money(i.lowBefore.balance, doc)) a ")
                .foregroundColor(Palette.textMuted)
                + Text(money(i.lowAfter.balance, doc)).foregroundColor(Palette.text).fontWeight(.semibold)
                + Text(" (\(day(i.lowAfter.date))).").foregroundColor(Palette.textMuted)
        }()
        texto.font(.system(size: 13)).monospacedDigit()
    }
}

/// Elementos uno al lado del otro que bajan de línea cuando no entran.
private struct FlowRow: Layout {
    var spacing: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ancho = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, fila: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let t = s.sizeThatFits(.unspecified)
            if x > 0, x + t.width > ancho { x = 0; y += fila + 8; fila = 0 }
            x += t.width + spacing
            maxX = max(maxX, x - spacing)
            fila = max(fila, t.height)
        }
        return CGSize(width: min(maxX, ancho), height: y + fila)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, fila: CGFloat = 0
        for s in subviews {
            let t = s.sizeThatFits(.unspecified)
            if x > bounds.minX, x + t.width > bounds.maxX { x = bounds.minX; y += fila + 8; fila = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(t))
            x += t.width + spacing
            fila = max(fila, t.height)
        }
    }
}

// MARK: - Lo que se repite: gastos hormiga y suscripciones

struct FinanceRepeats: View {
    let doc: FinancesDocument
    @Environment(FinanceStore.self) private var store

    var body: some View {
        let pequeños = FinanceEngine.smallRepeats(doc: doc)
        let subs = FinanceEngine.subscriptions(doc: doc)
        let alMes = subs.reduce(0) { $0 + $1.amount }
        let hoy = FinDate.todayKey()

        VStack(alignment: .leading, spacing: 0) {
            OverviewHeader(title: "Lo que se repite", trailing: Text(""))

            SubHeader(title: "Pequeños gastos, últimos 30 días",
                      trailing: pequeños.isEmpty ? "" : money(pequeños.reduce(0) { $0 + $1.total }, doc))
            if pequeños.isEmpty {
                Text("Nada pequeño que se repita.")
                    .font(.system(size: 14)).foregroundStyle(Palette.textFaint).padding(.vertical, 10)
            }
            ForEach(pequeños) { p in
                InsightRow(title: p.label, note: "\(p.count) veces",
                           sub: "A este ritmo, \(money(p.perYear, doc)) al año") {
                    Amount(text: money(p.total, doc))
                }
            }

            SubHeader(title: "Suscripciones",
                      trailing: subs.isEmpty ? "" : "\(money(alMes, doc)) al mes · \(money(alMes * 12, doc)) al año")
            if subs.isEmpty {
                Text("No se ve ninguna.")
                    .font(.system(size: 14)).foregroundStyle(Palette.textFaint).padding(.vertical, 10)
            }
            ForEach(subs) { s in
                InsightRow(lead: s.next == hoy ? "Hoy" : day(s.next),
                           leadColor: s.next <= FinanceEngine.addDays(2, to: hoy) ? Palette.warning : Palette.textFaint,
                           title: s.label, note: s.isFixed ? nil : "se repite cada mes") {
                    if !s.isFixed {
                        Button("Pasar a fijos") {
                            store.add(date: s.next, type: .expense, amount: s.amount,
                                      category: s.category, isRecurring: true, note: s.label)
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.accent)
                        .buttonStyle(.pressable)
                        .help("Se agrega a tus fijos y te aviso un día antes de cada cobro")
                    }
                    Amount(text: money(s.amount, doc))
                }
            }
        }
    }
}

// MARK: - La semana y el colchón

struct FinanceWeekPanel: View {
    let doc: FinancesDocument

    var body: some View {
        let w = FinanceEngine.weekReview(doc: doc)

        VStack(alignment: .leading, spacing: 0) {
            if let w {
                OverviewHeader(title: w.isCurrent ? "Tu semana" : "La semana pasada",
                               trailing: Text("\(day(w.start)) – \(day(w.end))").foregroundColor(Palette.textMuted))
                let p = w.start.split(separator: "-").compactMap { Int($0) }
                if p.count == 3 {
                    WeekBarsChart(month: FinanceEngine.months(from: p[0], p[1], horizon: 2, doc: doc),
                                  start: w.start, end: w.end,
                                  dailyBudget: FinanceEngine.dailyBudget(doc: doc, on: w.end).rounded(.up),
                                  doc: doc)
                        .padding(.top, 16).padding(.bottom, 4)
                }
                InsightRow(title: "Día a día", sub: w.spent > w.plan
                           ? "\(money(w.spent - w.plan, doc)) por encima del plan"
                           : "\(money(w.plan - w.spent, doc)) por debajo del plan") {
                    Amount(text: "\(money(w.spent, doc)) de \(money(w.plan, doc))",
                           color: w.spent > w.plan ? FinPalette.expense : Palette.text)
                }
                if let t = w.top {
                    InsightRow(title: "Donde más", note: t.name, sub: comparison(t.value, t.usual)) {
                        Amount(text: money(t.value, doc))
                    }
                }
                InsightRow(title: "Sin anotar") {
                    Amount(text: w.unrecorded.isEmpty ? "Ninguno"
                           : (w.unrecorded.count == 1 ? "1 día" : "\(w.unrecorded.count) días"),
                           color: w.unrecorded.isEmpty ? Palette.textMuted : Palette.warning)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Para esta semana").font(.system(size: 12)).foregroundStyle(Palette.textFaint)
                    Text(w.action).font(.system(size: 15, weight: .medium)).foregroundStyle(Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 14)
            }
        }
    }

    private func comparison(_ value: Double, _ usual: Double) -> String? {
        guard usual > 0 else { return nil }
        let r = value / usual
        if r >= 1.8 { return "Más del doble de lo normal (\(money(usual, doc)) por semana)" }
        if r >= 1.2 { return "\(percent(r - 1)) más que lo normal" }
        if r <= 0.8 { return "\(percent(1 - r)) menos que lo normal" }
        return "Como siempre"
    }
}

// MARK: - Colchón

struct FinanceCushionPanel: View {
    let doc: FinancesDocument

    var body: some View {
        if let c = FinanceEngine.cushion(doc: doc) {
            VStack(alignment: .leading, spacing: 0) {
                OverviewHeader(title: "Colchón",
                               trailing: Text("meta \(Int(FinanceEngine.Cushion.goalMonths)) meses")
                                   .foregroundColor(Palette.textMuted))
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(String(format: "%.1f", c.months).replacingOccurrences(of: ".", with: ","))
                        .font(.system(size: 25, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(c.months < 1 ? FinPalette.expense : Palette.text)
                    Text(c.months == 1 ? "mes cubierto" : "meses cubiertos")
                        .font(.system(size: 13)).foregroundStyle(Palette.textMuted)
                    Spacer()
                    Text("sin ingresos llegas al \(day(c.until))")
                        .font(.system(size: 13)).foregroundStyle(Palette.textMuted)
                }
                .padding(.top, 14)
                ShareBar(value: min(c.months / FinanceEngine.Cushion.goalMonths, 1),
                         color: c.months < 1 ? FinPalette.expense : Palette.text)
                    .padding(.top, 10)
                HStack {
                    Text("Un mes cuesta \(money(c.monthlyCost, doc))")
                    Spacer()
                    if c.missing > 0 { Text("Faltan \(money(c.missing, doc))") }
                }
                .font(.system(size: 12)).monospacedDigit().foregroundStyle(Palette.textFaint)
                .padding(.top, 8)
            }
        }
    }
}

/// Una barra fina de proporción, sin colores de alarma.
struct ShareBar: View {
    let value: Double
    var color: Color = Palette.textMuted
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.fill(0.07))
                Capsule().fill(color).frame(width: max(2, g.size.width * min(max(value, 0), 1)))
            }
        }
        .frame(height: 3)
    }
}

// MARK: - Tu ánimo y el gasto

struct FinanceMood: View {
    let doc: FinancesDocument
    @Environment(WhoopStore.self) private var whoop
    @Environment(HabitStore.self) private var habits

    var body: some View {
        let hoy = FinDate.todayKey()
        let recuperacion = whoop.days.compactMapValues(\.recovery)
        var congruencia: [String: Int] = [:]
        var k = FinanceEngine.addDays(-90, to: hoy)
        while k < hoy {
            congruencia[k] = habits.congruence(on: k)
            k = FinanceEngine.addDays(1, to: k)
        }
        let lineas = FinanceEngine.moodSpending(doc: doc, recovery: recuperacion, congruence: congruencia)

        return VStack(alignment: .leading, spacing: 0) {
            OverviewHeader(title: "Gasto y ánimo",
                           trailing: Text("últimos 90 días").foregroundColor(Palette.textMuted))
            if lineas.isEmpty {
                Text("Todavía hay pocos días con WHOOP o hábitos marcados para comparar.")
                    .font(.system(size: 13)).foregroundStyle(Palette.textFaint).padding(.vertical, 12)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(lineas, id: \.label) { m in
                InsightRow(title: m.label == "Recuperación" ? "Recuperación de WHOOP" : "Hábitos del día",
                           sub: sentence(m)) {
                    Text(m.goodLabel.lowercased() + " ").foregroundColor(Palette.textFaint)
                        .font(.system(size: 12))
                    Amount(text: money(m.good, doc))
                    Text("  " + m.badLabel.lowercased() + " ").foregroundColor(Palette.textFaint)
                        .font(.system(size: 12))
                    Amount(text: money(m.bad, doc), color: m.difference >= 0.15 ? Palette.warning : Palette.text)
                }
            }
        }
    }

    private func sentence(_ m: FinanceEngine.MoodSpend) -> String {
        let cuando = m.label == "Recuperación" ? "Los días en rojo" : "Los días que cumples menos de la mitad"
        if m.difference >= 0.15 { return "\(cuando) gastas un \(percent(m.difference)) más por día." }
        if m.difference <= -0.15 { return "\(cuando) gastas un \(percent(-m.difference)) menos por día." }
        return "No cambia mucho: gastas parecido."
    }
}

// MARK: - Tu dinero por pilar

struct FinancePillars: View {
    let month: MonthProjection
    let doc: FinancesDocument
    @Environment(FinanceStore.self) private var store
    @Environment(PillarStore.self) private var pillars
    @State private var open: String?

    var body: some View {
        let marcados = Set(PillarId.allCases.filter { pillars.pillar($0).enFoco })
        let enFoco = marcados.count == PillarId.allCases.count ? [] : marcados
        let gastado = FinanceEngine.pillarSpending(month: month, doc: doc)
        // Un pilar en foco sin gasto también sale, con su 0 %.
        let lista = gastado.isEmpty ? [] : gastado + PillarId.allCases
            .filter { pil in enFoco.contains(pil) && !gastado.contains { $0.pillar == pil } }
            .map { FinanceEngine.PillarSpend(pillar: $0, total: 0, share: 0, categories: []) }

        VStack(alignment: .leading, spacing: 0) {
            OverviewHeader(title: "Por pilar",
                           trailing: Text(FinDate.monthTitle(month.year, month.month)).foregroundColor(Palette.textMuted))
            if lista.isEmpty {
                Text("Este mes todavía no hay gastos anotados.")
                    .font(.system(size: 13)).foregroundStyle(Palette.textFaint).padding(.vertical, 10)
            }
            HStack(alignment: .center, spacing: 24) {
                if !lista.isEmpty {
                    PillarDonut(items: lista, focus: enFoco, doc: doc)
                }
                VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lista.enumerated()), id: \.element.id) { i, p in
                let id = p.id
                VStack(alignment: .leading, spacing: 0) {
                    Button { withAnimation(.smooth(duration: 0.2)) { open = open == id ? nil : id } } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Circle().fill(PillarDonut.color(i, p, focus: enFoco)).frame(width: 7, height: 7)
                                Text(p.pillar?.label ?? "Lo básico").font(.system(size: 14)).foregroundStyle(Palette.text)
                                if let pil = p.pillar, enFoco.contains(pil) {
                                    Text("en foco").font(.system(size: 12)).foregroundStyle(Palette.accent)
                                }
                                Spacer(minLength: 8)
                                Text(percent(p.share)).font(.system(size: 12)).monospacedDigit()
                                    .foregroundStyle(Palette.textFaint)
                                Amount(text: money(p.total, doc))
                            }
                        }
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .help("Ver y mover sus categorías")

                    if open == id {
                        ForEach(p.categories, id: \.self) { c in
                            HStack {
                                Text(c).font(.system(size: 13)).foregroundStyle(Palette.textMuted)
                                Spacer()
                                Menu {
                                    ForEach(PillarId.allCases) { pil in
                                        Button(pil.label) { store.setCategoryPillar(c, pil) }
                                    }
                                    Divider()
                                    Button("Lo básico") { store.setCategoryPillar(c, nil) }
                                } label: {
                                    Text("Mover").font(.system(size: 12)).foregroundStyle(Palette.accent)
                                }
                                .menuStyle(.button)
                                .buttonStyle(.plain)
                                .fixedSize()
                            }
                            .padding(.leading, 14)
                            .padding(.vertical, 4)
                        }
                        .padding(.bottom, 8)
                    }
                    Rectangle().fill(Palette.hairlineFaint).frame(height: 1)
                }
            }
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.top, lista.isEmpty ? 0 : 14)
        }
    }

    /// Un pilar en foco que casi no recibe nada: es lo que vale la pena ver.
    private func warning(_ lista: [FinanceEngine.PillarSpend], enFoco: Set<PillarId>) -> String? {
        guard !lista.isEmpty else { return nil }
        for p in PillarId.allCases where enFoco.contains(p) {
            let share = lista.first { $0.pillar == p }?.share ?? 0
            if share < 0.05 {
                return "\(p.label) está en foco y se lleva el \(percent(share)) de lo que gastas."
            }
        }
        return nil
    }
}

// MARK: - Calendario de pagos

struct PaymentCalendarView: View {
    let year: Int
    let month: Int
    let doc: FinancesDocument
    @State private var selected: String?

    var body: some View {
        let dias = FinanceEngine.paymentCalendar(year: year, month: month, doc: doc)
        let semanas = FinanceEngine.paymentWeeks(dias)
        let total = dias.reduce(0) { $0 + $1.out }
        let media = semanas.isEmpty ? 0 : total / Double(semanas.count)
        let pesada = semanas.max { $0.out < $1.out }
        let hoy = FinDate.todayKey()
        let primerDia = (FinanceEngine.calendar.component(.weekday, from: FinDate.date(dias[0].date)) + 5) % 7
        let celdas: [FinanceEngine.PaymentDay?] = Array(repeating: nil, count: primerDia) + dias.map { Optional($0) }
        let filas = stride(from: 0, to: celdas.count, by: 7).map { Array(celdas[$0..<min($0 + 7, celdas.count)]) }

        VStack(alignment: .leading, spacing: 0) {
            OverviewHeader(title: "Pagos de \(FinDate.monthTitle(year, month).lowercased())",
                           trailing: Text(money(total, doc)))
            HStack(spacing: 0) {
                ForEach(["L", "M", "X", "J", "V", "S", "D"], id: \.self) { d in
                    Text(d).font(.system(size: 11)).foregroundStyle(Palette.textFaint)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text("Semana").font(.system(size: 11)).foregroundStyle(Palette.textFaint)
                    .frame(width: 70, alignment: .trailing)
            }
            .padding(.top, 12).padding(.bottom, 6)

            ForEach(filas.indices, id: \.self) { i in
                let fila = filas[i]
                let semana = i < semanas.count ? semanas[i].out : 0
                let esPesada = pesada.map { $0.out == semana && semana > media * 1.3 && semana > 0 } ?? false
                HStack(alignment: .top, spacing: 0) {
                    ForEach(0..<7, id: \.self) { j in
                        if j < fila.count, let d = fila[j] {
                            cell(d, isToday: d.date == hoy)
                        } else {
                            Color.clear.frame(maxWidth: .infinity, minHeight: 34)
                        }
                    }
                    Text(semana > 0 ? money(semana.rounded(), doc) : "")
                        .font(.system(size: 12, weight: esPesada ? .semibold : .regular)).monospacedDigit()
                        .foregroundStyle(esPesada ? Palette.warning : Palette.textMuted)
                        .frame(width: 70, alignment: .trailing)
                        .padding(.top, 2)
                }
                .padding(.vertical, 4)
                .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairlineFaint).frame(height: 1) }
            }
            if let pesada, pesada.out > media * 1.3 {
                Text("La semana del \(day(pesada.start)) es la más pesada: \(money(pesada.out, doc)).")
                    .font(.system(size: 12)).foregroundStyle(Palette.textFaint)
                    .padding(.top, 10)
            }
        }
    }

    private func cell(_ d: FinanceEngine.PaymentDay, isToday: Bool) -> some View {
        let numero = Int(d.date.suffix(2)) ?? 0
        let todoPagado = !d.items.isEmpty && d.items.filter { !$0.isIncome }.allSatisfy(\.paid)
        return Button { if !d.items.isEmpty { selected = d.date } } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(numero)")
                    .font(.system(size: 11, weight: isToday ? .bold : .regular))
                    .foregroundStyle(isToday ? Palette.accent : Palette.textFaint)
                if d.out > 0 {
                    Text(Money.format(d.out.rounded(), doc: doc))
                        .font(.system(size: 13)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(todoPagado ? Palette.textFaint : Palette.text)
                }
                if d.income > 0 {
                    Text("+" + Money.format(d.income.rounded(), doc: doc))
                        .font(.system(size: 11)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(FinPalette.income)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .help(d.items.map { "\($0.label): \(Money.format($0.amount, doc: doc))" }.joined(separator: "\n"))
        .popover(isPresented: Binding(get: { selected == d.date }, set: { if !$0 { selected = nil } })) {
            VStack(alignment: .leading, spacing: 8) {
                Text(DateFormatter.es("EEEE d 'de' MMMM").string(from: FinDate.date(d.date)).capitalized)
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text)
                ForEach(d.items) { it in
                    HStack {
                        Text(it.label).foregroundStyle(it.paid ? Palette.textFaint : Palette.text)
                        if it.paid { Text(it.isIncome ? "cobrado" : "pagado").foregroundStyle(Palette.textFaint) }
                        Spacer(minLength: 16)
                        Text((it.isIncome ? "+" : "−") + Money.format(it.amount, doc: doc)).monospacedDigit()
                            .foregroundStyle(it.isIncome ? FinPalette.income : Palette.text)
                    }
                    .font(.system(size: 13))
                }
            }
            .padding(16)
            .frame(minWidth: 240)
            .presentationCompactAdaptation(.popover)
        }
    }
}

// MARK: - Tus bancos

/// Lo que dice la app de cada banco y, al lado, lo que tienes de verdad. Al
/// guardar, cada banco queda en lo real y desde ahí se va restando solo con
/// lo que anotas.
struct FinanceBanks: View {
    let doc: FinancesDocument
    var onEditAccounts: () -> Void = {}

    @Environment(FinanceStore.self) private var store
    @State private var drafts: [String: String] = [:]
    @State private var corrected: Double?
    @FocusState private var focus: String?

    private let fieldWidth: CGFloat = 100
    private let appWidth: CGFloat = 76

    var body: some View {
        let saldos = FinanceEngine.accountBalances(doc: doc)
        let bancos = saldos.filter { !$0.id.isEmpty }
        let suelto = saldos.first { $0.id.isEmpty }?.balance ?? 0
        let total = bancos.reduce(0) { $0 + $1.balance }
        let fijosSinBanco = doc.events.contains { $0.type == .expense && $0.isRecurring && ($0.account ?? "").isEmpty }
        let escrito = drafts.values.contains { AccountRow.number($0) != nil }

        VStack(alignment: .leading, spacing: 0) {
            OverviewHeader(title: "Tus bancos", trailing: Text(money(total, doc)))
            if bancos.count > 1 {
                BankSplitBar(banks: bancos.map { ($0.name, $0.balance) }, doc: doc)
                    .padding(.top, 16)
            }
            if bancos.isEmpty {
                Button("Agregar bancos", action: onEditAccounts)
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.accent)
                    .buttonStyle(.pressable)
                    .padding(.vertical, 12)
            } else {
                HStack(spacing: 12) {
                    Spacer()
                    Text("En la app").frame(width: appWidth, alignment: .trailing)
                    Text("En el banco").frame(width: fieldWidth, alignment: .trailing)
                }
                .font(.system(size: 11)).foregroundStyle(Palette.textFaint)
                .padding(.top, 12).padding(.bottom, 2)
            }
            ForEach(bancos) { b in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(b.name).font(.system(size: 14)).foregroundStyle(Palette.text).lineLimit(1)
                        .layoutPriority(1)
                    Spacer(minLength: 0)
                    Text(money(b.balance, doc))
                        .font(.system(size: 14)).monospacedDigit()
                        .foregroundStyle(b.balance < 0 ? FinPalette.expense : Palette.textMuted)
                        .frame(width: appWidth, alignment: .trailing)
                    TextField("", text: Binding(get: { drafts[b.id] ?? "" }, set: { drafts[b.id] = $0 }),
                              prompt: Text("—").foregroundColor(Palette.textFaint))
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, weight: .medium)).monospacedDigit()
                        .multilineTextAlignment(.trailing)
                        .focused($focus, equals: b.id)
                        .onSubmit(save)
                        #if os(iOS)
                        .keyboardType(.numbersAndPunctuation)
                        #endif
                        .padding(.horizontal, 10)
                        .frame(width: fieldWidth, height: 30)
                        .background(Palette.fill(focus == b.id ? 0.09 : 0.05), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6)
                            .stroke(focus == b.id ? Palette.accent.opacity(0.7) : Palette.hairline, lineWidth: 1))
                }
                .padding(.vertical, 8)
                .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairlineFaint).frame(height: 1) }
            }
            if abs(suelto) >= 0.005 {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("Sin banco").font(.system(size: 14)).foregroundStyle(Palette.textMuted)
                    if fijosSinBanco {
                        Menu {
                            ForEach(bancos) { b in
                                Button(b.name) { store.assignUnbankedFixed(to: b.id) }
                            }
                        } label: {
                            Text("Asignar fijos a un banco").font(.system(size: 12)).foregroundStyle(Palette.accent)
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .fixedSize()
                        .help("Los fijos que no dicen de qué banco salen")
                    }
                    Spacer(minLength: 8)
                    Text(money(suelto, doc))
                        .font(.system(size: 14)).monospacedDigit()
                        .foregroundStyle(suelto < 0 ? FinPalette.expense : Palette.textMuted)
                        .frame(width: appWidth, alignment: .trailing)
                    Color.clear.frame(width: fieldWidth, height: 1)
                }
                .padding(.vertical, 10)
                .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairlineFaint).frame(height: 1) }
            }
            if !bancos.isEmpty {
                HStack(alignment: .center, spacing: 16) {
                    if let corrected {
                        Text(resultText(corrected))
                            .font(.system(size: 12)).foregroundStyle(Palette.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Button("Editar bancos", action: onEditAccounts)
                            .font(.system(size: 12)).foregroundStyle(Palette.textFaint)
                            .buttonStyle(.pressable)
                    }
                    Spacer(minLength: 0)
                    Button(action: save) {
                        Text("Guardar")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(escrito ? Palette.base : Palette.textFaint)
                            .padding(.horizontal, 16)
                            .frame(width: fieldWidth, height: 30)
                            .background(escrito ? Palette.accent : Palette.fill(0.05), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(escrito ? .clear : Palette.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.pressable)
                    .disabled(!escrito)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Cada banco queda con lo que escribiste y la planilla se ajusta")
                }
                .padding(.top, 14)
            }
        }
        .animation(.smooth(duration: 0.2), value: corrected)
        .animation(.smooth(duration: 0.15), value: escrito)
    }

    private func resultText(_ d: Double) -> String {
        if abs(d) < 0.5 { return "Al día. No había diferencia." }
        return d > 0 ? "Al día. La app contaba \(money(d, doc)) de más."
                     : "Al día. Tenías \(money(-d, doc)) más de lo que contaba la app."
    }

    private func save() {
        let reales = drafts.compactMapValues { AccountRow.number($0) }
        guard !reales.isEmpty else { return }
        corrected = store.reconcileAccounts(reales)
        drafts = [:]
        focus = nil
    }
}
