import SwiftUI
import Charts

// Los gráficos de Finanzas: un solo acento y grises. Cada uno lleva arriba una
// línea de lectura: sin tocar nada dice lo importante; al pasar el puntero (o
// tocar en el teléfono) por un día, dice qué pasó ese día.

private func compact(_ n: Double, _ symbol: String) -> String {
    let a = abs(n)
    let s: String
    if a >= 1000 { s = String(format: "%.1fk", a / 1000).replacingOccurrences(of: ".0k", with: "k") }
    else { s = String(Int(a.rounded())) }
    return (n < 0 ? "−" : "") + symbol + s.replacingOccurrences(of: ".", with: ",")
}

/// "€" o "$", según la moneda de la planilla.
private func currencySymbol(_ doc: FinancesDocument) -> String {
    String(Money.format(0, doc: doc).filter { !$0.isNumber })
}

private func money(_ n: Double, _ doc: FinancesDocument) -> String {
    (n < 0 ? "−" : "") + Money.format(abs(n), doc: doc)
}

/// "Martes 16 dic".
private func dayTitle(_ key: String) -> String {
    DateFormatter.es("EEEE d MMM").string(from: FinDate.date(key)).sentenceCased
}

/// Los gastos anotados de un día, del más grande al más chico.
private func dayItems(_ key: String, _ doc: FinancesDocument) -> [(name: String, amount: Double)] {
    doc.realExpenses.filter { $0.date == key }
        .sorted { $0.amount > $1.amount }
        .map { (FinanceSpending.title($0.note, $0.category), $0.amount) }
}

private extension View {
    /// Ejes discretos: etiquetas pequeñas en gris y rejilla casi invisible.
    func quietAxes(symbol: String, days stride: Int = 7) -> some View {
        self
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: stride)) { _ in
                    AxisValueLabel(format: .dateTime.day(), centered: false)
                        .font(.system(size: 10))
                        .foregroundStyle(Palette.textFaint)
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine().foregroundStyle(Palette.hairlineFaint)
                    AxisValueLabel {
                        if let d = v.as(Double.self) {
                            Text(compact(d, symbol)).font(.system(size: 10)).foregroundStyle(Palette.textFaint)
                        }
                    }
                }
            }
    }

    /// Pasar el puntero por el gráfico elige el día que está debajo; en el
    /// teléfono, tocar. `snap` redondea al día más cercano (líneas); sin él,
    /// cuenta el día en el que cae el puntero (barras).
    func pickDay(_ day: Binding<Date?>, snap: Bool = true) -> some View {
        chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    #if os(macOS)
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let p): day.wrappedValue = dayAt(p, proxy, geo, snap: snap)
                        case .ended: day.wrappedValue = nil
                        }
                    }
                    #else
                    .onTapGesture { p in
                        let d = dayAt(p, proxy, geo, snap: snap)
                        day.wrappedValue = d == day.wrappedValue ? nil : d
                    }
                    #endif
            }
        }
    }
}

private func dayAt(_ p: CGPoint, _ proxy: ChartProxy, _ geo: GeometryProxy, snap: Bool) -> Date? {
    guard let plot = proxy.plotFrame else { return nil }
    let x = p.x - geo[plot].origin.x
    guard x >= 0, x <= geo[plot].width, let d: Date = proxy.value(atX: x) else { return nil }
    return FinanceEngine.calendar.startOfDay(for: snap ? d.addingTimeInterval(12 * 3600) : d)
}

/// La línea de lectura de arriba: título a la izquierda, cifra a la derecha y
/// una segunda línea pequeña. Siempre ocupa lo mismo, para que el gráfico no
/// salte al pasar el puntero.
private struct Readout: View {
    let title: String
    var titleStrong = false
    let value: Text
    let detail: Text

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 13, weight: titleStrong ? .semibold : .regular))
                    .foregroundStyle(titleStrong ? Palette.text : Palette.textMuted)
                Spacer(minLength: 8)
                value.font(.system(size: 13)).monospacedDigit().lineLimit(1)
            }
            detail
                .font(.system(size: 12)).monospacedDigit()
                .foregroundColor(Palette.textFaint)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private func itemsLine(_ items: [(name: String, amount: Double)], _ doc: FinancesDocument) -> Text {
    if items.isEmpty { return Text("Sin gastos anotados") }
    return Text(items.prefix(3).map { "\($0.name) \(Money.format($0.amount, doc: doc))" }.joined(separator: " · ")
                + (items.count > 3 ? " · y \(items.count - 3) más" : ""))
}

