import Foundation
import Observation

/// Dónde vive un movimiento: los ingresos y los gastos fijos/recurrentes son
/// `events`; los gastos puntuales que registrás son `realExpenses`.
enum TransactionSource: Hashable {
    case event, realExpense
}

/// Un movimiento tal como se ve en un día, venga de donde venga.
struct DayTransaction: Identifiable, Hashable {
    let id: String
    let source: TransactionSource
    let type: FlowType
    let amount: Double
    let category: String
    let note: String?
    let isRecurring: Bool
    /// Fecha original del movimiento. En un recurrente es el primer mes, no el
    /// día que estás mirando.
    let date: String
    /// El banco, si lo tiene.
    var account: String? = nil
}

@Observable
final class FinanceStore {
    private(set) var document: FinancesDocument

    /// Gastos borrados acá que la nube todavía puede tener. Se guardan en disco
    /// hasta que una subida los confirme: si no, la próxima bajada los resucita.
    private(set) var deletedExpenseIds: Set<String>

    @ObservationIgnored var onLocalChange: (() -> Void)?
    /// Cualquier cambio del documento, venga de acá o de la nube: lo usan los
    /// avisos (presupuesto y cierre del día).
    @ObservationIgnored var onDocumentChange: (() -> Void)?

    private let fileURL: URL

    /// Cuándo se escribió este documento en el disco por última vez. Es lo que
    /// el primer login compara contra la nube para decidir quién manda.
    var lastLocalWrite: Date? {
        writer.flush()
        return (try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.modificationDate] as? Date
    }

    /// Copia el archivo tal como está a `carpeta`. Se usa antes de entrar con
    /// la cuenta: si la nube va a ganar, lo local no se pierde.
    func backupFile(to carpeta: URL) {
        writer.flush()
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        try? FileManager.default.copyItem(
            at: fileURL, to: carpeta.appendingPathComponent(fileURL.lastPathComponent))
    }
    private let tombstonesURL: URL
    @ObservationIgnored private lazy var writer = DiskWriter(url: fileURL)
    @ObservationIgnored private lazy var tombstonesWriter = DiskWriter(url: tombstonesURL)
    /// Lo último que se mandó a guardar de los borrados: sólo se reescribe
    /// cuando cambian.
    @ObservationIgnored private var tombstonesGuardados: Set<String>?

    /// El archivo local existía pero no se pudo leer. Mientras siga así las
    /// finanzas no se suben; la primera bajada con éxito las repone.
    private(set) var isUntrusted: Bool
    /// La nube no tiene este documento: no hay nada que reponer ni que pisar.
    func trustLocal() { isUntrusted = false }

    init(directory: URL? = nil) {
        let dir = directory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Congruence", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("finances.json")
        tombstonesURL = dir.appendingPathComponent("finances-deleted.json")

        var ilegible = false
        if let data = try? Data(contentsOf: fileURL),
           let doc = try? JSONDecoder().decode(FinancesDocument.self, from: data) {
            document = doc
        } else {
            document = .empty
            // Estaba pero no se entendió: se aparta en vez de pisarlo.
            if FileManager.default.fileExists(atPath: fileURL.path) {
                StoreRecovery.quarantine(fileURL)
                ilegible = true
            }
        }
        isUntrusted = ilegible
        if let data = try? Data(contentsOf: tombstonesURL),
           let ids = try? JSONDecoder().decode([String].self, from: data) {
            deletedExpenseIds = Set(ids)
        } else {
            deletedExpenseIds = []
        }
    }

    // MARK: - Persistencia

    private func writeToDisk() {
        let copia = document
        writer.schedule { try? JSONEncoder().encode(copia) }
        if tombstonesGuardados != deletedExpenseIds {
            let ids = Array(deletedExpenseIds)
            tombstonesGuardados = deletedExpenseIds
            tombstonesWriter.schedule { try? JSONEncoder().encode(ids) }
        }
    }

    private func commit() {
        writeToDisk()
        onLocalChange?()
        onDocumentChange?()
    }

