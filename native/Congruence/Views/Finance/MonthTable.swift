import SwiftUI

/// La planilla de un mes (MonthSpreadsheet.tsx). Tocar ENTRADAS o SALIDAS abre
/// el detalle del día; DIARIO no se edita: sólo se puede poner en 0 el día que
/// no gastaste, y deshacerlo.
struct MonthTable: View {
    let month: MonthProjection
    let doc: FinancesDocument
    let onOpenDay: (String) -> Void
    /// `nil` quita el ajuste del día y vuelve el diario normal.
    let onSetDaily: (String, Double?) -> Void
    /// Las mejoras de la planilla: hoy marcado, día desplegable, pagos
    /// grandes, el saldo más bajo y las semanas. Apagado = la de antes.
    var enhanced = false
    /// El día con el saldo más bajo de lo que se ve.
    var lowestDate: String? = nil
    /// Desde cuánto una salida se nombra en la fila.
    var bigThreshold: Double = .infinity
    /// "Anotar en este día" desde el día desplegado.
    var onAddOn: ((String) -> Void)? = nil

    @Environment(\.isCompact) private var isCompact
    /// El día cuyo saldo se está explicando.
    @State private var explaining: String?
    /// El día desplegado debajo de su fila.
    @State private var expanded: String?

    private var columns: [GridItem] {
        if isCompact {
            // En el teléfono la fecha lleva el día debajo y el estado es un
            // punto de color: siete columnas no entran en 360 puntos.
            return [
                GridItem(.fixed(34), alignment: .leading),     // fecha y día
                GridItem(.flexible(), alignment: .trailing),   // entradas
                GridItem(.flexible(), alignment: .trailing),   // salidas
                GridItem(.fixed(58), alignment: .trailing),    // diario
                GridItem(.fixed(84), alignment: .trailing),    // saldo
                GridItem(.fixed(10), alignment: .trailing)     // estado
            ]
        }
        return [
            GridItem(.fixed(46), alignment: .leading),     // fecha
            GridItem(.fixed(40), alignment: .leading),     // día
            GridItem(.flexible(), alignment: .trailing),   // entradas
            GridItem(.flexible(), alignment: .trailing),   // salidas
            GridItem(.flexible(), alignment: .trailing),   // diario
            GridItem(.fixed(108), alignment: .trailing),   // saldo
            GridItem(.fixed(104), alignment: .trailing)    // estado
        ]
    }

    private var sidePadding: CGFloat { isCompact ? 12 : 20 }