// MARK: - Día a día acumulado frente al plan

/// Cuánto llevas gastado en el día a día, sumando día tras día, frente a la
/// raya del plan. Los días con un gasto grande llevan su nombre al lado, para
/// que un salto no quede sin explicar.
struct SpendPaceChart: View {
    let month: MonthProjection
    let budget: Double
    let doc: FinancesDocument

    @State private var picked: Date?

    private struct P: Identifiable {
        let key: String
        let date: Date
        let day: Double
        let total: Double
        let plan: Double
        var id: String { key }
    }

    var body: some View {
        let hoy = FinDate.todayKey()
        let n = Double(max(month.days.count, 1))
        var acumulado = 0.0
        let puntos: [P] = month.days.enumerated().filter { $0.element.date <= hoy }.map { i, d in
            acumulado += d.realExpense
            return P(key: d.date, date: FinDate.date(d.date), day: d.realExpense,
                     total: acumulado, plan: budget * Double(i + 1) / n)
        }
        let inicio = FinDate.date(month.days.first?.date ?? hoy)
        let fin = FinDate.date(month.days.last?.date ?? hoy)
        let ultimo = puntos.last
        let diferencia = (ultimo?.total ?? 0) - (ultimo?.plan ?? 0)
        let pasado = diferencia > 0
        let color = pasado ? FinPalette.expense : Palette.accent
        // Un día "grande": más de cuatro días de plan y al menos 150.
        let umbral = max(budget / n * 4, 150)
        let grandes = Set(puntos.filter { $0.day >= umbral }.sorted { $0.day > $1.day }.prefix(3).map(\.key))
        let elegido = picked.flatMap { d in puntos.first { $0.date == d } }
        let simbolo = currencySymbol(doc)

        VStack(alignment: .leading, spacing: 10) {
            if let e = elegido {
                Readout(title: dayTitle(e.key), titleStrong: true,
                        value: Text(Money.format(e.day, doc: doc)).fontWeight(.semibold).foregroundColor(Palette.text)
                            + Text(" ese día · llevas \(Money.format(e.total.rounded(), doc: doc))").foregroundColor(Palette.textFaint),
                        detail: itemsLine(dayItems(e.key, doc), doc))
            } else {
                Readout(title: "Día a día",
                        value: Text(Money.format(ultimo?.total ?? 0, doc: doc)).fontWeight(.semibold).foregroundColor(Palette.text)
                            + Text(" de \(Money.format(budget, doc: doc))").foregroundColor(Palette.textFaint),
                        detail: Text(abs(diferencia) < 1 ? "Justo en el plan a hoy"
                                     : "\(Money.format(abs(diferencia).rounded(), doc: doc)) \(pasado ? "por encima" : "por debajo") del plan a hoy")
                            .foregroundColor(pasado ? FinPalette.expense : Palette.textFaint))
            }

            Chart {
                // El plan: de cero a todo el presupuesto, parejo en el mes.
                LineMark(x: .value("Día", inicio), y: .value("Plan", 0), series: .value("Serie", "Plan"))
                    .foregroundStyle(Palette.textFaint)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                LineMark(x: .value("Día", fin), y: .value("Plan", budget), series: .value("Serie", "Plan"))
                    .foregroundStyle(Palette.textFaint)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .top, alignment: .trailing, spacing: 2) {
                        Text("plan").font(.system(size: 10)).foregroundStyle(Palette.textFaint)
                    }
                ForEach(puntos) { p in
                    AreaMark(x: .value("Día", p.date), y: .value("Gastado", p.total))
                        .foregroundStyle(color.opacity(0.10))
                        .interpolationMethod(.stepEnd)
                    LineMark(x: .value("Día", p.date), y: .value("Gastado", p.total), series: .value("Serie", "Gastado"))
                        .foregroundStyle(color)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        .interpolationMethod(.stepEnd)
                }
                // Los saltos grandes, con el nombre del gasto que los hizo.
                ForEach(puntos.filter { grandes.contains($0.key) }) { p in
                    PointMark(x: .value("Día", p.date), y: .value("Gastado", p.total))
                        .foregroundStyle(color)
                        .symbolSize(24)
                        .annotation(position: .leading, alignment: .center, spacing: 4) {
                            if picked == nil, let top = dayItems(p.key, doc).first {
                                Text("\(top.name) \(compact(top.amount, simbolo))")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(Palette.textMuted)
                                    .lineLimit(1)
                            }
                        }
                }
                if let e = elegido {
                    RuleMark(x: .value("Día", e.date))
                        .foregroundStyle(Palette.textFaint)
                        .lineStyle(StrokeStyle(lineWidth: 1))
                    PointMark(x: .value("Día", e.date), y: .value("Gastado", e.total))
                        .foregroundStyle(color)
                        .symbolSize(40)
                } else if let u = ultimo, !grandes.contains(u.key) {
                    PointMark(x: .value("Día", u.date), y: .value("Gastado", u.total))
                        .foregroundStyle(color)
                        .symbolSize(30)
                }
            }
            .chartXScale(domain: inicio...fin)
            .chartLegend(.hidden)
            .quietAxes(symbol: simbolo)
            .pickDay($picked)
            .frame(height: 130)
        }
    }
}