    /// Versión de la nube: reemplaza todo sin avisar (si avisara, la volvería a subir).
    func adoptRemote(_ remote: FinancesDocument) {
        var clean = remote
        clean.raw.removeValue(forKey: "_forceAdoptAt")   // como la web: la marca no va al store
        if !deletedExpenseIds.isEmpty {
            clean.realExpenses = clean.realExpenses.filter { !deletedExpenseIds.contains($0.id) }
        }
        let eraDudoso = isUntrusted
        isUntrusted = false
        // Lo mismo que ya hay: nada que guardar ni que redibujar. La bajada de
        // cada minuto casi siempre cae acá.
        guard clean != document || eraDudoso else { return }
        // Llegó algo distinto: lo anotado para deshacer ya no vale.
        UndoCenter.shared.clear(self)
        document = clean
        writeToDisk()
        onDocumentChange?()
    }

    // MARK: - Deshacer y restaurar

    /// Anota cómo volver a como estaba todo, incluidos los borrados que la
    /// nube todavía no confirmó: deshacer un borrado tiene que quitar su marca
    /// o la próxima bajada lo volvería a esconder.
    private func registerUndo(_ name: String, restoring antes: FinancesDocument) {
        UndoCenter.shared.register(self, name: name) { store in
            let actual = store.document
            let borrados = store.deletedExpenseIds
            // Lo que vuelve a existir deja de estar borrado; lo que deja de
            // existir (rehacer) vuelve a estarlo.
            let vuelven = Set(antes.realExpenses.map(\.id))
            let seVan = Set(actual.realExpenses.map(\.id)).subtracting(vuelven)
            store.document = antes
            store.deletedExpenseIds = borrados.subtracting(vuelven).union(seVan)
            store.commit()
            store.registerUndo(name, restoring: actual)
        }
    }

    /// Reemplaza todo por una copia guardada. Cuenta como cambio local: se
    /// guarda y se sube.
    func restore(_ doc: FinancesDocument) {
        UndoCenter.shared.clear(self)
        let vuelven = Set(doc.realExpenses.map(\.id))
        let seVan = Set(document.realExpenses.map(\.id)).subtracting(vuelven)
        document = doc
        deletedExpenseIds = deletedExpenseIds.subtracting(vuelven).union(seVan)
        isUntrusted = false
        commit()
    }

    /// La subida se confirmó: los borrados ya no están en la nube.
    func clearTombstones() {
        deletedExpenseIds = []
        writeToDisk()
    }

    // MARK: - Lectura

    func transactions(on dateStr: String) -> [DayTransaction] {
        let prep = FinanceEngine.prepared(document)
        let events = prep.events(on: dateStr).map {
            DayTransaction(id: $0.id, source: .event, type: $0.type, amount: $0.amount,
                           category: $0.category, note: $0.note, isRecurring: $0.isRecurring,
                           date: $0.date, account: $0.account)
        }
        let real = (prep.realListByDate[dateStr] ?? []).map {
            DayTransaction(id: $0.id, source: .realExpense, type: .expense, amount: $0.amount,
                           category: $0.category, note: $0.note, isRecurring: false, date: $0.date,
                           account: $0.account)
        }
        return events + real
    }

    // MARK: - Mutaciones (addTransaction / updateTransaction / … de useFinanceStore.ts)

    /// Los ingresos y todo lo recurrente van a `events` (así el motor los repite
    /// cada mes); un gasto puntual va a `realExpenses`.
    func add(date: String, type: FlowType, amount: Double, category: String,
             isRecurring: Bool, note: String?, account: String? = nil) {
        let note = note?.isEmpty == true ? nil : note
        if type == .income || isRecurring {
            var events = document.events
            var event = FinancialEvent(date: date, type: type, amount: amount,
                                       category: category, isRecurring: isRecurring, note: note)
            event.account = account
            events.append(event)
            document.events = events
        } else {
            var real = document.realExpenses
            var gasto = DailyRealExpense(date: date, amount: amount,
                                         category: category.isEmpty ? "📦 Otros" : category,
                                         note: note)
            gasto.account = account
            real.append(gasto)
            document.realExpenses = real
        }
        commit()
    }