    var body: some View {
        // Una vez por redibujo, no una por fila.
        let todayKey = FinDate.todayKey()
        // Los días con un ingreso todavía sin confirmar, una vez por tabla y
        // no una por fila.
        let porCobrar = Set(month.days.filter { day in
            day.income > 0 && FinanceEngine.events(doc: doc, on: day.date)
                .contains { $0.type == .income && !doc.config.isReceived($0.id, on: day.date) }
        }.map(\.date))
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 2).fill(FinPalette.accent)
                    .frame(width: 4, height: 20)
                    .shadow(color: FinPalette.accent.opacity(0.7), radius: 6)
                Text(FinDate.monthTitle(month.year, month.month))
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Palette.text)
                Spacer()
                if !isCompact {
                    Text("Proyección mensual").microLabelStyle(Palette.textFaint.opacity(0.6), size: 9)
                }
            }
            .padding(.horizontal, sidePadding)
            .padding(.vertical, 16)
            .background(Palette.surfaceRaised)

            Divider().overlay(Palette.hairline)

            TableColumns(columns: columns) {
                if isCompact {
                    head("Día")
                    head("Entra", FinPalette.income.opacity(0.8))
                    head("Sale", FinPalette.expense.opacity(0.8))
                    head("Diario", FinPalette.daily.opacity(0.8))
                    head("Saldo", Palette.text.opacity(0.8))
                    Color.clear.frame(width: 1, height: 1)
                } else {
                    head("Fecha"); head("Día")
                    head("Entradas", FinPalette.income.opacity(0.8))
                    head("Salidas", FinPalette.expense.opacity(0.8))
                    head("Diario", FinPalette.daily.opacity(0.8))
                    head("Saldo", Palette.text.opacity(0.8))
                    head("Estado")
                }
            }
            .padding(.horizontal, sidePadding)
            .padding(.vertical, 12)
            // Un color y no un material: la cabecera no queda fija, así que
            // nunca hay filas debajo que desenfocar, y el desenfoque se
            // recalculaba en cada cuadro del scroll.
            .background(Palette.surfaceRaised)

            Divider().overlay(Palette.hairlineFaint)

            // Sin pereza: son 31 filas. Con LazyVStack (y una grilla perezosa
            // por fila) cada cuadro del scroll volvía a armar filas y pasaba
            // de los 16 ms que tiene un cuadro: el scroll saltaba.
            let grandes = enhanced ? bigOutflows() : [:]
            VStack(spacing: 0) {
                ForEach(month.days) { day in
                    row(day, todayKey: todayKey, pending: porCobrar.contains(day.date),
                        bigTag: grandes[day.date])
                        .id(day.date)
                    if enhanced && expanded == day.date {
                        DayInlineDetail(date: day.date,
                                        onAdd: { onAddOn?(day.date) ?? onOpenDay(day.date) },
                                        onOpen: { onOpenDay(day.date) })
                            .padding(.horizontal, sidePadding)
                            .padding(.bottom, 8)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    if enhanced && Self.isSunday(day.date) && day.id != month.days.last?.id {
                        Rectangle().fill(Palette.hairline).frame(height: 1)
                    } else {
                        Divider().overlay(Palette.fill(0.03))
                    }
                }
            }
        }
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: Radius.panel))
        .clipShape(RoundedRectangle(cornerRadius: Radius.panel))
        .overlay(RoundedRectangle(cornerRadius: Radius.panel).stroke(Palette.hairline, lineWidth: 1))
    }

    private func head(_ text: String, _ color: Color = Palette.textFaint) -> some View {
        Text(text).microLabelStyle(color, size: 9).lineLimit(1).fixedSize()
    }

    /// Las salidas grandes de cada día, ya con su nombre corto.
    private func bigOutflows() -> [String: String] {
        guard bigThreshold.isFinite else { return [:] }
        let prep = FinanceEngine.prepared(doc)
        var out: [String: String] = [:]
        for day in month.days where day.fixedExpense + day.realExpense >= bigThreshold {
            let fijos = prep.events(on: day.date)
                .filter { $0.type == .expense && $0.amount >= bigThreshold }
                .map { Self.shortTitle($0.note, $0.category) }
            let reales = (prep.realListByDate[day.date] ?? [])
                .filter { $0.amount >= bigThreshold }
                .map { Self.shortTitle($0.note, $0.category) }
            let todos = fijos + reales
            if todos.count == 1 { out[day.date] = todos[0] }
            else if todos.count > 1 { out[day.date] = "\(todos.count) pagos" }
        }
        return out
    }

    static func shortTitle(_ note: String?, _ category: String) -> String {
        let base = (note?.isEmpty == false ? note! : category)
            .components(separatedBy: " · ").first ?? ""
        // Sin el emoji de la categoría: en la etiqueta sólo estorba.
        let limpio = base.unicodeScalars.drop { !CharacterSet.letters.union(.decimalDigits).contains($0) }
        let texto = String(String.UnicodeScalarView(limpio)).trimmingCharacters(in: .whitespaces)
        return texto.count > 14 ? String(texto.prefix(13)) + "…" : texto
    }

    static func isSunday(_ key: String) -> Bool {
        Calendar(identifier: .gregorian).component(.weekday, from: FinDate.date(key)) == 1
    }

    private func row(_ day: DayProjection, todayKey: String, pending: Bool,
                     bigTag: String? = nil) -> some View {
        let isToday = day.date == todayKey
        let isLowest = enhanced && day.date == lowestDate
        let date = FinDate.date(day.date)
        let out = day.fixedExpense + day.realExpense
        let numero = DateFormatter.es("dd").string(from: date)
        let nombre = DateFormatter.es("EEE").string(from: date).uppercased()
        let abierto = expanded == day.date
        return TableColumns(columns: columns) {
            if isCompact {
                VStack(alignment: .leading, spacing: 1) {
                    Text(numero)
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(isToday ? FinPalette.daily : Palette.textFaint)
                    Text(nombre)
                        .font(.system(size: 7, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(Palette.textFaint.opacity(0.8))
                }
            } else {
                Text(numero)
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(isToday ? FinPalette.daily : Palette.textFaint)
                Text(nombre)
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1)
                    .foregroundStyle(Palette.textFaint.opacity(0.8))
            }

            // Un ingreso que todavía no confirmaste se ve más tenue: es plan.
            amountCell(day.income, color: FinPalette.income) { onOpenDay(day.date) }
                .opacity(pending ? 0.45 : 1)
                .help(day.income > 0 ? "Más tenue: todavía no lo marcaste como recibido" : "")
            amountCell(out, color: FinPalette.expense, tag: isCompact ? nil : bigTag) { onOpenDay(day.date) }

            // El atajo a 0 es para decir "ese día no gasté": con un gasto
            // anotado ya no hace falta, y el diario de ese día no se descuenta
            // (cuenta lo anotado), así que se muestra en 0 en vez de un número
            // que no se resta y no se puede quitar.
            DailyBudgetCell(value: day.realExpense > 0 ? 0 : day.plannedExpense,
                            canZero: day.realExpense == 0) { onSetDaily(day.date, $0) }

            // Al anotar algo, los saldos de los días siguientes cambian uno
            // tras otro: se ve hasta dónde llega la consecuencia.
            // Tocar el saldo explica de dónde sale, para compararlo con el banco.
            Button { explaining = day.date } label: {
                Text((day.balance < 0 ? "-" : "") + Money.format(day.balance, doc: doc))
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(day.balance >= 0 ? FinPalette.accent : FinPalette.expense)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.numericText(value: day.balance))
                    .animation(.smooth(duration: 0.35)
                        .delay(Double(Int(day.date.suffix(2)) ?? 0) * 0.018), value: day.balance)
                    .padding(.horizontal, isLowest ? 5 : 0)
                    .background {
                        if isLowest {
                            Capsule().stroke(FinPalette.status(day.status).opacity(0.6), lineWidth: 1)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 22, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .help(isLowest ? "El saldo más bajo de lo que se ve. Toca para ver de dónde sale"
                           : "Ver de dónde sale este saldo")
            .popover(isPresented: Binding(get: { explaining == day.date },
                                          set: { if !$0 { explaining = nil } }),
                     arrowEdge: .trailing) {
                BalanceWhy(month: month, date: day.date, doc: doc, isToday: isToday)
                    .presentationCompactAdaptation(.popover)
            }

            if isCompact {
                Circle().fill(FinPalette.status(day.status)).frame(width: 7, height: 7)
                    .accessibilityLabel(day.status.label)
            } else if isLowest {
                StatusBadge(status: day.status, label: "Mínimo")
            } else {
                StatusBadge(status: day.status)
            }
        }
        .padding(.horizontal, sidePadding)
        .padding(.vertical, 8)
        .background(isToday ? FinPalette.daily.opacity(enhanced ? 0.10 : 0.06)
                    : (abierto ? Palette.fill(0.04) : .clear))
        .overlay(alignment: .leading) {
            if enhanced && isToday {
                Rectangle().fill(FinPalette.daily).frame(width: 3)
            }
        }
        // Tocar la fecha despliega el día debajo, sin abrir otra ventana.
        .overlay(alignment: .leading) {
            if enhanced {
                Color.clear
                    .frame(width: isCompact ? 34 + sidePadding : 94 + sidePadding)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.smooth(duration: 0.22)) { expanded = abierto ? nil : day.date }
                    }
                    .help(abierto ? "Cerrar el día" : "Ver lo anotado este día")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(abierto ? "Cerrar el día" : "Ver lo anotado este día")
            }
        }
    }

    private func amountCell(_ value: Double, color: Color, tag: String? = nil,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if value > 0 {
                    HStack(spacing: 6) {
                        if let tag {
                            Text(tag)
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(color)
                                .lineLimit(1)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(color.opacity(0.10), in: Capsule())
                                .layoutPriority(-1)
                        }
                        Text(Self.plain(value))
                            .font(.system(size: 13, weight: .medium, design: .monospaced))
                            .foregroundStyle(color)
                            .fixedSize()
                    }
                } else {
                    Text("+").font(.system(size: 10)).foregroundStyle(color.opacity(0.25))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 22, alignment: .trailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
    }

    /// Montos de la planilla sin símbolo, con céntimos sólo si los hay.
    static func plain(_ n: Double) -> String {
        let f = n.truncatingRemainder(dividingBy: 1) == 0 ? plainWhole : plainCents
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    private static let plainWhole = plainFormatter(minFraction: 0)
    private static let plainCents = plainFormatter(minFraction: 2)

    private static func plainFormatter(minFraction: Int) -> NumberFormatter {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "de-DE")
        // Sin separador de miles, como la web ("6373"). Además así un "1.500"
        // editado en la columna DIARIO no se lee como 1,5.
        f.usesGroupingSeparator = false
        f.maximumFractionDigits = 2
        f.minimumFractionDigits = minFraction
        return f
    }
}

/// El presupuesto diario, editable en la misma celda.
///
/// El diario de un día: lo que la app aparta para gastos variables. No se
/// edita a mano —lo que de verdad gastaste se anota en Salidas—; lo único
/// que se le puede decir es "ese día no gasté", con el botón de al lado.
private struct DailyBudgetCell: View {
    let value: Double
    /// Sin gasto anotado ese día. Con uno, el diario ya no cuenta.
    var canZero = false
    /// `0` deja el día en cero; `nil` le devuelve su diario normal.
    let onCommit: (Double?) -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            Text(MonthTable.plain(value))
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .foregroundStyle(Palette.text.opacity(0.5))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .contentTransition(.numericText(value: value))

            if canZero {
                let enCero = value == 0
                Button { onCommit(enCero ? nil : 0) } label: {
                    Group {
                        if enCero {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 8, weight: .bold))
                        } else {
                            Text("0").font(.system(size: 10, weight: .bold, design: .monospaced))
                        }
                    }
                    .foregroundStyle(FinPalette.daily)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(FinPalette.daily.opacity(hovering ? 0.18 : 0.08)))
                    .overlay(Circle().stroke(FinPalette.daily.opacity(hovering ? 0.45 : 0.18), lineWidth: 1))
                    .opacity(hovering ? 1 : 0.55)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .help(enCero ? "Volver al diario normal" : "No gasté ese día: poner en 0")
                .accessibilityLabel(enCero ? "Volver al diario normal" : "Poner el día en 0")
            } else {
                Color.clear.frame(width: 18, height: 18)
            }
        }
        .frame(width: 58, height: 22)
        .onHover { dentro in withAnimation(.smooth(duration: 0.12)) { hovering = dentro } }
        .animation(.smooth(duration: 0.2), value: value)
    }
}