// MARK: - El saldo del mes

/// La planilla del mes como una línea: cuánto tendrás cada día, dónde baja,
/// dónde sube y si toca cero. La punteada es el mismo mes sin lo que falta
/// cobrar.
struct BalanceChart: View {
    let month: MonthProjection
    let doc: FinancesDocument

    @State private var picked: Date?

    private struct P: Identifiable {
        let d: DayProjection
        let date: Date
        let safe: Double
        var value: Double { d.balance }
        var id: String { d.date }
    }

    var body: some View {
        let pendientes = FinanceEngine.pendingIncome(doc: doc)
        let puntos = month.days.map { d in
            let falta = pendientes.filter { $0.date <= d.date }.reduce(0) { $0 + $1.event.amount }
            return P(d: d, date: FinDate.date(d.date), safe: d.balance - falta)
        }
        let hayPendiente = puntos.contains { abs($0.value - $0.safe) > 0.5 }
        let valores = puntos.map(\.value) + (hayPendiente ? puntos.map(\.safe) : [])
        let bajo = min(valores.min() ?? 0, 0)
        let alto = max(valores.max() ?? 0, 0)
        let margen = max((alto - bajo) * 0.14, 50)
        let hoyKey = FinDate.todayKey()
        let hoy = FinDate.date(hoyKey)
        let deHoy = puntos.first { $0.d.date == hoyKey }
        let minimo = puntos.min { $0.value < $1.value }
        let tocaCero = (minimo?.value ?? 0) < 0
        let elegido = picked.flatMap { d in puntos.first { $0.date == d } }
        let simbolo = currencySymbol(doc)

        VStack(alignment: .leading, spacing: 10) {
            if let e = elegido {
                Readout(title: dayTitle(e.d.date), titleStrong: true,
                        value: Text(money(e.value, doc)).fontWeight(.semibold)
                            .foregroundColor(e.value < 0 ? FinPalette.expense : Palette.text),
                        detail: movements(e.d, hoy: hoyKey))
            } else {
                Readout(title: "Saldo cada día",
                        value: Text("hoy ").foregroundColor(Palette.textFaint)
                            + Text(money(deHoy?.value ?? 0, doc)).fontWeight(.semibold).foregroundColor(Palette.text),
                        detail: minimo.map { m in
                            Text("Lo más bajo: \(money(m.value.rounded(), doc)) el \(DateFormatter.es("d MMM").string(from: m.date))")
                                .foregroundColor(tocaCero ? FinPalette.expense : Palette.textFaint)
                        } ?? Text(""))
            }

            Chart {
                RuleMark(y: .value("Cero", 0))
                    .foregroundStyle(Palette.hairline)
                    .lineStyle(StrokeStyle(lineWidth: 1))
                ForEach(puntos) { p in
                    AreaMark(x: .value("Día", p.date), yStart: .value("Base", 0), yEnd: .value("Saldo", p.value))
                        .foregroundStyle(Palette.text.opacity(0.06))
                        .interpolationMethod(.stepEnd)
                    LineMark(x: .value("Día", p.date), y: .value("Saldo", p.value), series: .value("Serie", "Si cobras"))
                        .foregroundStyle(Palette.textMuted)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                        .interpolationMethod(.stepEnd)
                    if hayPendiente {
                        LineMark(x: .value("Día", p.date), y: .value("Saldo", p.safe), series: .value("Serie", "Si no cobras"))
                            .foregroundStyle(FinPalette.expense.opacity(0.8))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            .interpolationMethod(.stepEnd)
                    }
                }
                if hayPendiente, let u = puntos.last, picked == nil {
                    PointMark(x: .value("Día", u.date), y: .value("Saldo", u.safe))
                        .opacity(0)
                        .annotation(position: .bottom, alignment: .trailing, spacing: 3) {
                            Text("si no cobras").font(.system(size: 10)).foregroundStyle(FinPalette.expense.opacity(0.8))
                        }
                }
                if deHoy != nil {
                    RuleMark(x: .value("Hoy", hoy))
                        .foregroundStyle(Palette.accent.opacity(0.6))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                        .annotation(position: .top, alignment: .center, spacing: 2) {
                            Text("hoy").font(.system(size: 10, weight: .medium)).foregroundStyle(Palette.accent)
                        }
                }
                if let e = elegido {
                    RuleMark(x: .value("Día", e.date))
                        .foregroundStyle(Palette.textFaint)
                        .lineStyle(StrokeStyle(lineWidth: 1))
                    PointMark(x: .value("Día", e.date), y: .value("Saldo", e.value))
                        .foregroundStyle(e.value < 0 ? FinPalette.expense : Palette.text)
                        .symbolSize(40)
                } else if let minimo {
                    PointMark(x: .value("Día", minimo.date), y: .value("Saldo", minimo.value))
                        .foregroundStyle(tocaCero ? FinPalette.expense : Palette.text)
                        .symbolSize(28)
                }
            }
            .chartYScale(domain: (bajo - margen)...(alto + margen))
            .chartLegend(.hidden)
            .quietAxes(symbol: simbolo)
            .pickDay($picked)
            .frame(height: 140)
        }
    }

