import Foundation

enum DayStatus: String {
    case solid, caution, risk, critical

    var label: String {
        switch self {
        case .solid:    return "Solvente"
        case .caution:  return "Ajustado"
        case .risk:     return "Riesgo"
        case .critical: return "Déficit"
        }
    }
}

struct DayProjection: Identifiable, Hashable {
    let date: String
    let income: Double
    /// Gastos fijos del día: eventos de gasto, incluidos los recurrentes.
    let fixedExpense: Double
    /// Presupuesto diario (ajuste manual o el promedio del mes), redondeado.
    let plannedExpense: Double
    /// Gasto real registrado ese día.
    let realExpense: Double
    let totalExpense: Double
    let balance: Double
    let status: DayStatus

    var id: String { date }
}

struct MonthProjection: Identifiable {
    let year: Int
    let month: Int          // 1...12
    let days: [DayProjection]
    /// Un mes anterior al inicio del ciclo: se muestra, pero no cuenta nada.
    var beforeStart = false
    var id: String { String(format: "%04d-%02d", year, month) }
}

/// Port de `DailyProjectionEngine.ts` y del cálculo de `FinancesPage.tsx`.
/// Tiene que dar exactamente los mismos números que la web: el saldo inicial
/// que cargaste se calibró con esa cuenta, así que cualquier diferencia se
/// vería como plata que aparece o desaparece.
enum FinanceEngine {
    static var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }()

    static func key(_ y: Int, _ m: Int, _ d: Int) -> String {
        String(format: "%04d-%02d-%02d", y, m, d)
    }

    static func daysIn(_ y: Int, _ m: Int) -> Int {
        let date = calendar.date(from: DateComponents(year: y, month: m, day: 1))!
        return calendar.range(of: .day, in: .month, for: date)!.count
    }

    /// `Math.round` de JavaScript: los .5 van hacia arriba.
    static func jsRound(_ x: Double) -> Double { (x + 0.5).rounded(.down) }

    // MARK: - Un mes

    static func month(year: Int, month: Int, doc: FinancesDocument,
                      events: [FinancialEvent], overrides: [DailyOverride],
                      realExpenses: [DailyRealExpense], startBalance: Double,
                      beforeStart: Bool = false) -> MonthProjection {
        let daysInMonth = daysIn(year, month)
        // Antes del inicio no se cobra presupuesto ni corren los fijos: el
        // saldo se queda en el de partida hasta que el ciclo empiece.
        if beforeStart {
            let dias = (1...daysInMonth).map { d in
                DayProjection(date: key(year, month, d), income: 0, fixedExpense: 0,
                              plannedExpense: 0, realExpense: 0, totalExpense: 0,
                              balance: startBalance, status: .solid)
            }
            return MonthProjection(year: year, month: month, days: dias, beforeStart: true)
        }
        let targetYM = String(format: "%04d-%02d", year, month)
        let config = doc.config

        // El presupuesto vigente: el cambio más reciente que no sea posterior al mes.
        var activeBudget = config.monthlyFixedBudget
        if let change = config.budgetChanges
            .sorted(by: { $0.key > $1.key })
            .first(where: { $0.key <= targetYM }) {
            activeBudget = change.value
        }
        let dailyBase = (activeBudget / Double(daysInMonth)).rounded(.up)

        var realByDate: [String: Double] = [:]
        for e in realExpenses { realByDate[e.date, default: 0] += e.amount }

        // Si hay dos ajustes para el mismo día gana el último, como en el `reduce` de la web.
        var overrideByDate: [String: Double?] = [:]
        for o in overrides { overrideByDate[o.date] = o.budget }

        var balance = startBalance
        var days: [DayProjection] = []

        for day in 1...daysInMonth {
            let dateStr = key(year, month, day)
            let dayEvents = events.filter { occurs($0, on: day, yearMonth: targetYM,
                                                   daysInMonth: daysInMonth, dateStr: dateStr) }
            let income = dayEvents.filter { $0.type == .income }.reduce(0) { $0 + $1.amount }
            let fixed = dayEvents.filter { $0.type == .expense }.reduce(0) { $0 + $1.amount }

            let planned = (overrideByDate[dateStr] ?? nil) ?? dailyBase
            let real = realByDate[dateStr] ?? 0
            let variable = real > 0 ? real : planned
            let outgoing = fixed + variable
            balance = balance + income - outgoing

            let status: DayStatus
            if balance < 0 { status = .critical }
            else if balance < 200 { status = .risk }
            else if balance < 1000 { status = .caution }
            else { status = .solid }

            days.append(DayProjection(
                date: dateStr, income: income, fixedExpense: fixed,
                plannedExpense: jsRound(planned), realExpense: real,
                totalExpense: outgoing, balance: balance, status: status
            ))
        }
        return MonthProjection(year: year, month: month, days: days)
    }

    /// Un evento recurrente cae el mismo número de día todos los meses desde que
    /// se creó; si ese día no existe (un 31 en febrero), cae el último día.
    static func occurs(_ e: FinancialEvent, on day: Int, yearMonth: String,
                       daysInMonth: Int, dateStr: String) -> Bool {
        guard e.isRecurring else { return e.date == dateStr }
        let parts = e.date.split(separator: "-")
        guard parts.count == 3, let eDay = Int(parts[2]) else { return false }
        if yearMonth < "\(parts[0])-\(parts[1])" { return false }
        return min(eDay, daysInMonth) == day
    }

    /// Los eventos de una fecha, contando los recurrentes (`eventsOnDate` en la web).
    // MARK: - Por banco

    struct AccountBalance: Identifiable, Equatable {
        /// El id del banco; vacío para lo que no tiene cuenta asignada.
        let id: String
        let name: String
        let balance: Double
    }

    /// Cuánto entró menos cuánto salió de cada banco entre dos días,
    /// incluidos. La clave vacía junta lo que no tiene banco, o lo tiene de
    /// uno que ya no existe.
    static func accountNet(doc: FinancesDocument, from: String, to: String) -> [String: Double] {
        guard from <= to, var dia = HabitDay.formatter.date(from: from),
              let fin = HabitDay.formatter.date(from: to) else { return [:] }
        let validos = Set(doc.config.accounts.map(\.id))
        let eventos = doc.events
        var net: [String: Double] = [:]
        func sumar(_ cuenta: String?, _ monto: Double) {
            let clave = cuenta.flatMap { validos.contains($0) ? $0 : nil } ?? ""
            net[clave, default: 0] += monto
        }
        for gasto in doc.realExpenses where gasto.date >= from && gasto.date <= to {
            sumar(gasto.account, -gasto.amount)
        }
        // Tope de dos años: un rango absurdo no cuelga la pantalla.
        var pasos = 0
        while dia <= fin, pasos < 740 {
            for e in events(eventos, on: HabitDay.key(dia)) {
                sumar(e.account, e.type == .income ? e.amount : -e.amount)
            }
            dia = calendar.date(byAdding: .day, value: 1, to: dia) ?? fin.addingTimeInterval(1)
            pasos += 1
        }
        return net
    }

    /// El saldo de hoy de cada banco. Vacío si no separas por bancos.
    static func accountBalances(doc: FinancesDocument, today: String = FinDate.todayKey()) -> [AccountBalance] {
        let cuentas = doc.config.accounts
        guard !cuentas.isEmpty else { return [] }
        let desde = doc.config.accountsSince ?? today
        let net = accountNet(doc: doc, from: desde, to: today)
        var out = cuentas.map { AccountBalance(id: $0.id, name: $0.name, balance: $0.balance + (net[$0.id] ?? 0)) }
        if let suelto = net[""], abs(suelto) >= 0.005 {
            out.append(AccountBalance(id: "", name: "Sin cuenta", balance: suelto))
        }
        return out
    }

    static func events(_ events: [FinancialEvent], on dateStr: String) -> [FinancialEvent] {
        let p = dateStr.split(separator: "-")
        guard p.count == 3, let y = Int(p[0]), let m = Int(p[1]), let d = Int(p[2]) else { return [] }
        let ym = "\(p[0])-\(p[1])"
        return events.filter { occurs($0, on: d, yearMonth: ym, daysInMonth: daysIn(y, m), dateStr: dateStr) }
    }

    // MARK: - El recorrido completo

    /// Mes desde el que se acumula el saldo.
    ///
    /// Durante un tiempo replicó a propósito un error de la web: ésta hacía
    /// `new Date("2026-09-01")`, que JavaScript lee como medianoche UTC, y al
    /// oeste de Greenwich (Bogotá, UTC-5) eso es la noche del día anterior. El
    /// recorrido arrancaba un mes antes y cobraba un mes fantasma entero de
    /// presupuesto diario antes de que el ciclo empezara. Se corrigió en las dos
    /// apps a la vez, que era la única forma de que siguieran dando lo mismo.
    static func walkStart(for doc: FinancesDocument, today: Date = Date()) -> (year: Int, month: Int) {
        let ym: String
        if let start = doc.config.cycleStartYearMonth, !start.isEmpty {
            ym = start
        } else {
            let dates = (doc.events.map(\.date) + doc.realExpenses.map(\.date)).sorted()
            guard let first = dates.first, first.count >= 7 else {
                let c = calendar.dateComponents([.year, .month], from: today)
                return (c.year!, c.month!)
            }
            ym = String(first.prefix(7))
        }
        let parts = ym.split(separator: "-").compactMap { Int($0) }
        guard parts.count >= 2 else {
            let c = calendar.dateComponents([.year, .month], from: today)
            return (c.year!, c.month!)
        }
        // El mes tal como está escrito, sin pasar por ninguna zona horaria.
        return (parts[0], parts[1])
    }

    /// Los meses visibles, desde `fromYear/fromMonth`, con el saldo encadenado
    /// desde el inicio del ciclo — igual que `projections` en FinancesPage.tsx.
    static func months(from fromYear: Int, _ fromMonth: Int, horizon: Int,
                       doc: FinancesDocument, today: Date = Date()) -> [MonthProjection] {
        let events = doc.events
        let overrides = doc.overrides
        let real = doc.realExpenses

        let inicio = walkStart(for: doc, today: today)
        var (y, m) = inicio
        var balance = doc.config.initialBalance
        while (y, m) < (fromYear, fromMonth) {
            let p = month(year: y, month: m, doc: doc, events: events, overrides: overrides,
                          realExpenses: real, startBalance: balance)
            if let last = p.days.last { balance = last.balance }
            (y, m) = next(y, m)
        }

        var out: [MonthProjection] = []
        (y, m) = (fromYear, fromMonth)
        for _ in 0..<horizon {
            let p = month(year: y, month: m, doc: doc, events: events, overrides: overrides,
                          realExpenses: real, startBalance: balance,
                          beforeStart: (y, m) < inicio)
            out.append(p)
            balance = p.days.last?.balance ?? balance
            (y, m) = next(y, m)
        }
        return out
    }

    static func next(_ y: Int, _ m: Int) -> (Int, Int) { m == 12 ? (y + 1, 1) : (y, m + 1) }
    static func previous(_ y: Int, _ m: Int) -> (Int, Int) { m == 1 ? (y - 1, 12) : (y, m - 1) }

    /// El mes en que empieza a contar, si todavía no llegó.
    static func pendingStart(doc: FinancesDocument, now: Date = Date()) -> (year: Int, month: Int)? {
        let c = calendar.dateComponents([.year, .month], from: now)
        let inicio = walkStart(for: doc, today: now)
        return (c.year!, c.month!) < inicio ? inicio : nil
    }

    /// La proyección de hoy, sea cual sea el mes que estés mirando.
    static func today(doc: FinancesDocument, now: Date = Date()) -> DayProjection? {
        let c = calendar.dateComponents([.year, .month, .day], from: now)
        let m = months(from: c.year!, c.month!, horizon: 1, doc: doc, today: now)
        return m.first?.days.first { $0.date == key(c.year!, c.month!, c.day!) }
    }

    // MARK: - Totales del mes (tarjetas y categorías)

    /// Los totales de un mes, separando lo que ya pasó de lo que falta.
    ///
    /// La web —y esta app hasta ahora— sumaba el plan de los días que todavía
    /// no llegaron como si ya se hubiera gastado: el 25 de septiembre, sin un
    /// solo gasto anotado, "En qué se va" decía $1.500 en "Ajuste diario".
    /// Ahora lo gastado es lo que pasó; el plan del resto va aparte.
    struct MonthStats {
        /// Ingresos del mes entero, contando los que faltan.
        var income: Double = 0
        /// Gastos del mes entero: lo gastado más lo que falta del plan.
        var expenses: Double = 0
        var incomeSoFar: Double = 0
        /// Lo que ya salió: fijos de días pasados y gastos anotados, más los
        /// días pasados sin nada anotado, que el saldo cobra igual.
        var spent: Double = 0
        /// Lo que falta del mes según el plan: fijos y diario de días futuros.
        var planRemaining: Double = 0
        /// Días ya pasados sin nada anotado ni cerrados: el saldo les cobra el
        /// diario entero, así que se muestran como lo que son.
        var unrecorded: Double = 0
        /// En qué se fue lo gastado hasta hoy.
        var categories: [(name: String, value: Double)] = []

        /// El mes proyectado a su último día.
        var net: Double { income - expenses }
        var netSoFar: Double { incomeSoFar - spent }
    }

    static let unrecordedCategory = "Sin anotar"

    // MARK: - Hoy puedes gastar

    struct Allowance {
        /// Lo que puedes gastar hoy sin salirte del presupuesto del mes. Si es
        /// negativo, hoy ya te pasaste por esa cantidad.
        var today: Double
        var spentToday: Double
        /// Lo que queda del presupuesto variable, contando hoy.
        var remaining: Double
        var daysLeft: Int
    }

    /// El presupuesto variable del mes, repartido en los días que quedan.
    /// Un día en que gastas menos le deja más a los siguientes; uno en que
    /// gastas más, menos. Los fijos no cuentan: ya tienen su día.
    static func allowance(doc: FinancesDocument, now: Date = Date()) -> Allowance? {
        let c = calendar.dateComponents([.year, .month, .day], from: now)
        guard let y = c.year, let m = c.month, let d = c.day,
              let mes = months(from: y, m, horizon: 1, doc: doc, today: now).first,
              !mes.beforeStart
        else { return nil }
        let ym = String(format: "%04d-%02d", y, m)
        var presupuesto = doc.config.monthlyFixedBudget
        if let cambio = doc.config.budgetChanges.sorted(by: { $0.key > $1.key })
            .first(where: { $0.key <= ym }) {
            presupuesto = cambio.value
        }
        let hoy = key(y, m, d)
        var usadoAntes = 0.0
        var gastadoHoy = 0.0
        for dia in mes.days {
            if dia.date < hoy {
                usadoAntes += dia.realExpense > 0 ? dia.realExpense : dia.plannedExpense
            } else if dia.date == hoy {
                gastadoHoy = dia.realExpense
            }
        }
        let quedan = mes.days.filter { $0.date >= hoy }.count
        guard quedan > 0 else { return nil }
        let restante = presupuesto - usadoAntes
        return Allowance(today: restante / Double(quedan) - gastadoHoy,
                         spentToday: gastadoHoy, remaining: restante - gastadoHoy,
                         daysLeft: quedan)
    }

    static func stats(for month: MonthProjection, doc: FinancesDocument,
                      today: String = FinDate.todayKey()) -> MonthStats {
        let events = doc.events
        let real = doc.realExpenses
        var s = MonthStats()
        var byCategory: [String: Double] = [:]

        for day in month.days {
            let pasado = day.date <= today
            let dayEvents = Self.events(events, on: day.date)
            for e in dayEvents where e.type == .income {
                s.income += e.amount
                if pasado { s.incomeSoFar += e.amount }
            }
            for e in dayEvents where e.type == .expense {
                s.expenses += e.amount
                if pasado {
                    s.spent += e.amount
                    byCategory[e.category.isEmpty ? "Fijos" : e.category, default: 0] += e.amount
                } else {
                    s.planRemaining += e.amount
                }
            }
            if day.realExpense > 0 {
                for e in real where e.date == day.date {
                    s.expenses += e.amount
                    s.spent += e.amount
                    byCategory[e.category.isEmpty ? "Variables" : e.category, default: 0] += e.amount
                }
            } else {
                s.expenses += day.plannedExpense
                // Hoy todavía no terminó: su diario es plan, no un olvido.
                if day.date < today {
                    s.spent += day.plannedExpense
                    s.unrecorded += day.plannedExpense
                    if day.plannedExpense > 0 {
                        byCategory[unrecordedCategory, default: 0] += day.plannedExpense
                    }
                } else {
                    s.planRemaining += day.plannedExpense
                }
            }
        }
        s.categories = byCategory.map { ($0.key, $0.value) }.sorted { $0.value > $1.value }
        return s
    }
}

// MARK: - Moneda (fmtCur en la web)

enum Money {
    static func symbol(for currency: String?) -> String {
        switch currency {
        case "USD", "MXN", "COP": return "$"
        case "GBP": return "£"
        case "BRL": return "R$"
        default: return "€"
        }
    }

    /// Sin decimales si el monto es redondo, con dos si tiene céntimos.
    static func format(_ n: Double, doc: FinancesDocument) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: doc.config.currencyLocale ?? "de-DE")
        let abs = Swift.abs(n)
        let hasCents = abs.truncatingRemainder(dividingBy: 1) != 0
        f.minimumFractionDigits = hasCents ? 2 : 0
        f.maximumFractionDigits = 2
        return symbol(for: doc.config.currency) + (f.string(from: NSNumber(value: abs)) ?? "\(abs)")
    }

    /// Igual, pero con el signo menos delante cuando es negativo: para ejes
    /// y saldos sueltos, donde no hay una columna que diga de qué lado está.
    static func signed(_ n: Double, doc: FinancesDocument) -> String {
        (n < 0 ? "-" : "") + format(n, doc: doc)
    }
}
