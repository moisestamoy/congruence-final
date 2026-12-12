import Foundation

/// "🍔 comida fuera" → "Comida fuera": sin el emoji y con mayúscula inicial.
func financeLabel(_ s: String) -> String {
    let sinEmoji = String(s.unicodeScalars.drop { !($0.properties.isAlphabetic || $0.properties.numericType != nil) })
        .trimmingCharacters(in: .whitespaces)
    let base = sinEmoji.isEmpty ? s : sinEmoji
    let limpio = base == base.uppercased() && base.count > 3 ? base.lowercased() : base
    return limpio.prefix(1).uppercased() + limpio.dropFirst()
}

// Lo que Finanzas saca de tus propios movimientos: lo pequeño que se repite,
// las suscripciones, cuántos meses te cubre lo que tienes, la semana, cómo
// gastas según cómo estás, a qué pilar va cada euro y los "¿y si…?" de la
// planilla. Nada de esto se guarda: se calcula cada vez.

extension FinanceEngine {
    // MARK: - Nombres para agrupar

    /// "Club House · ARS 74.533,33" y "CLUB HOUSE" son lo mismo: la nota sin
    /// lo que agrega el atajo después del punto medio; sin nota, la categoría.
    static func spendName(_ g: DailyRealExpense) -> (key: String, label: String) {
        let nota = (g.note ?? "").components(separatedBy: " · ").first?
            .trimmingCharacters(in: .whitespaces) ?? ""
        let base = nota.isEmpty ? g.category : nota
        return (QuickExpense.normalize(financeLabel(base)), financeLabel(base))
    }

    static func dayKey(_ d: Date) -> String { FinDate.todayKey(d) }

    static func addDays(_ n: Int, to key: String) -> String {
        dayKey(calendar.date(byAdding: .day, value: n, to: FinDate.date(key)) ?? FinDate.date(key))
    }