    /// Lo que mueve el saldo ese día: entradas, fijos y el día a día.
    private func movements(_ d: DayProjection, hoy: String) -> Text {
        var partes: [String] = []
        for e in FinanceEngine.events(doc: doc, on: d.date).sorted(by: { $0.amount > $1.amount }) {
            partes.append((e.type == .income ? "+" : "−") + Money.format(e.amount, doc: doc)
                          + " " + FinanceSpending.title(e.note, e.category))
        }
        if d.date <= hoy {
            if d.realExpense > 0 { partes.append("−\(Money.format(d.realExpense, doc: doc)) en gastos") }
        } else if d.plannedExpense > 0 {
            partes.append("−\(Money.format(d.plannedExpense, doc: doc)) de día a día")
        }
        return Text(partes.isEmpty ? "Sin movimientos" : partes.joined(separator: " · "))
    }
}

// MARK: - La semana, día por día

struct WeekBarsChart: View {
    let month: [MonthProjection]
    let start: String
    let end: String
    let dailyBudget: Double
    let doc: FinancesDocument

    @State private var picked: Date?

    private struct P: Identifiable { let key: String; let date: Date; let value: Double; var id: String { key } }

    var body: some View {
        let dias = month.flatMap(\.days).filter { $0.date >= start && $0.date <= end }
        let puntos = dias.map { P(key: $0.date, date: FinDate.date($0.date), value: $0.realExpense) }
        let elegido = picked.flatMap { d in puntos.first { $0.date == d } }
        let simbolo = currencySymbol(doc)

        VStack(alignment: .leading, spacing: 10) {
            if let e = elegido {
                Readout(title: dayTitle(e.key), titleStrong: true,
                        value: Text(Money.format(e.value, doc: doc)).fontWeight(.semibold)
                            .foregroundColor(e.value > dailyBudget ? FinPalette.expense : Palette.text),
                        detail: itemsLine(dayItems(e.key, doc), doc))
            } else {
                let dentro = puntos.filter { $0.value <= dailyBudget }.count
                Readout(title: "Plan por día",
                        value: Text(Money.format(dailyBudget, doc: doc)).fontWeight(.semibold).foregroundColor(Palette.text),
                        detail: Text("\(dentro) de \(puntos.count) días dentro del plan"))
            }

            Chart {
                ForEach(puntos) { p in
                    BarMark(x: .value("Día", p.date, unit: .day), y: .value("Gastado", p.value), width: .ratio(0.5))
                        .foregroundStyle(p.value > dailyBudget ? FinPalette.expense : Palette.textMuted)
                        .opacity(elegido == nil || elegido?.key == p.key ? 1 : 0.35)
                        .cornerRadius(2)
                        .annotation(position: .top, spacing: 3) {
                            if p.value > 0 {
                                Text(compact(p.value, simbolo))
                                    .font(.system(size: 10)).monospacedDigit()
                                    .foregroundStyle(p.value > dailyBudget ? FinPalette.expense : Palette.textFaint)
                            }
                        }
                }
                if dailyBudget > 0 {
                    RuleMark(y: .value("Diario", dailyBudget))
                        .foregroundStyle(Palette.accent.opacity(0.8))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { v in
                    AxisValueLabel(centered: true) {
                        if let d = v.as(Date.self) {
                            Text(["D", "L", "M", "X", "J", "V", "S"][FinanceEngine.calendar.component(.weekday, from: d) - 1])
                                .font(.system(size: 10)).foregroundStyle(Palette.textFaint)
                        }
                    }
                }
            }
            .chartYAxis(.hidden)
            .pickDay($picked, snap: false)
            .frame(height: 120)
        }
    }
}

// MARK: - Cómo se reparte lo que tienes

/// Una sola barra partida por banco, con el nombre, el monto y el porcentaje
/// debajo. Pasar el puntero por un tramo lo resalta.
struct BankSplitBar: View {
    let banks: [(name: String, value: Double)]
    let doc: FinancesDocument