    // MARK: - Bancos

    /// Guarda tus bancos con el saldo que escribiste para el día `asOf`.
    ///
    /// Lo escrito es el saldo de ese día, no el de cuando empezaron a contar
    /// los movimientos: por eso a cada uno se le descuenta lo que ya entró y
    /// salió, y el saldo de hoy vuelve a dar exactamente lo que pusiste.
    func setAccounts(_ filas: [(id: String?, name: String, balance: Double)], asOf: String,
                     today: String = FinDate.todayKey()) {
        var config = document.config
        let validas = filas.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !validas.isEmpty else {
            config.accounts = []
            config.accountsSince = nil
            document.config = config
            commit()
            return
        }
        // Un saldo fechado en el futuro reinicia la cuenta desde ese día.
        let desde = asOf > today ? asOf : (config.accountsSince.flatMap { $0 <= today ? $0 : nil } ?? asOf)
        let net = FinanceEngine.accountNet(doc: document, from: desde, to: today)
        config.accounts = validas.map { fila in
            let id = fila.id ?? UUID().uuidString
            return BankAccount(id: id, name: fila.name.trimmingCharacters(in: .whitespaces),
                               balance: fila.balance - (net[id] ?? 0))
        }
        config.accountsSince = desde
        document.config = config
        commit()
    }

    func update(_ tx: DayTransaction, date: String, type: FlowType, amount: Double,
                category: String, isRecurring: Bool, note: String?, account: String? = nil) {
        let note = note?.isEmpty == true ? nil : note
        switch tx.source {
        case .event:
            var events = document.events
            guard let i = events.firstIndex(where: { $0.id == tx.id }) else { return }
            events[i].date = date
            events[i].type = type
            events[i].amount = amount
            events[i].category = category
            events[i].isRecurring = isRecurring
            events[i].note = note
            events[i].account = account
            document.events = events

        case .realExpense:
            var real = document.realExpenses
            guard let i = real.firstIndex(where: { $0.id == tx.id }) else { return }
            if isRecurring || type == .income {
                // Pasa a ser un evento (fijo recurrente o ingreso). Mantiene el id,
                // y el gasto puntual queda marcado como borrado para la nube.
                let moved = real.remove(at: i)
                var events = document.events
                var event = FinancialEvent(id: moved.id, date: date, type: type, amount: amount,
                                           category: category, isRecurring: isRecurring, note: note)
                event.raw = moved.raw.merging(event.raw) { _, new in new }
                event.raw.removeValue(forKey: "note")
                event.note = note
                event.account = account
                events.append(event)
                document.events = events
                document.realExpenses = real
                deletedExpenseIds.insert(moved.id)
            } else {
                real[i].date = date
                real[i].amount = amount
                real[i].category = category
                real[i].note = note
                real[i].account = account
                document.realExpenses = real
            }
        }
        commit()
    }

    func delete(_ tx: DayTransaction) {
        let antes = document
        defer { registerUndo("Borrar movimiento", restoring: antes) }
        switch tx.source {
        case .event:
            document.events = document.events.filter { $0.id != tx.id }
        case .realExpense:
            document.realExpenses = document.realExpenses.filter { $0.id != tx.id }
            deletedExpenseIds.insert(tx.id)
        }
        commit()
    }

    /// El presupuesto diario de un día puntual (la columna DIARIO).
    func setDailyBudget(_ budget: Double, on dateStr: String) {
        var overrides = document.overrides.filter { $0.date != dateStr }
        overrides.append(DailyOverride(date: dateStr, budget: max(0, budget)))
        document.overrides = overrides
        commit()
    }

    /// Quita el ajuste de un día: vuelve a su diario normal.
    func clearDailyBudget(on dateStr: String) {
        guard document.overrides.contains(where: { $0.date == dateStr }) else { return }
        document.overrides = document.overrides.filter { $0.date != dateStr }
        commit()
    }

    /// Un fijo del mes, pagado o no.
    func togglePaid(_ eventId: String, yearMonth: String) {
        let clave = "\(eventId)|\(yearMonth)"
        var pagados = document.paidFixed
        if pagados.contains(clave) { pagados.remove(clave) } else { pagados.insert(clave) }
        document.paidFixed = pagados
        commit()
    }