    /// El diario de hoy según el presupuesto del mes.
    static func dailyBudget(doc: FinancesDocument, on key: String) -> Double {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return 0 }
        return prepared(doc).budget(for: String(key.prefix(7))) / Double(daysIn(p[0], p[1]))
    }

    // MARK: - Lo pequeño que suma (gastos hormiga)

    struct SmallRepeat: Identifiable, Equatable {
        var id: String { key }
        let key: String
        let label: String
        let count: Int
        let total: Double
        /// A este ritmo, en un año.
        var perYear: Double { total * 365 / 30 }
    }

    /// Lo de poco monto que se repitió al menos tres veces en los últimos 30
    /// días. "Poco" es hasta el 60 % del diario (nunca menos de 8).
    static func smallRepeats(doc: FinancesDocument, now: Date = Date()) -> [SmallRepeat] {
        let hoy = dayKey(now)
        let desde = addDays(-29, to: hoy)
        let tope = max(8, dailyBudget(doc: doc, on: hoy) * 0.6)
        var grupos: [String: (labels: [String: Int], count: Int, total: Double)] = [:]
        for g in doc.realExpenses where g.date >= desde && g.date <= hoy && g.amount > 0 && g.amount <= tope {
            let n = spendName(g)
            var x = grupos[n.key] ?? ([:], 0, 0)
            x.count += 1
            x.total += g.amount
            x.labels[n.label, default: 0] += 1
            grupos[n.key] = x
        }
        // El nombre que más escribiste ("Café" antes que "Cafe").
        func nombre(_ l: [String: Int]) -> String {
            l.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }?.key ?? ""
        }
        return grupos.filter { $0.value.count >= 3 }
            .map { SmallRepeat(key: $0.key, label: nombre($0.value.labels), count: $0.value.count, total: $0.value.total) }
            .sorted { $0.total > $1.total }
            .prefix(4).map { $0 }
    }

    // MARK: - Suscripciones

    static let subscriptionWords = [
        "suscrip", "spotify", "netflix", "grok", "chatgpt", "openai", "claude", "icloud", "apple",
        "youtube", "disney", "hbo", "prime video", "amazon prime", "notion", "canva", "adobe", "figma",
        "gym", "gimnasio", "patreon", "dropbox", "google one", "linkedin", "duolingo", "whoop",
        "github", "cursor", "midjourney", "microsoft", "office 365", "xbox", "playstation", "twitch",
        "crunchyroll", "deezer", "tidal", "audible", "kindle", "perplexity", "gemini", "capcut"
    ]

    static func looksLikeSubscription(_ texto: String) -> Bool {
        let t = QuickExpense.normalize(texto)
        return subscriptionWords.contains { t.contains($0) }
    }

    struct Subscription: Identifiable, Equatable {
        let id: String
        let label: String
        let amount: Double
        /// El próximo cobro, hoy o después.
        let next: String
        /// Ya está en tus fijos. Si no, se dedujo de tus gastos.
        let isFixed: Bool
        var account: String? = nil
        var category: String = ""
    }

    /// El próximo día, desde `hoy`, en que cae un fijo mensual.
    static func nextOccurrence(of e: FinancialEvent, from hoy: String) -> String? {
        guard e.isRecurring else { return e.date >= hoy ? e.date : nil }
        let p = hoy.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        var (y, m) = (p[0], p[1])
        for _ in 0..<3 {
            let k = key(y, m, 1)
            for d in 1...daysIn(y, m) {
                let dia = key(y, m, d)
                if dia >= hoy, dia >= e.date,
                   occurs(e, on: d, yearMonth: String(k.prefix(7)), daysInMonth: daysIn(y, m), dateStr: dia) {
                    return dia
                }
            }
            (y, m) = next(y, m)
        }
        return nil
    }

    /// Las suscripciones que ya están en tus fijos y las que se repiten en tus
    /// gastos un mes tras otro por el mismo monto: tres meses seguidos, o dos
    /// si el nombre ya dice que lo es (Netflix, Spotify…).
    static func subscriptions(doc: FinancesDocument, now: Date = Date()) -> [Subscription] {
        let hoy = dayKey(now)
        var out: [Subscription] = []
        var conocidas = Set<String>()
        for e in doc.events where e.type == .expense && e.isRecurring {
            let nombre = (e.note?.isEmpty == false ? e.note! : e.category)
            guard looksLikeSubscription(nombre) || looksLikeSubscription(e.category),
                  let prox = nextOccurrence(of: e, from: hoy) else { continue }
            conocidas.insert(QuickExpense.normalize(financeLabel(nombre)))
            out.append(Subscription(id: e.id, label: financeLabel(nombre), amount: e.amount, next: prox,
                                    isFixed: true, account: e.account, category: e.category))
        }

        // Lo que se repite en los gastos de los últimos cuatro meses.
        let desde = addDays(-120, to: hoy)
        var porNombre: [String: [DailyRealExpense]] = [:]
        for g in doc.realExpenses where g.date >= desde && g.date <= hoy && g.amount > 0 {
            porNombre[spendName(g).key, default: []].append(g)
        }
        for (clave, gastos) in porNombre where !conocidas.contains(clave) {
            let porMes = Dictionary(grouping: gastos) { String($0.date.prefix(7)) }
            // Una sola vez por mes: un restaurante al que vas seguido no es una suscripción.
            guard porMes.values.allSatisfy({ $0.count == 1 }) else { continue }
            let orden = gastos.sorted { $0.date < $1.date }
            let montos = orden.map(\.amount).sorted()
            let medio = montos[montos.count / 2]
            guard orden.allSatisfy({ abs($0.amount - medio) <= medio * 0.15 }) else { continue }
            let nombre = spendName(orden.last!).label
            let minimo = looksLikeSubscription(nombre) || looksLikeSubscription(orden.last!.category) ? 2 : 3
            guard porMes.count >= minimo else { continue }
            let ultimo = orden.last!
            var prox = FinDate.date(ultimo.date)
            while dayKey(prox) < hoy {
                prox = calendar.date(byAdding: .month, value: 1, to: prox) ?? prox.addingTimeInterval(30 * 86_400)
            }
            out.append(Subscription(id: "auto-" + clave, label: nombre, amount: ultimo.amount,
                                    next: dayKey(prox), isFixed: false, account: ultimo.account,
                                    category: ultimo.category))
        }
        return out.sorted { $0.next == $1.next ? $0.amount > $1.amount : $0.next < $1.next }
    }

    // MARK: - Colchón (fondo de emergencia)

    struct Cushion: Equatable {
        /// Lo que tienes hoy, sin contar lo que falta cobrar.
        let safe: Double
        /// Un mes de vida: los fijos del mes más el día a día.
        let monthlyCost: Double
        var months: Double { monthlyCost > 0 ? safe / monthlyCost : 0 }
        /// Hasta qué día llegarías si hoy dejara de entrar dinero.
        let until: String
        static let goalMonths = 3.0
        var missing: Double { max(0, Self.goalMonths * monthlyCost - safe) }
    }

    static func cushion(doc: FinancesDocument, now: Date = Date()) -> Cushion? {
        let hoy = dayKey(now)
        let ym = String(hoy.prefix(7))
        let fijos = doc.events.filter { $0.type == .expense && $0.isRecurring && String($0.date.prefix(7)) <= ym }
            .reduce(0) { $0 + $1.amount }
        let costo = prepared(doc).budget(for: ym) + fijos
        guard costo > 0 else { return nil }
        let seguro = max(0, holdings(doc: doc, now: now).today)
        let dias = Int((seguro / (costo * 12 / 365)).rounded(.down))
        return Cushion(safe: seguro, monthlyCost: costo, until: addDays(dias, to: hoy))
    }

    // MARK: - La semana

    struct WeekReview: Equatable {
        let start: String
        let end: String
        /// Es la semana en curso (hoy es domingo); si no, la que terminó.
        let isCurrent: Bool
        /// Lo anotado en el día a día.
        let spent: Double
        /// Lo que el plan daba para esos días.
        let plan: Double
        /// Días pasados sin nada anotado ni cerrados.
        let unrecorded: [String]
        /// Dónde más se fue, y lo normal por semana en el mes anterior.
        var top: (name: String, value: Double, usual: Double)?
        let action: String

        static func == (a: WeekReview, b: WeekReview) -> Bool {
            a.start == b.start && a.spent == b.spent && a.plan == b.plan && a.unrecorded == b.unrecorded
                && a.top?.name == b.top?.name && a.top?.value == b.top?.value && a.action == b.action
        }
    }

    static func weekReview(doc: FinancesDocument, now: Date = Date()) -> WeekReview? {
        let hoy = dayKey(now)
        let diaSemana = calendar.component(.weekday, from: FinDate.date(hoy)) // 1 = domingo
        let esDomingo = diaSemana == 1
        let lunes: String
        if esDomingo { lunes = addDays(-6, to: hoy) }
        else { lunes = addDays(-((diaSemana + 5) % 7) - 7, to: hoy) }
        let domingo = addDays(6, to: lunes)

        let p = lunes.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        let meses = months(from: p[0], p[1], horizon: 2, doc: doc, today: now)
        let dias = meses.flatMap(\.days).filter { $0.date >= lunes && $0.date <= domingo && $0.date <= hoy }
        guard !dias.isEmpty, !meses.allSatisfy(\.beforeStart) else { return nil }

        let gastado = dias.reduce(0) { $0 + $1.realExpense }
        let prep = prepared(doc)
        // El plan es el diario del presupuesto para cada día del ciclo, aunque
        // ese día tenga un ajuste propio (un día cerrado sin gastos cuenta igual).
        let enCiclo = Set(meses.filter { !$0.beforeStart }.flatMap(\.days).map(\.date))
        let plan = dias.filter { enCiclo.contains($0.date) }
            .reduce(0) { $0 + dailyBudget(doc: doc, on: $1.date).rounded(.up) }
        let sinAnotar = dias.filter { $0.date < hoy && $0.realExpense == 0 && $0.plannedExpense > 0
            && prep.overrideByDate[$0.date] == nil }.map(\.date)

        // La categoría de la semana frente a su promedio de las cuatro anteriores.
        func porCategoria(_ desde: String, _ hasta: String) -> [String: Double] {
            var m: [String: Double] = [:]
            for g in doc.realExpenses where g.date >= desde && g.date <= hasta {
                m[financeLabel(g.category), default: 0] += g.amount
            }
            return m
        }
        let semana = porCategoria(lunes, domingo)
        let antes = porCategoria(addDays(-28, to: lunes), addDays(-1, to: lunes))
        var review = WeekReview(start: lunes, end: domingo, isCurrent: esDomingo, spent: gastado,
                                plan: plan, unrecorded: sinAnotar, top: nil, action: "")
        if let (nombre, valor) = semana.max(by: { $0.value < $1.value }) {
            review.top = (nombre, valor, (antes[nombre] ?? 0) / 4)
        }

        // Una sola acción, la que más mueve.
        let accion: String
        if !sinAnotar.isEmpty {
            let nombres = sinAnotar.map { DateFormatter.es("EEE d").string(from: FinDate.date($0)) }
            accion = "Anota o cierra " + (sinAnotar.count == 1 ? "el " : "los días ") + nombres.joined(separator: ", ") + "."
        } else if let t = review.top, t.usual > 0, t.value >= t.usual * 1.3, t.value - t.usual >= 20,
                  doc.categoryBudgets.keys.first(where: { financeLabel($0) == t.name }) == nil {
            let limite = (t.usual * 4.3 / 10).rounded(.up) * 10
            accion = "Ponle un límite a \(t.name.lowercased()): \(Money.format(limite, doc: doc)) al mes."
        } else if gastado > plan, let ritmo = dailyPace(doc: doc, now: now), ritmo.perDay > 0 {
            accion = "Esta semana, \(Money.format(ritmo.perDay, doc: doc)) por día para volver al plan."
        } else if plan - gastado >= 10 {
            accion = "Te sobraron \(Money.format(plan - gastado, doc: doc)): pásalos a ahorro."
        } else {
            accion = "Sigue igual: vas justo en el plan."
        }
        review = WeekReview(start: review.start, end: review.end, isCurrent: esDomingo, spent: gastado,
                            plan: plan, unrecorded: sinAnotar, top: review.top, action: accion)
        return review
    }

    // MARK: - Cómo gastas según cómo estás

    struct MoodSpend: Equatable {
        let label: String
        let goodLabel: String
        let badLabel: String
        let good: Double
        let bad: Double
        let goodDays: Int
        let badDays: Int
        /// Cuánto más (o menos, si es negativo) gastas en los días malos.
        var difference: Double { good > 0 ? (bad - good) / good : 0 }
    }

    /// El gasto medio del día a día según la recuperación de WHOOP y según
    /// cuánto cumpliste de tus hábitos, en los últimos 90 días ya cerrados.
    /// Solo cuando hay al menos cuatro días de cada lado.
    static func moodSpending(doc: FinancesDocument, recovery: [String: Double],
                             congruence: [String: Int], now: Date = Date()) -> [MoodSpend] {
        let hoy = dayKey(now)
        let desde = addDays(-90, to: hoy)
        let prep = prepared(doc)
        var dias: [(String, Double)] = []
        var k = desde
        while k < hoy {
            if let real = prep.realByDate[k] { dias.append((k, real)) }
            else if let ajuste = prep.overrideByDate[k], ajuste == 0 { dias.append((k, 0)) }
            k = addDays(1, to: k)
        }
        func media(_ xs: [Double]) -> Double { xs.isEmpty ? 0 : xs.reduce(0, +) / Double(xs.count) }
        var out: [MoodSpend] = []

        let verdes = dias.filter { (recovery[$0.0] ?? -1) >= 67 }.map(\.1)
        let rojos = dias.filter { recovery[$0.0].map { $0 >= 0 && $0 < 34 } ?? false }.map(\.1)
        if verdes.count >= 4, rojos.count >= 4 {
            out.append(MoodSpend(label: "Recuperación", goodLabel: "En verde", badLabel: "En rojo",
                                 good: media(verdes), bad: media(rojos),
                                 goodDays: verdes.count, badDays: rojos.count))
        }
        let cumplidos = dias.filter { (congruence[$0.0] ?? -1) >= 80 }.map(\.1)
        let flojos = dias.filter { congruence[$0.0].map { $0 >= 0 && $0 < 50 } ?? false }.map(\.1)
        if cumplidos.count >= 4, flojos.count >= 4 {
            out.append(MoodSpend(label: "Hábitos", goodLabel: "80 % o más", badLabel: "Menos de 50 %",
                                 good: media(cumplidos), bad: media(flojos),
                                 goodDays: cumplidos.count, badDays: flojos.count))
        }
        return out
    }

    // MARK: - A qué pilar va el dinero

    /// El pilar que más le pega a una categoría por su nombre. `nil`: lo
    /// básico (comida en casa, vivienda, transporte, servicios).
    static func guessPillar(_ categoria: String) -> PillarId? {
        let t = QuickExpense.normalize(financeLabel(categoria))
        func tiene(_ xs: [String]) -> Bool { xs.contains { t.contains($0) } }
        if tiene(["ahorro", "inversion", "prestamo", "deuda", "comision", "banco", "impuesto", "cripto"]) { return .financiero }
        if tiene(["gym", "gimnasio", "deporte", "salud", "farmacia", "medic", "suplement", "proteina",
                  "fisio", "whoop", "dentista", "entren"]) { return .fisico }
        if tiene(["libro", "curso", "educa", "terapia", "psico", "formacion", "meditac", "mentor"]) { return .mental }
        if tiene(["negocio", "trabajo", "software", "herramienta", "publicidad", "ads", "oficina",
                  "cowork", "marketing", "equipo"]) { return .laboral }
        if tiene(["ocio", "salida", "regalo", "viaje", "fiesta", "cita", "pareja", "fuera",
                  "restaurante", "bar", "amigos", "familia", "cine"]) { return .social }
        return nil
    }

    static let noPillar = "ninguno"

    /// El pilar de una categoría: el que elegiste o, si no elegiste, el adivinado.
    static func pillar(for categoria: String, doc: FinancesDocument) -> PillarId? {
        if let elegido = doc.categoryPillars[financeLabel(categoria)] {
            return elegido == noPillar ? nil : PillarId(rawValue: elegido)
        }
        return guessPillar(categoria)
    }

    struct PillarSpend: Identifiable, Equatable {
        var id: String { pillar?.rawValue ?? "basico" }
        let pillar: PillarId?
        let total: Double
        let share: Double
        let categories: [String]
    }

    /// Lo gastado de verdad este mes (fijos pasados y anotados, sin los días
    /// sin anotar), repartido por pilar.
    static func pillarSpending(month: MonthProjection, doc: FinancesDocument,
                               today: String = FinDate.todayKey()) -> [PillarSpend] {
        let s = stats(for: month, doc: doc, today: today)
        var porPilar: [String: (PillarId?, Double, [String])] = [:]
        for c in s.categories where c.name != unrecordedCategory && c.value > 0 {
            let p = pillar(for: c.name, doc: doc)
            var x = porPilar[p?.rawValue ?? "basico"] ?? (p, 0, [])
            x.1 += c.value
            let nombre = financeLabel(c.name)
            if !x.2.contains(nombre) { x.2.append(nombre) }
            porPilar[p?.rawValue ?? "basico"] = x
        }
        let total = porPilar.values.reduce(0) { $0 + $1.1 }
        guard total > 0 else { return [] }
        return porPilar.values.map { PillarSpend(pillar: $0.0, total: $0.1, share: $0.1 / total, categories: $0.2) }
            .sorted { $0.total > $1.total }
    }

    // MARK: - ¿Y si…? (escenarios en la planilla)

    struct Scenario: Identifiable, Equatable {
        var id = UUID().uuidString
        let label: String
        let amount: Double
        let date: String
        let isIncome: Bool
        let monthly: Bool
    }

    private static let monthNames = ["ene": 1, "feb": 2, "mar": 3, "abr": 4, "may": 5, "jun": 6,
                                     "jul": 7, "ago": 8, "sep": 9, "set": 9, "oct": 10, "nov": 11, "dic": 12]

    /// "moto 500 el 20", "+300 el 25", "netflix 13 cada mes", "viaje 900 3/1",
    /// "curso 200 15 ene", "cena 80 mañana". Sin día, hoy. Un día del mes que
    /// ya pasó es del mes que viene.
    static func parseScenario(_ texto: String, now: Date = Date()) -> Scenario? {
        var t = texto.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        var ingreso = false
        if t.hasPrefix("+") { ingreso = true; t.removeFirst() }
        var tokens = t.split(whereSeparator: \.isWhitespace).map(String.init)
        var norm = tokens.map(QuickExpense.normalize)

        var mensual = false
        for frase in [["cada", "mes"], ["al", "mes"], ["por", "mes"], ["mensual"]] {
            for i in 0..<max(0, norm.count - frase.count + 1) where Array(norm[i..<(i + frase.count)]) == frase {
                mensual = true
                tokens.removeSubrange(i..<(i + frase.count)); norm.removeSubrange(i..<(i + frase.count))
                break
            }
        }
        for (i, w) in norm.enumerated() where ["cobro", "cobro:", "entra", "ingreso", "me pagan"].contains(w) {
            ingreso = true; tokens.remove(at: i); norm.remove(at: i); break
        }

        let cal = calendar
        let hoy = cal.startOfDay(for: now)
        let c = cal.dateComponents([.year, .month, .day], from: hoy)
        var fecha: Date?

        func diaDelMes(_ d: Int, mes: Int?) -> Date? {
            var y = c.year!, m = mes ?? c.month!
            if mes == nil, d < c.day! { (y, m) = next(y, m) }
            if let mes, mes < c.month! || (mes == c.month! && d < c.day!) { y += 1 }
            guard (1...31).contains(d), d <= daysIn(y, m) else { return nil }
            return cal.date(from: DateComponents(year: y, month: m, day: d))
        }

        var i = 0
        while i < norm.count, fecha == nil {
            let w = norm[i]
            if w == "hoy" { fecha = hoy; tokens.remove(at: i); norm.remove(at: i); break }
            if w == "manana" { fecha = cal.date(byAdding: .day, value: 1, to: hoy); tokens.remove(at: i); norm.remove(at: i); break }
            // "20/12", "20-12"
            let partes = w.split(whereSeparator: { $0 == "/" || $0 == "-" }).compactMap { Int($0) }
            if partes.count == 2, w.contains("/") || w.contains("-"), (1...12).contains(partes[1]) {
                fecha = diaDelMes(partes[0], mes: partes[1]); tokens.remove(at: i); norm.remove(at: i); break
            }
            // "el 20", "el 20 de enero", "20 ene"
            let conEl = w == "el" && i + 1 < norm.count && Int(norm[i + 1]) != nil
            let idx = conEl ? i + 1 : i
            if let d = Int(norm[idx]), (1...31).contains(d) {
                var mes: Int?
                var fin = idx + 1
                if fin < norm.count, norm[fin] == "de" { fin += 1 }
                if fin < norm.count, let m = monthNames[String(norm[fin].prefix(3))] { mes = m; fin += 1 }
                else { fin = idx + 1 }
                if conEl || mes != nil {
                    fecha = diaDelMes(d, mes: mes)
                    tokens.removeSubrange(i..<fin); norm.removeSubrange(i..<fin)
                    break
                }
            }
            i += 1
        }

        // El monto: el primer número que queda.
        guard let j = tokens.firstIndex(where: { QuickExpense.number($0) != nil }),
              let monto = QuickExpense.number(tokens[j]), monto > 0 else { return nil }
        tokens.remove(at: j)
        let nombre = tokens.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return Scenario(label: nombre.isEmpty ? (ingreso ? "Ingreso" : "Gasto") : financeLabel(nombre),
                        amount: monto, date: dayKey(fecha ?? hoy), isIncome: ingreso, monthly: mensual)
    }

    /// El documento con los "¿y si…?" puestos como movimientos, para que la
    /// planilla los cuente. No se guarda.
    static func applying(_ escenarios: [Scenario], to doc: FinancesDocument) -> FinancesDocument {
        guard !escenarios.isEmpty else { return doc }
        var d = doc
        var eventos = d.events
        for s in escenarios {
            eventos.append(FinancialEvent(id: "sim-" + s.id, date: s.date, type: s.isIncome ? .income : .expense,
                                          amount: s.amount, category: "Simulación", isRecurring: s.monthly,
                                          note: s.label))
        }
        d.events = eventos
        return d
    }

    struct ScenarioImpact: Equatable {
        /// El día más bajo desde hoy, sin y con los "¿y si…?".
        let lowBefore: DayProjection
        let lowAfter: DayProjection
        /// El primer día que quedarías en negativo por culpa de ellos.
        let firstNegative: String?
    }

    static func scenarioImpact(before: [MonthProjection], after: [MonthProjection],
                               today: String = FinDate.todayKey()) -> ScenarioImpact? {
        let a = before.filter { !$0.beforeStart }.flatMap(\.days).filter { $0.date >= today }
        let b = after.filter { !$0.beforeStart }.flatMap(\.days).filter { $0.date >= today }
        guard let minA = a.min(by: { $0.balance < $1.balance }),
              let minB = b.min(by: { $0.balance < $1.balance }) else { return nil }
        let negativosAntes = Set(a.filter { $0.balance < 0 }.map(\.date))
        let primero = b.first { $0.balance < 0 && !negativosAntes.contains($0.date) }?.date
        return ScenarioImpact(lowBefore: minA, lowAfter: minB, firstNegative: primero)
    }

    // MARK: - Calendario de pagos

    struct PaymentItem: Identifiable, Equatable {
        let id: String
        let label: String
        let amount: Double
        let isIncome: Bool
        let paid: Bool
    }

    struct PaymentDay: Identifiable, Equatable {
        var id: String { date }
        let date: String
        let items: [PaymentItem]
        var out: Double { items.filter { !$0.isIncome }.reduce(0) { $0 + $1.amount } }
        var income: Double { items.filter(\.isIncome).reduce(0) { $0 + $1.amount } }
    }

    /// Cada pago del mes en su día: los fijos (y si ya los marcaste), los
    /// gastos anotados con fecha futura y lo que entra. Sin el día a día.
    static func paymentCalendar(year: Int, month: Int, doc: FinancesDocument,
                                today: String = FinDate.todayKey()) -> [PaymentDay] {
        let prep = prepared(doc)
        let ym = String(format: "%04d-%02d", year, month)
        return (1...daysIn(year, month)).map { d in
            let k = key(year, month, d)
            var items: [PaymentItem] = []
            for e in prep.events(on: k) {
                let nombre = financeLabel(e.note?.isEmpty == false ? e.note! : e.category)
                items.append(PaymentItem(id: e.id + k, label: nombre, amount: e.amount, isIncome: e.type == .income,
                                         paid: e.type == .income ? prep.config.isReceived(e.id, on: k)
                                             : doc.paidFixed.contains("\(e.id)|\(ym)")))
            }
            if k > today {
                for g in prep.realListByDate[k] ?? [] {
                    items.append(PaymentItem(id: g.id, label: spendName(g).label, amount: g.amount,
                                             isIncome: false, paid: false))
                }
            }
            return PaymentDay(date: k, items: items.sorted { $0.amount > $1.amount })
        }
    }

    /// Las semanas del mes (lunes a domingo) con lo que sale en cada una.
    static func paymentWeeks(_ dias: [PaymentDay]) -> [(start: String, out: Double)] {
        var out: [(String, Double)] = []
        for d in dias {
            let wd = calendar.component(.weekday, from: FinDate.date(d.date))
            if wd == 2 || out.isEmpty { out.append((d.date, 0)) }
            out[out.count - 1].1 += d.out
        }
        return out
    }
}

extension FinancesDocument {
    /// La categoría (sin emoji) → id del pilar, o "ninguno".
    var categoryPillars: [String: String] {
        get {
            guard case .object(let o)? = raw["categoryPillars"] else { return [:] }
            return o.compactMapValues { $0.stringValue }
        }
        set { raw["categoryPillars"] = .object(newValue.mapValues { .string($0) }) }
    }
}
