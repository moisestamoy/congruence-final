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

    static func month(year: Int, month: Int, prepared: Prepared, startBalance: Double,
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

        // El presupuesto vigente: el cambio más reciente que no sea posterior al mes.
        let activeBudget = prepared.budget(for: targetYM)
        let dailyBase = (activeBudget / Double(daysInMonth)).rounded(.up)

        // Los movimientos de cada día, en el orden en que están guardados.
        let porDia = prepared.buckets(year, month, daysInMonth: daysInMonth)

        var balance = startBalance
        var days: [DayProjection] = []
        days.reserveCapacity(daysInMonth)

        for day in 1...daysInMonth {
            let dateStr = key(year, month, day)
            var income = 0.0
            var fixed = 0.0
            for e in porDia[day] {
                if e.type == .income { income += e.amount } else { fixed += e.amount }
            }

            let planned = (prepared.overrideByDate[dateStr] ?? nil) ?? dailyBase
            let real = prepared.realByDate[dateStr] ?? 0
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
        let prep = prepared(doc)
        let validos = Set(prep.config.accounts.map(\.id))
        var net: [String: Double] = [:]
        func sumar(_ cuenta: String?, _ monto: Double) {
            let clave = cuenta.flatMap { validos.contains($0) ? $0 : nil } ?? ""
            net[clave, default: 0] += monto
        }
        for gasto in prep.realExpenses where gasto.date >= from && gasto.date <= to {
            sumar(gasto.account, -gasto.amount)
        }
        // Tope de dos años: un rango absurdo no cuelga la pantalla.
        var pasos = 0
        while dia <= fin, pasos < 740 {
            let clave = HabitDay.key(dia)
            for e in prep.events(on: clave) {
                // Un ingreso que todavía no confirmaste no está en ningún banco.
                if e.type == .income, !prep.config.isReceived(e.id, on: clave) { continue }
                sumar(e.account, e.type == .income ? e.amount : -e.amount)
            }
            dia = calendar.date(byAdding: .day, value: 1, to: dia) ?? fin.addingTimeInterval(1)
            pasos += 1
        }
        return net
    }

    /// El saldo de hoy de cada banco. Vacío si no separas por bancos.
    static func accountBalances(doc: FinancesDocument, today: String = FinDate.todayKey()) -> [AccountBalance] {
        let prep = prepared(doc)
        if let m = prep.balancesMemo, m.today == today { return m.value }
        let cuentas = prep.config.accounts
        guard !cuentas.isEmpty else { return [] }
        let desde = prep.config.accountsSince ?? today
        let net = accountNet(doc: doc, from: desde, to: today)
        var out = cuentas.map { AccountBalance(id: $0.id, name: $0.name, balance: $0.balance + (net[$0.id] ?? 0)) }
        if let suelto = net[""], abs(suelto) >= 0.005 {
            out.append(AccountBalance(id: "", name: "Sin asignar", balance: suelto))
        }
        prep.balancesMemo = (today, out)
        return out
    }

    // MARK: - Lo que tienes hoy y lo que falta cobrar

    struct PendingIncome: Identifiable, Equatable {
        let event: FinancialEvent
        let date: String
        var id: String { "\(event.id)|\(date)" }
        static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.event.amount == b.event.amount }
    }

    /// Los ingresos sin confirmar hasta fin de este mes: los que ya debían
    /// haber entrado y los que faltan. Por fecha.
    static func pendingIncome(doc: FinancesDocument, now: Date = Date()) -> [PendingIncome] {
        let prep = prepared(doc)
        let desde = prep.config.confirmIncomeSince ?? FinancialConfig.confirmIncomeDefault
        let c = calendar.dateComponents([.year, .month], from: now)
        let hasta = key(c.year!, c.month!, daysIn(c.year!, c.month!))
        guard desde <= hasta, var dia = HabitDay.formatter.date(from: desde),
              let fin = HabitDay.formatter.date(from: hasta) else { return [] }
        var out: [PendingIncome] = []
        var pasos = 0
        while dia <= fin, pasos < 740 {
            let clave = HabitDay.key(dia)
            for e in prep.events(on: clave) where e.type == .income && !prep.config.isReceived(e.id, on: clave) {
                out.append(PendingIncome(event: e, date: clave))
            }
            dia = calendar.date(byAdding: .day, value: 1, to: dia) ?? fin.addingTimeInterval(1)
            pasos += 1
        }
        return out
    }

    /// Lo que tienes hoy de verdad: la suma de tus bancos. Lo que no tiene
    /// banco va aparte (`unassigned`) para que lo ubiques, no para sumarlo.
    /// Sin bancos, el saldo de hoy de la planilla menos lo que no entró.
    struct Holdings: Equatable {
        var today: Double
        var unassigned: Double
        var usesAccounts: Bool
    }

    static func holdings(doc: FinancesDocument, now: Date = Date()) -> Holdings {
        let hoy = HabitDay.key(now)
        let saldos = accountBalances(doc: doc, today: hoy)
        if !saldos.isEmpty {
            return Holdings(today: saldos.filter { !$0.id.isEmpty }.reduce(0) { $0 + $1.balance },
                            unassigned: saldos.first { $0.id.isEmpty }?.balance ?? 0,
                            usesAccounts: true)
        }
        let planilla = today(doc: doc, now: now)?.balance
            ?? doc.config.actualBalanceDisplay ?? doc.config.initialBalance
        let sinEntrar = pendingIncome(doc: doc, now: now).filter { $0.date <= hoy }
            .reduce(0) { $0 + $1.event.amount }
        return Holdings(today: planilla - sinEntrar, unassigned: 0, usesAccounts: false)
    }

    /// Los eventos de una fecha de este documento, con lo ya preparado.
    static func events(doc: FinancesDocument, on dateStr: String) -> [FinancialEvent] {
        prepared(doc).events(on: dateStr)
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
        walkStart(prepared(doc), today: today)
    }

    static func walkStart(_ prep: Prepared, today: Date = Date()) -> (year: Int, month: Int) {
        let ym: String
        if let start = prep.config.cycleStartYearMonth, !start.isEmpty {
            ym = start
        } else {
            guard let first = prep.firstDate, first.count >= 7 else {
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
        let prep = prepared(doc)
        let inicio = walkStart(prep, today: today)

        var out: [MonthProjection] = []
        out.reserveCapacity(max(horizon, 0))
        var (y, m) = (fromYear, fromMonth)
        for _ in 0..<horizon {
            if (y, m) < inicio {
                // Antes del inicio el saldo es el de partida, sin moverse.
                out.append(month(year: y, month: m, prepared: prep,
                                 startBalance: prep.config.initialBalance, beforeStart: true))
            } else {
                out.append(prep.chained(y, m, inicio: inicio))
            }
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
        /// Lo que ya entró: ingresos confirmados hasta hoy.
        var incomeSoFar: Double = 0
        /// Ingresos del mes que no confirmaste: los atrasados y los que faltan.
        var incomePending: Double = 0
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
        let presupuesto = prepared(doc).budget(for: ym)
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
        // Un mes anterior al inicio del ciclo no cuenta nada: ni fijos ni
        // ingresos. Antes las tarjetas y la vista anual los sumaban igual.
        if month.beforeStart { return MonthStats() }
        let prep = prepared(doc)
        let clave = "\(month.id)|\(today)"
        if let memo = prep.statsMemo[clave], memo.days == month.days { return memo.value }
        var s = MonthStats()
        var byCategory: [String: Double] = [:]

        for day in month.days {
            let pasado = day.date <= today
            let dayEvents = prep.events(on: day.date)
            for e in dayEvents where e.type == .income {
                s.income += e.amount
                if !prep.config.isReceived(e.id, on: day.date) { s.incomePending += e.amount }
                else if pasado { s.incomeSoFar += e.amount }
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
                for e in prep.realListByDate[day.date] ?? [] {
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
        prep.statsMemo[clave] = (month.days, s)
        return s
    }
}

// MARK: - Avisos de presupuesto

/// Cuándo cruzaste el 80 % o el 100 % del presupuesto variable del mes o del
/// límite de una categoría. Se mira lo gastado hasta hoy: un gasto anotado con
/// fecha futura todavía no se gastó.
enum BudgetWatch {
    struct Crossing: Equatable, Identifiable {
        /// "AAAA-MM|total|80", "AAAA-MM|🍔 Comida|100".
        let id: String
        let title: String
        let body: String
        /// Los niveles que quedan avisados con éste: al cruzar el 100 % de
        /// golpe, el 80 % ya no tiene sentido.
        let marks: [String]
    }

    static let levels = [80, 100]

    static func crossings(doc: FinancesDocument, now: Date = Date()) -> [Crossing] {
        let cal = FinanceEngine.calendar
        let c = cal.dateComponents([.year, .month, .day], from: now)
        guard let y = c.year, let m = c.month, let d = c.day,
              FinanceEngine.pendingStart(doc: doc, now: now) == nil
        else { return [] }
        let ym = String(format: "%04d-%02d", y, m)
        let hoy = FinanceEngine.key(y, m, d)
        let ya = doc.config.budgetAlerts
        func money(_ n: Double) -> String { Money.format(n, doc: doc) }

        var porCategoria: [String: Double] = [:]
        var total = 0.0
        for g in doc.realExpenses where g.date.hasPrefix(ym) && g.date <= hoy {
            total += g.amount
            porCategoria[g.category, default: 0] += g.amount
        }

        var salida: [Crossing] = []
        func revisar(_ nombre: String, gastado: Double, tope: Double,
                     texto: (Int) -> (String, String)) {
            guard tope > 0 else { return }
            let pct = gastado / tope * 100
            let cruzados = levels.filter { pct >= Double($0) }
            guard let mayor = cruzados.last else { return }
            let marcas = cruzados.map { "\(ym)|\(nombre)|\($0)" }
            guard !ya.contains("\(ym)|\(nombre)|\(mayor)") else { return }
            let (titulo, cuerpo) = texto(mayor)
            salida.append(Crossing(id: "\(ym)|\(nombre)|\(mayor)", title: titulo, body: cuerpo, marks: marcas))
        }

        let presupuesto = FinanceEngine.prepared(doc).budget(for: ym)
        let diasMes = FinanceEngine.daysIn(y, m)
        let quedanDias = diasMes - d + 1
        revisar("total", gastado: total, tope: presupuesto) { nivel in
            if nivel >= 100 {
                return ("Te pasaste del presupuesto del mes",
                        "Llevas \(money(total)) de \(money(presupuesto)): \(money(total - presupuesto)) de más.")
            }
            let queda = presupuesto - total
            return ("Llevas el \(nivel) % del presupuesto del mes",
                    "Gastaste \(money(total)) de \(money(presupuesto)). Quedan \(money(queda)) para \(quedanDias) días, \(money(queda / Double(quedanDias))) por día.")
        }
        for (categoria, limite) in doc.categoryBudgets.sorted(by: { $0.key < $1.key }) {
            let gastado = porCategoria[categoria] ?? 0
            revisar(categoria, gastado: gastado, tope: limite) { nivel in
                nivel >= 100
                    ? ("\(categoria): pasaste el límite", "\(money(gastado)) de \(money(limite)) este mes, \(money(gastado - limite)) de más.")
                    : ("\(categoria): \(nivel) % del límite", "\(money(gastado)) de \(money(limite)) este mes.")
            }
        }
        return salida
    }
}

// MARK: - Lo que se saca del documento una sola vez

extension FinanceEngine {
    /// El documento ya desarmado: las listas tipadas, los totales por fecha y
    /// los meses calculados. Antes cada pantalla volvía a armar todo esto desde
    /// el JSON en cada redibujo, y recorría el ciclo entero varias veces.
    ///
    /// Vale mientras el documento sea exactamente el mismo: se compara por
    /// valor, así que no hay forma de que quede viejo.
    final class Prepared {
        let raw: [String: JSONValue]
        let config: FinancialConfig
        let events: [FinancialEvent]
        let realExpenses: [DailyRealExpense]
        let overrides: [DailyOverride]
        let realByDate: [String: Double]
        let realListByDate: [String: [DailyRealExpense]]
        /// Si hay dos ajustes para el mismo día gana el último, como en el `reduce` de la web.
        let overrideByDate: [String: Double?]
        /// La fecha más vieja entre eventos y gastos, para saber dónde arranca
        /// el recorrido cuando no hay inicio de ciclo.
        let firstDate: String?

        private let monthlyFixedBudget: Double
        private let budgetChangesDesc: [(key: String, value: Double)]
        private let slots: [Slot]
        private var bucketMemo: [String: [[FinancialEvent]]] = [:]
        private var chainMemo: [String: MonthProjection] = [:]
        private var budgetMemo: [String: Double] = [:]
        var statsMemo: [String: (days: [DayProjection], value: MonthStats)] = [:]
        var balancesMemo: (today: String, value: [AccountBalance])?

        /// Dónde cae cada evento, resuelto una vez.
        private enum Slot {
            /// Recurrente: su día y el mes desde el que corre.
            case recurring(day: Int, since: String)
            /// Puntual, con fecha bien formada.
            case once(ym: String, day: Int)
            /// Nunca coincide con un día (fecha rota).
            case never
        }

        init(_ doc: FinancesDocument) {
            raw = doc.raw
            config = doc.config
            events = doc.events
            realExpenses = doc.realExpenses
            overrides = doc.overrides
            monthlyFixedBudget = config.monthlyFixedBudget
            budgetChangesDesc = config.budgetChanges.sorted { $0.key > $1.key }

            var total: [String: Double] = [:]
            var lista: [String: [DailyRealExpense]] = [:]
            for e in realExpenses {
                let fecha = e.date
                total[fecha, default: 0] += e.amount
                lista[fecha, default: []].append(e)
            }
            realByDate = total
            realListByDate = lista

            var ajustes: [String: Double?] = [:]
            for o in overrides { ajustes[o.date] = o.budget }
            overrideByDate = ajustes

            firstDate = (events.map(\.date) + realExpenses.map(\.date)).min()

            slots = events.map { e in
                let fecha = e.date
                let parts = fecha.split(separator: "-")
                if e.isRecurring {
                    guard parts.count == 3, let dia = Int(parts[2]) else { return .never }
                    return .recurring(day: dia, since: "\(parts[0])-\(parts[1])")
                }
                guard parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]),
                      let d = Int(parts[2]), FinanceEngine.key(y, m, d) == fecha
                else { return .never }
                return .once(ym: String(fecha.prefix(7)), day: d)
            }
        }

        func budget(for ym: String) -> Double {
            if let b = budgetMemo[ym] { return b }
            let b = budgetChangesDesc.first { $0.key <= ym }?.value ?? monthlyFixedBudget
            budgetMemo[ym] = b
            return b
        }

        /// Los eventos de cada día del mes (índice = día; el 0 queda vacío),
        /// en el orden en que están guardados.
        func buckets(_ y: Int, _ m: Int, daysInMonth: Int) -> [[FinancialEvent]] {
            let ym = String(format: "%04d-%02d", y, m)
            if let b = bucketMemo[ym] { return b }
            var out = [[FinancialEvent]](repeating: [], count: daysInMonth + 1)
            for (i, slot) in slots.enumerated() {
                switch slot {
                case .recurring(let dia, let since):
                    if ym < since { continue }
                    let cae = min(dia, daysInMonth)
                    if cae >= 1 { out[cae].append(events[i]) }
                case .once(let suYM, let dia):
                    if suYM == ym, dia >= 1, dia <= daysInMonth { out[dia].append(events[i]) }
                case .never:
                    continue
                }
            }
            bucketMemo[ym] = out
            return out
        }

        /// Los eventos de una fecha, contando los recurrentes.
        func events(on dateStr: String) -> [FinancialEvent] {
            let p = dateStr.split(separator: "-")
            guard p.count == 3, let y = Int(p[0]), let m = Int(p[1]), let d = Int(p[2]) else { return [] }
            // Sólo las fechas escritas como las escribe la app pasan por la
            // tabla; cualquier otra forma se resuelve como siempre.
            guard m >= 1, m <= 12, FinanceEngine.key(y, m, d) == dateStr else {
                return FinanceEngine.events(events, on: dateStr)
            }
            let dias = FinanceEngine.daysIn(y, m)
            guard d >= 1, d <= dias else { return FinanceEngine.events(events, on: dateStr) }
            return buckets(y, m, daysInMonth: dias)[d]
        }

        /// Un mes del recorrido, con el saldo encadenado desde `inicio`. Los
        /// meses ya calculados se reusan: ver diciembre no vuelve a recorrer
        /// de enero a noviembre.
        func chained(_ y: Int, _ m: Int, inicio: (year: Int, month: Int)) -> MonthProjection {
            let prefijo = "\(inicio.year)-\(inicio.month)|"
            func clave(_ y: Int, _ m: Int) -> String { prefijo + "\(y)-\(m)" }
            if let listo = chainMemo[clave(y, m)] { return listo }

            // Se retrocede hasta el último mes ya calculado (o el inicio)…
            var pendientes: [(Int, Int)] = []
            var (cy, cm) = (y, m)
            var balance = config.initialBalance
            while true {
                if let listo = chainMemo[clave(cy, cm)] {
                    balance = listo.days.last?.balance ?? balance
                    break
                }
                pendientes.append((cy, cm))
                if (cy, cm) == (inicio.year, inicio.month) { break }
                (cy, cm) = FinanceEngine.previous(cy, cm)
            }
            // …y se avanza desde ahí.
            var ultimo: MonthProjection?
            for (py, pm) in pendientes.reversed() {
                let p = FinanceEngine.month(year: py, month: pm, prepared: self, startBalance: balance)
                chainMemo[clave(py, pm)] = p
                if let last = p.days.last { balance = last.balance }
                ultimo = p
            }
            return ultimo!
        }
    }

    private static var lastPrepared: [Prepared] = []
    private static let preparedLock = NSLock()

    /// Lo preparado para este documento. Se guardan los dos últimos: el de la
    /// app y, de paso, el de una vista previa o una hoja que arma el suyo.
    static func prepared(_ doc: FinancesDocument) -> Prepared {
        preparedLock.lock()
        defer { preparedLock.unlock() }
        if let i = lastPrepared.firstIndex(where: { $0.raw == doc.raw }) {
            let p = lastPrepared[i]
            if i != 0 { lastPrepared.swapAt(0, i) }
            return p
        }
        let p = Prepared(doc)
        lastPrepared.insert(p, at: 0)
        if lastPrepared.count > 2 { lastPrepared.removeLast() }
        return p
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
        let config = doc.raw["config"]?.objectValue
        let abs = Swift.abs(n)
        let hasCents = abs.truncatingRemainder(dividingBy: 1) != 0
        let f = formatter(locale: config?["currencyLocale"]?.stringValue ?? "de-DE", cents: hasCents)
        return symbol(for: config?["currency"]?.stringValue) + (f.string(from: NSNumber(value: abs)) ?? "\(abs)")
    }

    /// Un formateador por configuración regional y por "con céntimos o sin":
    /// antes se armaba uno nuevo para cada monto de cada pantalla.
    private static func formatter(locale: String, cents: Bool) -> NumberFormatter {
        let clave = cents ? locale + "|c" : locale
        formatterLock.lock()
        defer { formatterLock.unlock() }
        if let f = formatters[clave] { return f }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: locale)
        f.minimumFractionDigits = cents ? 2 : 0
        f.maximumFractionDigits = 2
        formatters[clave] = f
        return f
    }
    private static var formatters: [String: NumberFormatter] = [:]
    private static let formatterLock = NSLock()

    /// Igual, pero con el signo menos delante cuando es negativo: para ejes
    /// y saldos sueltos, donde no hay una columna que diga de qué lado está.
    static func signed(_ n: Double, doc: FinancesDocument) -> String {
        (n < 0 ? "-" : "") + format(n, doc: doc)
    }
}

// MARK: - Lo seguro y lo que viene (cabecera y lista de Finanzas)

extension FinanceEngine {
    /// Hasta cuándo llega la planilla sin los ingresos que todavía no
    /// confirmaste, y cómo cierra el mes con y sin ellos.
    struct Outlook: Equatable {
        /// El primer día desde hoy en que el saldo, sin lo que falta cobrar,
        /// queda por debajo de cero. `nil`: llegas a fin de mes.
        var shortDate: String?
        /// Lo que falta ese día.
        var shortBy: Double = 0
        /// El saldo del último día del mes, contando todo.
        var endBalance: Double = 0
        /// El mismo saldo sin lo que falta cobrar.
        var safeEndBalance: Double = 0
        /// Lo que falta cobrar este mes.
        var pending: Double = 0
    }

    static func outlook(doc: FinancesDocument, now: Date = Date()) -> Outlook? {
        let c = calendar.dateComponents([.year, .month], from: now)
        guard let y = c.year, let m = c.month,
              let mes = months(from: y, m, horizon: 1, doc: doc, today: now).first,
              !mes.beforeStart, let ultimo = mes.days.last else { return nil }
        let hoy = FinDate.todayKey(now)
        let pendientes = pendingIncome(doc: doc, now: now)
        var out = Outlook(endBalance: ultimo.balance)
        out.pending = pendientes.reduce(0) { $0 + $1.event.amount }
        out.safeEndBalance = ultimo.balance - out.pending
        for dia in mes.days where dia.date >= hoy {
            let sinCobrar = pendientes.filter { $0.date <= dia.date }.reduce(0) { $0 + $1.event.amount }
            let seguro = dia.balance - sinCobrar
            if seguro < 0 {
                out.shortDate = dia.date
                out.shortBy = -seguro
                break
            }
        }
        return out
    }

    /// Cuánto puedes gastar por día lo que queda del mes sin pasarte del
    /// presupuesto variable, y a cuánto vienes gastando.
    struct DailyPace: Equatable {
        /// Por día para los días que vienen (o lo que queda, si hoy es el último).
        var perDay: Double
        /// Lo gastado de verdad hasta hoy, dividido entre los días que van.
        var average: Double
        var daysAhead: Int
    }

    static func dailyPace(doc: FinancesDocument, now: Date = Date()) -> DailyPace? {
        guard let a = allowance(doc: doc, now: now) else { return nil }
        let hoy = FinDate.todayKey(now)
        let c = calendar.dateComponents([.year, .month, .day], from: now)
        guard let y = c.year, let m = c.month, let d = c.day,
              let mes = months(from: y, m, horizon: 1, doc: doc, today: now).first else { return nil }
        let gastado = mes.days.filter { $0.date <= hoy }.reduce(0) { $0 + $1.realExpense }
        let despues = a.daysLeft - 1
        return DailyPace(perDay: despues > 0 ? a.remaining / Double(despues) : a.remaining,
                         average: gastado / Double(max(d, 1)), daysAhead: despues)
    }

    /// Lo que viene de aquí a fin de mes: ingresos y fijos, gastos anotados
    /// con fecha futura y los ingresos atrasados que no marcaste.
    struct Coming: Identifiable, Equatable {
        let id: String
        let date: String
        let title: String
        let amount: Double
        let isIncome: Bool
        /// Un ingreso que todavía no confirmaste.
        let pending: Bool
    }

    static func coming(doc: FinancesDocument, now: Date = Date()) -> [Coming] {
        let hoy = FinDate.todayKey(now)
        let c = calendar.dateComponents([.year, .month], from: now)
        guard let y = c.year, let m = c.month else { return [] }
        let fin = key(y, m, daysIn(y, m))
        let prep = prepared(doc)
        func titulo(_ note: String?, _ cat: String) -> String {
            if let n = note?.trimmingCharacters(in: .whitespaces), !n.isEmpty { return n }
            return cat
        }
        var out: [Coming] = []
        // Los atrasados primero: ya debían haber entrado.
        for p in pendingIncome(doc: doc, now: now) where p.date <= hoy {
            out.append(Coming(id: "p|\(p.id)", date: p.date, title: titulo(p.event.note, p.event.category),
                              amount: p.event.amount, isIncome: true, pending: true))
        }
        guard var dia = calendar.date(byAdding: .day, value: 1, to: FinDate.date(hoy)) else { return out }
        var pasos = 0
        while HabitDay.key(dia) <= fin, pasos < 40 {
            let k = HabitDay.key(dia)
            for e in prep.events(on: k) {
                // Un fijo que ya marcaste pagado no está por venir.
                if e.type == .expense, doc.paidFixed.contains("\(e.id)|\(k.prefix(7))") { continue }
                let pend = e.type == .income && !prep.config.isReceived(e.id, on: k)
                out.append(Coming(id: "e|\(e.id)|\(k)", date: k, title: titulo(e.note, e.category),
                                  amount: e.amount, isIncome: e.type == .income, pending: pend))
            }
            for g in prep.realListByDate[k] ?? [] {
                out.append(Coming(id: "r|\(g.id)", date: k, title: titulo(g.note, g.category),
                                  amount: g.amount, isIncome: false, pending: false))
            }
            dia = calendar.date(byAdding: .day, value: 1, to: dia) ?? dia.addingTimeInterval(86_400)
            pasos += 1
        }
        return out
    }
}