    /// Un ingreso entró (o no): recién ahí cuenta como plata tuya. Si dices a
    /// qué banco, queda anotado en el movimiento.
    func setReceived(_ recibido: Bool, eventId: String, date: String, account: String? = nil) {
        var config = document.config
        if config.confirmIncomeSince == nil { config.confirmIncomeSince = FinancialConfig.confirmIncomeDefault }
        var recibidos = config.receivedIncome
        let clave = "\(eventId)|\(date.prefix(7))"
        if recibido { recibidos.insert(clave) } else { recibidos.remove(clave) }
        config.receivedIncome = recibidos
        document.config = config
        if recibido, let account, let i = document.events.firstIndex(where: { $0.id == eventId }),
           document.events[i].account != account {
            var eventos = document.events
            eventos[i].account = account
            document.events = eventos
        }
        commit()
    }

    /// Los avisos de presupuesto que ya salieron: no se repiten en este mes
    /// ni en tus otros equipos.
    func markBudgetAlerts(_ marcas: [String]) {
        var config = document.config
        let antes = config.budgetAlerts
        let despues = antes.union(marcas)
        guard despues != antes else { return }
        config.budgetAlerts = despues
        document.config = config
        commit()
    }

    /// Cerrar un día sin gastos: el diario de ese día queda en 0. Sin esto,
    /// un día sin nada anotado se cobra el presupuesto entero, porque la app
    /// no distingue "no gasté" de "no anoté".
    func closeDayWithoutSpending(_ dateStr: String) {
        setDailyBudget(0, on: dateStr)
    }

    /// Un día está cerrado si tiene algo anotado o un ajuste propio.
    func isDayAccounted(_ dateStr: String) -> Bool {
        let prep = FinanceEngine.prepared(document)
        return prep.realListByDate[dateStr] != nil || prep.overrideByDate[dateStr] != nil
    }

    /// "Saldo actual": se recalcula el saldo inicial para que hoy dé lo que
    /// ingresaste, sin restar dos veces lo ya gastado (saveCurrentBalance en la web).
    /// A diferencia de la web, usa la proyección de hoy aunque estés mirando otro mes.
    func setCurrentBalance(_ value: Double, now: Date = Date()) {
        var config = document.config
        if let today = FinanceEngine.today(doc: document, now: now) {
            let flowToToday = today.balance - config.initialBalance
            config.initialBalance = value - flowToToday
        } else {
            config.initialBalance = value
        }
        config.actualBalanceDisplay = value
        document.config = config
        commit()
    }

    // MARK: - Empezar un mes

    struct MonthLine {
        var type: FlowType
        var name: String
        var amount: Double
        var day: Int
        /// El banco por el que entra o sale, si separas por bancos.
        var account: String? = nil
    }

    /// Lo que arma el asistente de inicio de mes, en un solo paso.
    ///
    /// Si no hay nada anotado antes de ese mes, el ciclo empieza ahí y el
    /// saldo que diste es con el que arranca. Si ya hay historia, el ciclo no
    /// se mueve (se perderían meses del gráfico anual) y el saldo se ajusta
    /// al de hoy, como "Saldo actual".
    func startMonth(year: Int, month: Int, balance: Double?, budget: Double,
                    lines: [MonthLine], now: Date = Date()) {
        let ym = String(format: "%04d-%02d", year, month)
        let desde = ym + "-01"
        let hayHistoria = document.realExpenses.contains { $0.date < desde }
            || document.events.contains { $0.date < desde }

        var config = document.config
        var cambios = config.budgetChanges
        cambios[ym] = budget
        config.budgetChanges = cambios
        if !hayHistoria {
            // Sin historia no hay otro presupuesto que respetar: lo que
            // hubiera de un inicio anterior (o mal fechado) se va.
            config.budgetChanges = [ym: budget]
            config.cycleStartYearMonth = ym
            config.monthlyFixedBudget = budget
            if let balance { config.initialBalance = balance }
        }
        document.config = config

        let dias = FinanceEngine.daysIn(year, month)
        var eventos = document.events
        for l in lines where l.amount > 0 {
            let dia = min(max(l.day, 1), dias)
            var evento = FinancialEvent(
                date: FinanceEngine.key(year, month, dia), type: l.type, amount: l.amount,
                category: FinanceCategories.guess(l.name, income: l.type == .income),
                isRecurring: true, note: l.name.isEmpty ? nil : l.name)
            evento.account = l.account
            eventos.append(evento)
        }
        document.events = eventos
        commit()

        // Con historia, el saldo real de hoy recalibra el recorrido.
        if hayHistoria, let balance {
            let c = FinanceEngine.calendar.dateComponents([.year, .month], from: now)
            if c.year == year && c.month == month { setCurrentBalance(balance, now: now) }
        }
    }

