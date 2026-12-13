import SwiftUI
import Charts

// Los gráficos de Finanzas: un solo acento y grises, sin leyendas de más.
// Cada uno muestra un dato que la lista sola no deja ver.

private func compact(_ n: Double) -> String {
    let a = abs(n)
    let s: String
    if a >= 1000 { s = String(format: "%.1fk", a / 1000).replacingOccurrences(of: ".0k", with: "k") }
    else { s = String(Int(a.rounded())) }
    return (n < 0 ? "−" : "") + s.replacingOccurrences(of: ".", with: ",")
}

private extension View {
    /// Ejes discretos: etiquetas pequeñas en gris y rejilla casi invisible.
    func quietAxes(days stride: Int = 7) -> some View {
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
                            Text(compact(d)).font(.system(size: 10)).foregroundStyle(Palette.textFaint)
                        }
                    }
                }
            }
    }
}

// MARK: - Día a día acumulado frente al plan

struct SpendPaceChart: View {
    let month: MonthProjection
    let budget: Double

    private struct P: Identifiable { let date: Date; let value: Double; var id: Date { date } }

    var body: some View {
        let hoy = FinDate.todayKey()
        var acumulado = 0.0
        let gastado: [P] = month.days.filter { $0.date <= hoy }.map { d in
            acumulado += d.realExpense
            return P(date: FinDate.date(d.date), value: acumulado)
        }
        let inicio = FinDate.date(month.days.first?.date ?? hoy)
        let fin = FinDate.date(month.days.last?.date ?? hoy)
        let pasado = (gastado.last?.value ?? 0) > budget * Double(gastado.count) / Double(max(month.days.count, 1))

        Chart {
            LineMark(x: .value("Día", inicio), y: .value("Plan", 0), series: .value("Serie", "Plan"))
                .foregroundStyle(Palette.textFaint)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            LineMark(x: .value("Día", fin), y: .value("Plan", budget), series: .value("Serie", "Plan"))
                .foregroundStyle(Palette.textFaint)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            ForEach(gastado) { p in
                AreaMark(x: .value("Día", p.date), y: .value("Gastado", p.value))
                    .foregroundStyle((pasado ? FinPalette.expense : Palette.accent).opacity(0.10))
                    .interpolationMethod(.stepEnd)
                LineMark(x: .value("Día", p.date), y: .value("Gastado", p.value), series: .value("Serie", "Gastado"))
                    .foregroundStyle(pasado ? FinPalette.expense : Palette.accent)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    .interpolationMethod(.stepEnd)
            }
            if let ultimo = gastado.last {
                PointMark(x: .value("Día", ultimo.date), y: .value("Gastado", ultimo.value))
                    .foregroundStyle(pasado ? FinPalette.expense : Palette.accent)
                    .symbolSize(30)
            }
        }
        .chartXScale(domain: inicio...fin)
        .chartLegend(.hidden)
        .quietAxes()
        .frame(height: 120)
    }
}

// MARK: - El saldo del mes

/// La planilla del mes como una línea: dónde baja, dónde sube y si toca
/// cero. La punteada es el mismo mes sin lo que falta cobrar.
struct BalanceChart: View {
    let month: MonthProjection
    let doc: FinancesDocument

    private struct P: Identifiable { let date: Date; let value: Double; let safe: Double; var id: Date { date } }

    var body: some View {
        let pendientes = FinanceEngine.pendingIncome(doc: doc)
        let puntos = month.days.map { d in
            let falta = pendientes.filter { $0.date <= d.date }.reduce(0) { $0 + $1.event.amount }
            return P(date: FinDate.date(d.date), value: d.balance, safe: d.balance - falta)
        }
        let hayPendiente = puntos.contains { abs($0.value - $0.safe) > 0.5 }
        let valores = puntos.map(\.value) + (hayPendiente ? puntos.map(\.safe) : [])
        let bajo = min(valores.min() ?? 0, 0)
        let alto = max(valores.max() ?? 0, 0)
        let margen = max((alto - bajo) * 0.12, 50)
        let hoy = FinDate.date(FinDate.todayKey())
        let minimo = puntos.min { $0.value < $1.value }
        let tocaCero = (minimo?.value ?? 0) < 0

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
            if month.days.contains(where: { FinDate.date($0.date) == hoy }) {
                RuleMark(x: .value("Hoy", hoy))
                    .foregroundStyle(Palette.accent.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
            if let minimo {
                PointMark(x: .value("Día", minimo.date), y: .value("Saldo", minimo.value))
                    .foregroundStyle(tocaCero ? FinPalette.expense : Palette.text)
                    .symbolSize(28)
                    .annotation(position: .top, spacing: 4) {
                        Text(Money.format(minimo.value.rounded(), doc: doc))
                            .font(.system(size: 10, weight: .medium)).monospacedDigit()
                            .foregroundStyle(tocaCero ? FinPalette.expense : Palette.textMuted)
                    }
            }
        }
        .chartYScale(domain: (bajo - margen)...(alto + margen))
        .chartLegend(.hidden)
        .quietAxes()
        .frame(height: 140)
    }
}

// MARK: - La semana, día por día

struct WeekBarsChart: View {
    let month: [MonthProjection]
    let start: String
    let end: String
    let dailyBudget: Double

    private struct P: Identifiable { let date: Date; let value: Double; var id: Date { date } }

    var body: some View {
        let dias = month.flatMap(\.days).filter { $0.date >= start && $0.date <= end }
        let puntos = dias.map { P(date: FinDate.date($0.date), value: $0.realExpense) }
        Chart {
            ForEach(puntos) { p in
                BarMark(x: .value("Día", p.date, unit: .day), y: .value("Gastado", p.value), width: .ratio(0.5))
                    .foregroundStyle(p.value > dailyBudget ? FinPalette.expense : Palette.textMuted)
                    .cornerRadius(2)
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
        .frame(height: 110)
    }
}

// MARK: - Cómo se reparte lo que tienes

/// Una sola barra partida por banco, con el nombre y el monto debajo.
struct BankSplitBar: View {
    let banks: [(name: String, value: Double)]
    let doc: FinancesDocument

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
                                .frame(width: max(3, (g.size.width - CGFloat(positivos.count - 1) * 2)
                                                  * positivos[i].value / total))
                        }
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 10)
                HStack(spacing: 14) {
                    ForEach(positivos.indices, id: \.self) { i in
                        HStack(spacing: 5) {
                            Circle()
                                .fill(Self.tone(i))
                                .frame(width: 6, height: 6)
                            Text("\(positivos[i].name) \(Int((positivos[i].value / total * 100).rounded())) %")
                                .font(.system(size: 11)).foregroundStyle(Palette.textMuted).lineLimit(1)
                        }
                    }
                }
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