    @State private var hovered: Int?

    private static func tone(_ i: Int) -> Color {
        [Palette.accent, Palette.accent.opacity(0.45), Palette.textMuted, Palette.textFaint][min(i, 3)]
    }

    var body: some View {
        let positivos = banks.filter { $0.value > 0 }
        let total = positivos.reduce(0) { $0 + $1.value }
        if total > 0 {
            VStack(alignment: .leading, spacing: 8) {
                GeometryReader { g in
                    HStack(spacing: 2) {
                        ForEach(positivos.indices, id: \.self) { i in
                            Rectangle()
                                .fill(Self.tone(i))
                                .opacity(hovered == nil || hovered == i ? 1 : 0.35)
                                .frame(width: max(3, (g.size.width - CGFloat(positivos.count - 1) * 2)
                                                  * positivos[i].value / total))
                                .onHover { dentro in hovered = dentro ? i : (hovered == i ? nil : hovered) }
                                .help("\(positivos[i].name): \(Money.format(positivos[i].value, doc: doc))")
                        }
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 10)
                HStack(spacing: 16) {
                    ForEach(positivos.indices, id: \.self) { i in
                        HStack(spacing: 5) {
                            Circle()
                                .fill(Self.tone(i))
                                .frame(width: 6, height: 6)
                            Text(positivos[i].name).foregroundColor(Palette.textMuted)
                                + Text(" \(Money.format(positivos[i].value.rounded(), doc: doc))").foregroundColor(Palette.text)
                                + Text(" · \(Int((positivos[i].value / total * 100).rounded())) %").foregroundColor(Palette.textFaint)
                        }
                        .font(.system(size: 11)).monospacedDigit().lineLimit(1)
                        .opacity(hovered == nil || hovered == i ? 1 : 0.45)
                    }
                }
                .animation(.smooth(duration: 0.15), value: hovered)
            }
        }
    }
}

// MARK: - Por pilar, en anillo

struct PillarDonut: View {
    let items: [FinanceEngine.PillarSpend]
    let focus: Set<PillarId>
    let doc: FinancesDocument

    /// Lo básico en gris; cada pilar, un tono del acento.
    static func color(_ i: Int, _ p: FinanceEngine.PillarSpend, focus: Set<PillarId>) -> Color {
        guard let pil = p.pillar else { return Palette.text.opacity(0.22) }
        let orden = PillarId.allCases.firstIndex(of: pil) ?? 0
        return Palette.accent.opacity([1.0, 0.75, 0.55, 0.4, 0.28][orden % 5])
    }

    var body: some View {
        let total = items.reduce(0) { $0 + $1.total }
        Chart {
            ForEach(Array(items.filter { $0.total > 0 }.enumerated()), id: \.element.id) { i, p in
                SectorMark(angle: .value("Gasto", p.total), innerRadius: .ratio(0.72), angularInset: 1.5)
                    .foregroundStyle(Self.color(i, p, focus: focus))
                    .cornerRadius(2)
            }
        }
        .chartLegend(.hidden)
        .chartBackground { _ in
            VStack(spacing: 0) {
                Text(Money.format(total.rounded(), doc: doc))
                    .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(Palette.text)
                Text("este mes").font(.system(size: 10)).foregroundStyle(Palette.textFaint)
            }
        }
        .frame(width: 128, height: 128)
    }
}