    // MARK: - Reinicio (RestartModal.tsx)

    /// Nuevo ciclo (setBudgetFromMonth): un presupuesto desde `year/month` sin
    /// tocar los meses anteriores. Con `clearFuture` borra los gastos reales y
    /// los ajustes diarios desde ese mes; los fijos recurrentes se mantienen.
    func startNewCycle(year: Int, month: Int, budget: Double, initialBalance: Double?,
                       clearFuture: Bool) {
        let ym = String(format: "%04d-%02d", year, month)
        var config = document.config
        var changes = config.budgetChanges
        changes[ym] = budget
        config.budgetChanges = changes
        if changes.count == 1 { config.monthlyFixedBudget = budget }
        // Como la web: un 0 cuenta como "no cambiar el saldo".
        if let initialBalance, initialBalance != 0 { config.initialBalance = initialBalance }
        document.config = config

        if clearFuture {
            let cutoff = ym + "-01"
            let removed = document.realExpenses.filter { $0.date >= cutoff }
            document.realExpenses = document.realExpenses.filter { $0.date < cutoff }
            document.overrides = document.overrides.filter { $0.date < cutoff }
            // Marcados, o la próxima sincronización los traería de vuelta de la nube.
            deletedExpenseIds.formUnion(removed.map(\.id))
        }
        commit()
    }

    /// Borrado total (resetAll + updateConfig). Antes guarda una copia de todo
    /// en backups/, por si fue sin querer.
    func resetAll(year: Int, month: Int, budget: Double, initialBalance: Double) {
        backupBeforeReset()
        let ym = String(format: "%04d-%02d", year, month)
        let old = document

        var fresh = old
        var config = FinancialConfig(raw: [:])
        config.initialBalance = initialBalance
        config.monthlyFixedBudget = budget
        config.set("cycleStartDate", .number(1))
        config.set("monthlyIncomeGoal", .number(3000))
        config.budgetChanges = [ym: budget]
        config.cycleStartYearMonth = ym
        // La moneda se conserva, como en la web.
        config.set("currency", old.config.raw["currency"])
        config.set("currencyLocale", old.config.raw["currencyLocale"])
        fresh.config = config
        fresh.events = []
        fresh.overrides = []
        fresh.realExpenses = []
        fresh.raw["savingsGoals"] = .object(["annual": .number(20000), "monthly": .number(1500)])
        fresh.raw["savingsEntries"] = .array([])
        fresh.raw["categoryBudgets"] = .object([:])
        document = fresh
        deletedExpenseIds.formUnion(old.realExpenses.map(\.id))
        commit()
        // Empezar de nuevo vuelve a ofrecer "Prepara el mes": es el paso que
        // sigue, aunque antes lo hubieras hecho o dejado para después.
        UserDefaults.standard.removeObject(forKey: "fin.monthStart.done")
        UserDefaults.standard.removeObject(forKey: "fin.monthStart.later")
    }

    private func backupBeforeReset() {
        let dir = fileURL.deletingLastPathComponent().appendingPathComponent("backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        if let data = try? JSONEncoder().encode(document) {
            try? data.write(to: dir.appendingPathComponent("finances-antes-de-reiniciar-\(f.string(from: Date())).json"))
        }
    }