/// De dónde sale el saldo de un día: con qué empezó el mes y qué se sumó y
/// restó hasta ahí. Es para ponerlo al lado del banco y ver qué no coincide.
private struct BalanceWhy: View {
    let month: MonthProjection
    let date: String
    let doc: FinancesDocument
    let isToday: Bool

    var body: some View {
        let dias = month.days.filter { $0.date <= date }
        let primero = month.days.first
        let inicio = primero.map { $0.balance - $0.income + $0.totalExpense } ?? 0
        let entradas = dias.reduce(0) { $0 + $1.income }
        let fijos = dias.reduce(0) { $0 + $1.fixedExpense }
        let anotados = dias.reduce(0) { $0 + $1.realExpense }
        let sinAnotar = dias.filter { $0.realExpense == 0 && $0.plannedExpense > 0 }
        let diario = sinAnotar.reduce(0) { $0 + $1.plannedExpense }
        let saldo = dias.last?.balance ?? 0
        // Ingresos que la planilla ya suma pero todavía no marcaste como recibidos.
        let porCobrar = dias.reduce(0.0) { suma, d in
            guard d.income > 0 else { return suma }
            return suma + FinanceEngine.events(doc: doc, on: d.date)
                .filter { $0.type == .income && !doc.config.isReceived($0.id, on: d.date) }
                .reduce(0) { $0 + $1.amount }
        }
        let tengo = FinanceEngine.holdings(doc: doc)

        VStack(alignment: .leading, spacing: 8) {
            Text("De dónde sale este saldo")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Palette.text)
            Text(DateFormatter.es("d 'de' MMMM").string(from: FinDate.date(date)))
                .microLabelStyle(Palette.textFaint, size: 9)

            line("El mes empezó con", inicio)
            if entradas > 0 { line("+ Entradas", entradas, color: FinPalette.income) }
            if porCobrar > 0 {
                note("Incluye \(Money.format(porCobrar, doc: doc)) que todavía no marcaste como recibidos.")
            }
            if fijos > 0 { line("− Gastos planificados", -fijos, color: FinPalette.expense) }
            if anotados > 0 { line("− Gastos que anotaste", -anotados, color: FinPalette.expense) }
            if diario > 0 {
                line("− Diario de \(sinAnotar.count) día\(sinAnotar.count == 1 ? "" : "s") sin anotar", -diario,
                     color: FinPalette.expense)
                note("En un día sin nada anotado la planilla da por gastado el diario. Si no gastaste, ponlo en 0.")
            }
            Divider().overlay(Palette.hairline)
            line("= Saldo del día", saldo, bold: true)

            if isToday {
                Divider().overlay(Palette.hairline)
                line(tengo.usesAccounts ? "En tus cuentas hoy" : "Tienes hoy", tengo.today, bold: true)
                let diferencia = tengo.today - saldo
                if abs(diferencia) >= 0.01 {
                    line("Diferencia", diferencia,
                         color: diferencia >= 0 ? FinPalette.income : FinPalette.expense)
                    if abs(tengo.unassigned) >= 0.01 {
                        note("Hay \(Money.format(abs(tengo.unassigned), doc: doc)) de gastos sin banco: la planilla los resta, tus cuentas no.")
                    }
                    if porCobrar > 0 {
                        note("Los ingresos sin confirmar cuentan en la planilla, no en tus cuentas.")
                    }
                } else {
                    note("Coincide con la planilla.")
                }
            }
        }
        .padding(16)
        .frame(width: 300, alignment: .leading)
    }

    private func line(_ label: String, _ value: Double, color: Color = Palette.text, bold: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.system(size: 12, weight: bold ? .semibold : .regular))
                .foregroundStyle(bold ? Palette.text : Palette.textMuted)
            Spacer(minLength: 8)
            Text((value < 0 ? "-" : "") + Money.format(abs(value), doc: doc))
                .font(.system(size: 12, weight: bold ? .bold : .medium, design: .monospaced))
                .foregroundStyle(color)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10))
            .foregroundStyle(Palette.textFaint)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct StatusBadge: View {
    let status: DayStatus
    /// Otro texto con el color del estado ("Mínimo").
    var label: String? = nil

    var body: some View {
        let color = FinPalette.status(status)
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label ?? status.label)
                .font(.system(size: 9, weight: .bold))
                .tracking(1.2)
                .textCase(.uppercase)
                .lineLimit(1)
                .fixedSize()
        }
        .foregroundStyle(color.opacity(0.9))
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .padding(.vertical, 4)
        .background(color.opacity(0.10), in: Capsule())
    }
}