    /// La moneda de todas las pantallas de Finanzas. Sólo cambia cómo se
    /// escriben los números, no los convierte.
    func setCurrency(_ currency: Currency) {
        var config = document.config
        config.currency = currency.rawValue
        config.currencyLocale = currency.locale
        document.config = config
        commit()
    }

    /// El presupuesto mensual desde un mes en adelante (setMonthlyDailyBudget):
    /// borra los ajustes diarios de ese mes para que rija el nuevo promedio.
    func setMonthlyBudget(_ total: Double, year: Int, month: Int) {
        let ym = String(format: "%04d-%02d", year, month)
        var config = document.config
        config.monthlyFixedBudget = total
        var changes = config.budgetChanges
        changes[ym] = total
        config.budgetChanges = changes
        document.config = config
        document.overrides = document.overrides.filter { !$0.date.hasPrefix(ym + "-") }
        commit()
    }

    // MARK: - Ahorro y presupuestos por categoría (SavingsGoalsModal, CategoryBudgetsPanel)

    enum GoalKind { case annual, monthly }

    func setSavingsGoal(_ kind: GoalKind, _ amount: Double) {
        guard amount >= 0 else { return }
        switch kind {
        case .annual:  document.annualGoal = amount
        case .monthly: document.monthlyGoal = amount
        }
        commit()
    }

    /// Los aportes nuevos van primero, como en la web.
    func addSavingsEntry(amount: Double, note: String) {
        guard amount > 0 else { return }
        document.savingsEntries.insert(
            SavingsEntry(amount: amount, note: note.trimmingCharacters(in: .whitespaces)), at: 0)
        commit()
    }

    func deleteSavingsEntry(_ id: String) {
        let antes = document
        defer { registerUndo("Borrar aporte", restoring: antes) }
        document.savingsEntries.removeAll { $0.id == id }
        commit()
    }

    /// Lo que tienes de verdad hoy en cada banco. Los bancos vuelven a contar
    /// desde hoy (lo "sin banco" acumulado se borra: ya está dentro de estos
    /// saldos) y la planilla se ajusta para que hoy dé el total.
    /// Devuelve cuánto se corrigió: lo que la app creía menos lo real.
    @discardableResult
    func reconcileAccounts(_ reales: [String: Double], now: Date = Date()) -> Double {
        let today = FinDate.todayKey(now)
        let antes = FinanceEngine.holdings(doc: document, now: now).today
        var config = document.config
        let hoyNet = FinanceEngine.accountNet(doc: document, from: today, to: today)
        let actuales = Dictionary(uniqueKeysWithValues: FinanceEngine.accountBalances(doc: document, today: today)
            .map { ($0.id, $0.balance) })
        config.accounts = config.accounts.map { cuenta in
            var c = cuenta
            let real = reales[cuenta.id] ?? actuales[cuenta.id] ?? cuenta.balance
            c.balance = real - (hoyNet[cuenta.id] ?? 0)
            return c
        }
        config.accountsSince = today
        document.config = config
        commit()
        let total = config.accounts.reduce(0) { $0 + (reales[$1.id] ?? actuales[$1.id] ?? 0) }
        setCurrentBalance(total, now: now)
        return antes - total
    }

    /// Los fijos que no dicen de qué banco salen pasan a salir de `cuenta`.
    func assignUnbankedFixed(to cuenta: String) {
        document.events = document.events.map { e in
            guard e.type == .expense, e.isRecurring, e.account == nil || e.account?.isEmpty == true else { return e }
            var x = e
            x.account = cuenta
            return x
        }
        commit()
    }

    /// A qué pilar va una categoría; `nil` la deja en lo básico.
    func setCategoryPillar(_ category: String, _ pillar: PillarId?) {
        var m = document.categoryPillars
        m[financeLabel(category)] = pillar?.rawValue ?? FinanceEngine.noPillar
        document.categoryPillars = m
        commit()
    }

    func setCategoryBudget(_ category: String, _ amount: Double) {
        guard amount >= 0 else { return }
        var budgets = document.categoryBudgets
        budgets[category] = amount
        document.categoryBudgets = budgets
        commit()
    }
}