/// Las columnas de la planilla, como las de un `LazyVGrid` (fijas o
/// flexibles en partes iguales, 8 puntos entre una y otra, cada celda
/// centrada en alto) pero sin pereza: una fila se mide y se coloca una vez y
/// el scroll sólo la desplaza.
private struct TableColumns: Layout {
    let columns: [GridItem]
    private let spacing: CGFloat = 8

    private func widths(total: CGFloat) -> [CGFloat] {
        var fixed: CGFloat = 0, flexibles = 0
        for c in columns {
            if case .fixed(let w) = c.size { fixed += w } else { flexibles += 1 }
        }
        let gaps = spacing * CGFloat(max(columns.count - 1, 0))
        let flex = flexibles > 0 ? max(0, (total - fixed - gaps) / CGFloat(flexibles)) : 0
        return columns.map { c in
            if case .fixed(let w) = c.size { return w }
            return flex
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ws = widths(total: proposal.width ?? 0)
        var h: CGFloat = 0
        for (i, v) in subviews.enumerated() where i < ws.count {
            h = max(h, v.sizeThatFits(ProposedViewSize(width: ws[i], height: nil)).height)
        }
        return CGSize(width: proposal.width ?? ws.reduce(0, +), height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let ws = widths(total: bounds.width)
        var x = bounds.minX
        for (i, v) in subviews.enumerated() where i < ws.count {
            let w = ws[i]
            let size = v.sizeThatFits(ProposedViewSize(width: w, height: nil))
            let ancho = min(size.width, w)
            let align = columns[i].alignment?.horizontal ?? .center
            let dx: CGFloat = align == .leading ? 0 : (align == .trailing ? w - ancho : (w - ancho) / 2)
            v.place(at: CGPoint(x: x + dx, y: bounds.midY), anchor: .leading,
                    proposal: ProposedViewSize(width: ancho, height: size.height))
            x += w + spacing
        }
    }
}
