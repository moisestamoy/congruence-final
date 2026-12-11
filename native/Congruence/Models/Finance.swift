import Foundation

enum FlowType: String, Hashable {
    case income, expense
}

/// `FinancialEvent` de la web: ingresos, y gastos fijos o recurrentes.
struct FinancialEvent: JSONRecord, Identifiable {
    var raw: [String: JSONValue]
    init(raw: [String: JSONValue]) { self.raw = raw }

    init(id: String = UUID().uuidString, date: String, type: FlowType, amount: Double,
         category: String, isRecurring: Bool, note: String? = nil) {
        raw = [:]
        self.id = id; self.date = date; self.type = type
        self.amount = amount; self.category = category; self.isRecurring = isRecurring
        self.note = note
    }

    var id: String { get { string("id") ?? "" } set { set("id", .string(newValue)) } }
    var date: String { get { string("date") ?? "" } set { set("date", .string(newValue)) } }
    var type: FlowType {
        get { FlowType(rawValue: string("type") ?? "") ?? .expense }
        set { set("type", .string(newValue.rawValue)) }
    }
    var amount: Double { get { double("amount") ?? 0 } set { set("amount", .number(newValue)) } }
    var category: String { get { string("category") ?? "" } set { set("category", .string(newValue)) } }
    var isRecurring: Bool { get { bool("isRecurring") ?? false } set { set("isRecurring", .bool(newValue)) } }
    var note: String? { get { string("note") } set { set("note", .from(newValue)) } }
    /// De qué banco salió o a cuál entró (id de `BankAccount`). Opcional.
    var account: String? { get { string("account") } set { set("account", .from(newValue)) } }
}

/// `DailyRealExpense` de la web: el gasto real que registraste.
struct DailyRealExpense: JSONRecord, Identifiable {
    var raw: [String: JSONValue]
    init(raw: [String: JSONValue]) { self.raw = raw }

    init(id: String = UUID().uuidString, date: String, amount: Double, category: String,
         note: String? = nil) {
        raw = [:]
        self.id = id; self.date = date; self.amount = amount; self.category = category
        self.note = note
    }

    var id: String { get { string("id") ?? "" } set { set("id", .string(newValue)) } }
    var date: String { get { string("date") ?? "" } set { set("date", .string(newValue)) } }
    var amount: Double { get { double("amount") ?? 0 } set { set("amount", .number(newValue)) } }
    var category: String { get { string("category") ?? "" } set { set("category", .string(newValue)) } }
    var note: String? { get { string("note") } set { set("note", .from(newValue)) } }
    /// De qué banco salió o a cuál entró (id de `BankAccount`). Opcional.
    var account: String? { get { string("account") } set { set("account", .from(newValue)) } }
}

/// `DailyOverride`: el presupuesto diario ajustado a mano para un día.
struct DailyOverride: JSONRecord {
    var raw: [String: JSONValue]
    init(raw: [String: JSONValue]) { self.raw = raw }

    init(date: String, budget: Double?) {
        raw = [:]
        self.date = date
        self.budget = budget
    }

    var date: String { get { string("date") ?? "" } set { set("date", .string(newValue)) } }
    var budget: Double? { get { double("budget") } set { set("budget", .from(newValue)) } }
}

struct SavingsEntry: JSONRecord, Identifiable {
    var raw: [String: JSONValue]
    init(raw: [String: JSONValue]) { self.raw = raw }

    var id: String { string("id") ?? "" }
    /// ISO completo (con hora), como lo guarda la web.
    var date: String { string("date") ?? "" }
    var amount: Double { double("amount") ?? 0 }
    var note: String { string("note") ?? "" }

    /// Un aporte nuevo, fechado ahora, con la misma forma que los de la web.
    init(amount: Double, note: String) {
        raw = [:]
        set("id", .string(UUID().uuidString))
        set("date", .string(ISO8601DateFormatter().string(from: Date())))
        set("amount", .number(amount))
        if !note.isEmpty { set("note", .string(note)) }
    }

    var parsedDate: Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: date) ?? ISO8601DateFormatter().date(from: date)
    }
}

/// Un banco o cuenta donde está parte de tu plata.
struct BankAccount: JSONRecord, Identifiable {
    var raw: [String: JSONValue]
    init(raw: [String: JSONValue]) { self.raw = raw }

    init(id: String = UUID().uuidString, name: String, balance: Double) {
        raw = [:]
        self.id = id; self.name = name; self.balance = balance
    }

    var id: String { get { string("id") ?? "" } set { set("id", .string(newValue)) } }
    var name: String { get { string("name") ?? "" } set { set("name", .string(newValue)) } }
    /// Lo que había en la cuenta el día `accountsSince`. El saldo de hoy sale
    /// de sumarle lo que entró y restarle lo que salió desde entonces.
    var balance: Double { get { double("balance") ?? 0 } set { set("balance", .number(newValue)) } }
}

/// `FinancialConfig` de la web.
struct FinancialConfig: JSONRecord {
    var raw: [String: JSONValue]
    init(raw: [String: JSONValue]) { self.raw = raw }

    /// Tus bancos, si separas el saldo. Vive dentro de `config` a propósito:
    /// la web conserva lo que no conoce acá adentro, pero al guardar descarta
    /// las claves nuevas de primer nivel del documento.
    var accounts: [BankAccount] {
        get { [BankAccount](json: raw["accounts"]) }
        set { raw["accounts"] = newValue.isEmpty ? nil : newValue.json }
    }
    /// Desde qué día (AAAA-MM-DD) cuentan los movimientos sobre `balance`.
    var accountsSince: String? {
        get { string("accountsSince") }
        set { set("accountsSince", .from(newValue)) }
    }

    /// Los ingresos que ya confirmaste como recibidos, como
    /// "idDelMovimiento|AAAA-MM". Un ingreso planificado no cuenta como plata
    /// tuya por llegar su fecha: cuenta cuando dices que entró. Vive en
    /// `config` por lo mismo que los bancos.
    var receivedIncome: Set<String> {
        get { Set((raw["receivedIncome"]?.arrayValue ?? []).compactMap(\.stringValue)) }
        set { raw["receivedIncome"] = newValue.isEmpty ? nil : .array(newValue.sorted().map { .string($0) }) }
    }
    /// Desde qué día (AAAA-MM-DD) los ingresos se confirman a mano. Los
    /// anteriores se dan por recibidos: es la historia de antes de que esto
    /// existiera.
    var confirmIncomeSince: String? {
        get { string("confirmIncomeSince") }
        set { set("confirmIncomeSince", .from(newValue)) }
    }
    /// Los avisos de presupuesto que ya salieron, como "AAAA-MM|total|80" o
    /// "AAAA-MM|🍔 Comida|100". Viaja con el documento para que el iPhone y
    /// la Mac no avisen dos veces lo mismo.
    var budgetAlerts: Set<String> {
        get { Set((raw["budgetAlerts"]?.arrayValue ?? []).compactMap(\.stringValue)) }
        set { raw["budgetAlerts"] = newValue.isEmpty ? nil : .array(newValue.sorted().map { .string($0) }) }
    }
    /// El día en que esto empezó a existir: lo anterior ya estaba contado.
    static let confirmIncomeDefault = "2026-12-05"
    /// Si el ingreso `id` que cae el día `date` ya está en tus cuentas.
    func isReceived(_ id: String, on date: String) -> Bool {
        guard date >= (confirmIncomeSince ?? Self.confirmIncomeDefault) else { return true }
        return receivedIncome.contains("\(id)|\(date.prefix(7))")
    }

    var initialBalance: Double {
        get { double("initialBalance") ?? 0 }
        set { set("initialBalance", .number(newValue)) }
    }
    var actualBalanceDisplay: Double? {
        get { double("actualBalanceDisplay") }
        set { set("actualBalanceDisplay", .from(newValue)) }
    }
    var monthlyFixedBudget: Double {
        get { double("monthlyFixedBudget") ?? 1500 }
        set { set("monthlyFixedBudget", .number(newValue)) }
    }
    var budgetChanges: [String: Double] {
        get {
            (raw["budgetChanges"]?.objectValue ?? [:]).compactMapValues(\.doubleValue)
        }
        set { set("budgetChanges", .object(newValue.mapValues(JSONValue.number))) }
    }
    var cycleStartYearMonth: String? {
        get { string("cycleStartYearMonth") }
        set { set("cycleStartYearMonth", .from(newValue)) }
    }
    var currency: String? {
        get { string("currency") }
        set { set("currency", .from(newValue)) }
    }
    var currencyLocale: String? {
        get { string("currencyLocale") }
        set { set("currencyLocale", .from(newValue)) }
    }
}

/// Las monedas que ofrece la web (CURRENCIES en BudgetModal.tsx), con el
/// mismo código y la misma configuración regional, para que las dos apps
/// escriban exactamente lo mismo.
enum Currency: String, CaseIterable, Identifiable {
    case EUR, USD, MXN, COP, GBP, BRL
    var id: String { rawValue }

    var locale: String {
        switch self {
        case .EUR: return "de-DE"
        case .USD: return "en-US"
        case .MXN: return "es-MX"
        case .COP: return "es-CO"
        case .GBP: return "en-GB"
        case .BRL: return "pt-BR"
        }
    }
    var symbol: String { Money.symbol(for: rawValue) }
}

/// Exactamente lo que guarda la columna `finances_data`.
struct FinancesDocument: JSONRecord {
    var raw: [String: JSONValue]
    init(raw: [String: JSONValue]) { self.raw = raw }

    var config: FinancialConfig {
        get { FinancialConfig(raw: raw["config"]?.objectValue ?? [:]) }
        set { raw["config"] = newValue.json }
    }
    var events: [FinancialEvent] {
        get { RecordCache.array(raw["events"]) }
        set { raw["events"] = newValue.json }
    }
    var overrides: [DailyOverride] {
        get { RecordCache.array(raw["overrides"]) }
        set { raw["overrides"] = newValue.json }
    }
    var realExpenses: [DailyRealExpense] {
        get { RecordCache.array(raw["realExpenses"]) }
        set { raw["realExpenses"] = newValue.json }
    }
    var savingsEntries: [SavingsEntry] {
        get { [SavingsEntry](json: raw["savingsEntries"]) }
        set { raw["savingsEntries"] = newValue.json }
    }

    var annualGoal: Double {
        get {
            let v = raw["savingsGoals"]?.objectValue?["annual"]?.doubleValue ?? 20000
            return v == 0 ? 20000 : v   // `savingsGoals?.annual || 20000` en la web
        }
        set { setGoal("annual", newValue) }
    }
    var monthlyGoal: Double {
        get { raw["savingsGoals"]?.objectValue?["monthly"]?.doubleValue ?? 0 }
        set { setGoal("monthly", newValue) }
    }

    /// Cambia una meta sin pisar la otra, como el `{...state.savingsGoals}` de la web.
    private mutating func setGoal(_ key: String, _ value: Double) {
        var goals = raw["savingsGoals"]?.objectValue ?? [:]
        goals[key] = .number(value)
        raw["savingsGoals"] = .object(goals)
    }

    /// Límite de gasto mensual por categoría. 0 o ausente es "sin límite".
    /// Los fijos que ya pagaste, como "idDelMovimiento|AAAA-MM": un mismo
    /// arriendo recurrente se paga una vez por mes. Campo propio de la app
    /// nativa; la web no lo conoce y lo deja pasar.
    var paidFixed: Set<String> {
        get { Set((raw["paidFixed"]?.arrayValue ?? []).compactMap(\.stringValue)) }
        set { raw["paidFixed"] = .array(newValue.sorted().map { .string($0) }) }
    }

    var categoryBudgets: [String: Double] {
        get {
            (raw["categoryBudgets"]?.objectValue ?? [:]).compactMapValues(\.doubleValue)
        }
        set { raw["categoryBudgets"] = .object(newValue.mapValues { .number($0) }) }
    }

    /// Marca que pone una corrección hecha desde el servidor para que todos los
    /// dispositivos adopten la copia de la nube una vez (ver SupabaseSync.tsx).
    var forceAdoptAt: Double { raw["_forceAdoptAt"]?.doubleValue ?? 0 }

    var isEmpty: Bool { raw.isEmpty }

    /// Lo mismo que arranca la web la primera vez, sin los datos de ejemplo.
    static let empty = FinancesDocument(raw: [
        "config": .object([
            "initialBalance": .number(0), "monthlyFixedBudget": .number(1500),
            "cycleStartDate": .number(1), "monthlyIncomeGoal": .number(3000)
        ]),
        "events": .array([]), "overrides": .array([]), "realExpenses": .array([]),
        "savingsGoals": .object(["annual": .number(20000), "monthly": .number(1500)]),
        "savingsEntries": .array([]), "categoryBudgets": .object([:])
    ])
}

// MARK: - Mezcla entre dispositivos

extension FinancesDocument {
    /// Junta lo de acá con lo de la nube, parte por parte, contra `base` (lo
    /// último que los dos tuvieron igual). Un gasto borrado en un lado se va
    /// de los dos; un presupuesto cambiado acá y una meta creada allá
    /// sobreviven los dos; si los dos tocaron lo mismo, gana lo de acá.
    /// `deleted` son los gastos borrados acá que la nube aún no confirmó: no
    /// vuelven aunque falte la base.
    static func merged(base: FinancesDocument?, local: FinancesDocument, remote: FinancesDocument,
                       deleted: Set<String> = []) -> FinancesDocument {
        var out = local
        if local.raw != remote.raw,
           case .object(let junto) = JSONMerge.threeWay(base: base.map(\.keyed), local: local.keyed,
                                                        remote: remote.keyed) {
            out = FinancesDocument(raw: unkeyed(junto, order: local.raw))
        }
        if !deleted.isEmpty, out.realExpenses.contains(where: { deleted.contains($0.id) }) {
            out.realExpenses = out.realExpenses.filter { !deleted.contains($0.id) }
        }
        return out
    }

    /// Las dos listas sin `id` (ajustes por día y fijos pagados) como objetos,
    /// para que también se mezclen elemento por elemento.
    private var keyed: JSONValue {
        var r = raw
        if case .array(let items)? = r["overrides"] {
            var m: [String: JSONValue] = [:]
            for item in items { if let f = item.objectValue?["date"]?.stringValue { m[f] = item } }
            r["overrides"] = .object(m)
        }
        if case .array(let items)? = r["paidFixed"] {
            var m: [String: JSONValue] = [:]
            for item in items { if let k = item.stringValue { m[k] = .bool(true) } }
            r["paidFixed"] = .object(m)
        }
        if case .object(var config)? = r["config"], case .array(let items)? = config["receivedIncome"] {
            var m: [String: JSONValue] = [:]
            for item in items { if let k = item.stringValue { m[k] = .bool(true) } }
            config["receivedIncome"] = .object(m)
            r["config"] = .object(config)
        }
        return .object(r)
    }

    /// De vuelta a listas, en el orden que tenían acá; lo nuevo, al final.
    private static func unkeyed(_ junto: [String: JSONValue], order local: [String: JSONValue]) -> [String: JSONValue] {
        var r = junto
        if case .object(let m)? = r["overrides"] {
            let antes = (local["overrides"]?.arrayValue ?? []).compactMap { $0.objectValue?["date"]?.stringValue }
            let claves = antes.filter { m[$0] != nil } + m.keys.filter { !antes.contains($0) }.sorted()
            var vistos = Set<String>()
            r["overrides"] = .array(claves.filter { vistos.insert($0).inserted }.compactMap { m[$0] })
        }
        if case .object(let m)? = r["paidFixed"] {
            r["paidFixed"] = .array(m.keys.sorted().map { .string($0) })
        }
        if case .object(var config)? = r["config"], case .object(let m)? = config["receivedIncome"] {
            config["receivedIncome"] = m.isEmpty ? nil : .array(m.keys.sorted().map { .string($0) })
            r["config"] = .object(config)
        }
        return r
    }
}

// MARK: - Categorías (las mismas de TransactionModal.tsx)

enum FinanceCategories {
    static let income = [
        "💰 Salario", "🤝 Comisiones", "🏦 Préstamo", "📈 Inversiones", "🎁 Regalo",
        "🪙 Otros ingresos"
    ]
    static let expense = [
        "🍔 Comida", "🚕 Transporte", "🎬 Entretenimiento", "💊 Salud", "📚 Educación",
        "📦 Otros", "🏠 Alquiler", "💳 Tarjeta de crédito", "🛒 Supermercado", "💡 Servicios",
        "🔄 Suscripciones", "🐾 Mascotas", "✈️ Viajes", "💻 Tecnología",
        "🛠️ Herramienta de trabajo", "📉 Inversiones", "🧠 Inversión en mentoría"
    ]

    /// Adivina la categoría por las palabras. Una suposición razonable ahorra
    /// elegir de una lista de diecisiete cada vez; si falla, se cambia.
    static func guess(_ texto: String, income: Bool) -> String {
        let t = texto.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        let palabrasTexto = t.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        // Las claves cortas tienen que ser la palabra entera ("ara" no es
        // "para"); las largas alcanzan como comienzo ("super" en "supermercado").
        func tiene(_ claves: [String]) -> Bool {
            claves.contains { clave in
                if clave.contains(" ") { return t.contains(clave) }
                return palabrasTexto.contains { clave.count <= 4 ? $0 == clave : $0.hasPrefix(clave) }
            }
        }
        if income {
            if tiene(["comision"]) { return "🤝 Comisiones" }
            if tiene(["prestamo"]) { return "🏦 Préstamo" }
            if tiene(["inversion", "dividendo", "interes"]) { return "📈 Inversiones" }
            if tiene(["regalo"]) { return "🎁 Regalo" }
            if tiene(["sueldo", "salario", "nomina", "pago", "cliente", "factura"]) { return "💰 Salario" }
            return "🪙 Otros ingresos"
        }
        let reglas: [([String], String)] = [
            (["arriendo", "alquiler", "renta", "hipoteca"], "🏠 Alquiler"),
            (["luz", "agua", "gas", "internet", "telefono", "celular", "plan movil", "servicio"], "💡 Servicios"),
            (["netflix", "spotify", "youtube", "icloud", "chatgpt", "claude", "suscripcion", "prime", "disney", "hbo"], "🔄 Suscripciones"),
            (["tarjeta"], "💳 Tarjeta de crédito"),
            (["super", "mercado", "d1", "exito", "carulla", "jumbo", "ara"], "🛒 Supermercado"),
            (["uber", "didi", "taxi", "bus", "metro", "gasolina", "transporte", "parqueadero", "peaje"], "🚕 Transporte"),
            (["cafe", "almuerzo", "comida", "cena", "desayuno", "rappi", "restaurante", "pizza", "burger", "hamburguesa"], "🍔 Comida"),
            (["cine", "fiesta", "bar", "salida", "juego", "concierto"], "🎬 Entretenimiento"),
            (["medico", "farmacia", "drogueria", "gimnasio", "gym", "doctor", "salud"], "💊 Salud"),
            (["curso", "libro", "clase", "universidad"], "📚 Educación"),
            (["perro", "gato", "veterinario", "mascota"], "🐾 Mascotas"),
            (["vuelo", "hotel", "viaje", "airbnb"], "✈️ Viajes"),
            (["computador", "laptop", "iphone", "celular nuevo", "software"], "💻 Tecnología"),
            (["mentoria", "coach"], "🧠 Inversión en mentoría"),
        ]
        return reglas.first { tiene($0.0) }?.1 ?? "📦 Otros"
    }
}


// MARK: - Un gasto escrito de corrido

/// "12 café", "café 12", "$8.50 uber", "arriendo 1,500": un monto y unas
/// pocas palabras. Es lo que entiende la captura rápida como gasto.
enum QuickExpense {
    struct Parsed: Equatable {
        let amount: Double
        let what: String
        let category: String
        /// El día que dijiste ("ayer", "lunes", "3/12"), `nil` si es hoy.
        var date: String? = nil
        /// El banco que nombraste (id de `BankAccount`), si nombraste uno.
        var account: String? = nil
    }

    /// Lo mismo, pero además entiende cuándo ("ayer", "anteayer", "lunes",
    /// "3/12") y de qué banco ("revolut", "con bbva"), en cualquier lugar de
    /// la frase: "café 3,5 ayer revolut". Con `learned`, una descripción que
    /// ya usaste vuelve con la categoría que le diste la última vez.
    static func parse(_ texto: String, accounts: [BankAccount], today: Date = Date(),
                      learned: [String: String] = [:]) -> Parsed? {
        var tokens = texto.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return nil }
        var fecha: String?
        var banco: String?

        // El banco: el nombre más largo primero ("Revolut Business" antes que
        // "Revolut"); si no está entero, la primera palabra de uno solo.
        let normalizados = tokens.map(normalize)
        let cuentas = accounts
            .map { ($0.id, $0.name.split(whereSeparator: \.isWhitespace).map { normalize(String($0)) }) }
            .filter { !$0.1.isEmpty }
            .sorted { $0.1.count > $1.1.count }
        var quitar: Range<Int>?
        buscar: for (id, palabras) in cuentas where palabras.count <= normalizados.count {
            for i in 0...(normalizados.count - palabras.count)
            where Array(normalizados[i..<(i + palabras.count)]) == palabras {
                banco = id; quitar = i..<(i + palabras.count); break buscar
            }
        }
        if banco == nil {
            for (i, t) in normalizados.enumerated() where t.count >= 3 {
                let candidatos = cuentas.filter { $0.1.first == t }
                if candidatos.count == 1 { banco = candidatos[0].0; quitar = i..<(i + 1); break }
            }
        }
        if var r = quitar {
            if r.lowerBound > 0, prepositions.contains(normalizados[r.lowerBound - 1]) {
                r = (r.lowerBound - 1)..<r.upperBound
            }
            tokens.removeSubrange(r)
        }

        // El día: una sola vez, la primera que aparezca.
        let cal = Calendar.current
        let hoy = cal.startOfDay(for: today)
        var i = 0
        while i < tokens.count, fecha == nil {
            let t = normalize(tokens[i])
            var dia: Date?
            var largo = 1
            if t == "hoy" {
                dia = hoy
            } else if t == "ayer" {
                dia = cal.date(byAdding: .day, value: -1, to: hoy)
            } else if t == "anteayer" || t == "antier" {
                dia = cal.date(byAdding: .day, value: -2, to: hoy)
            } else if t == "antes", i + 2 < tokens.count,
                      normalize(tokens[i + 1]) == "de", normalize(tokens[i + 2]) == "ayer" {
                dia = cal.date(byAdding: .day, value: -2, to: hoy); largo = 3
            } else if let semana = weekdays[t] {
                // El último que pasó: "lunes" un lunes es el de la semana pasada.
                let hoyDia = cal.component(.weekday, from: hoy)
                var atras = (hoyDia - semana + 7) % 7
                if atras == 0 { atras = 7 }
                dia = cal.date(byAdding: .day, value: -atras, to: hoy)
            } else if let d = dayMonth(t, today: hoy, calendar: cal) {
                dia = d
            }
            if let dia {
                var desde = i
                if desde > 0, ["el", "del", "este", "pasado"].contains(normalize(tokens[desde - 1])) { desde -= 1 }
                tokens.removeSubrange(desde..<(i + largo))
                fecha = cal.isDate(dia, inSameDayAs: hoy) ? nil : HabitDay.key(dia)
                // "hoy" no cambia nada, pero se quita igual de la descripción.
                if fecha == nil { break }
            } else {
                i += 1
            }
        }

        guard let base = parse(tokens.joined(separator: " ")) else { return nil }
        let categoria = learned[normalize(base.what)] ?? base.category
        return Parsed(amount: base.amount, what: base.what, category: categoria,
                      date: fecha, account: banco)
    }

    /// Lo que se ignora delante del banco: "con revolut", "desde bbva".
    private static let prepositions: Set<String> = ["con", "en", "desde", "de", "por", "via"]

    private static let weekdays: [String: Int] = [
        "domingo": 1, "lunes": 2, "martes": 3, "miercoles": 4, "jueves": 5, "viernes": 6, "sabado": 7
    ]

    /// "3/12", "3-12", "3/12/26", "03/12/2026": día y mes, como se escribe
    /// en español. Sin año, uno que todavía no llegó es del año pasado.
    private static func dayMonth(_ t: String, today: Date, calendar cal: Calendar) -> Date? {
        let partes = t.split(whereSeparator: { $0 == "/" || $0 == "-" }).map(String.init)
        guard (2...3).contains(partes.count), partes.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
              let d = Int(partes[0]), let m = Int(partes[1]), (1...31).contains(d), (1...12).contains(m)
        else { return nil }
        var y = cal.component(.year, from: today)
        if partes.count == 3, let a = Int(partes[2]) { y = a < 100 ? 2000 + a : a }
        guard var fecha = cal.date(from: DateComponents(year: y, month: m, day: d)),
              cal.component(.day, from: fecha) == d
        else { return nil }
        if partes.count == 2, fecha > today, let antes = cal.date(byAdding: .year, value: -1, to: fecha) {
            fecha = antes
        }
        return fecha
    }

    /// Para comparar palabras: sin mayúsculas, tildes ni signos alrededor.
    static func normalize(_ s: String) -> String {
        s.lowercased()
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "es"))
            .trimmingCharacters(in: .punctuationCharacters.subtracting(CharacterSet(charactersIn: "/-")))
            .trimmingCharacters(in: .whitespaces)
    }

    /// La categoría que le diste la última vez a cada descripción, para no
    /// tener que corregirla de nuevo. "📦 Otros" no se aprende: es no elegir.
    static func learnedCategories(_ gastos: [DailyRealExpense]) -> [String: String] {
        var mapa: [String: String] = [:]
        for g in gastos.sorted(by: { $0.date < $1.date }) {
            guard let nota = g.note, !g.category.isEmpty, g.category != "📦 Otros" else { continue }
            // "Club House · ARS 69.833,33": lo de después del punto es la moneda original.
            let que = normalize(nota.components(separatedBy: " · ")[0])
            if !que.isEmpty { mapa[que] = g.category }
        }
        return mapa
    }

    private static let numero = #"(\d{1,3}(?:[.,]\d{3})+(?:[.,]\d{1,2})?|\d+(?:[.,]\d{1,2})?)"#
    /// La moneda puede ir pegada adelante ("€5", "$8.50") o atrás, como
    /// símbolo o como palabra ("5€", "5 eur", "12 euros"). Antes sólo se
    /// entendía el "$": con la moneda en euros, "5€ café" se guardaba como
    /// una nota del diario.
    private static let antes = #"(?:(?:US|R)?\$|€|£|¥)?\s*"#
    private static let despues = #"(?:\s*(?:(?:US|R)?\$|€|£|¥)|\s+(?:eur|euros?|usd|d[oó]lar(?:es)?|pesos?|cop|mxn|gbp|brl|libras?)(?![\p{L}\d]))?"#
    private static let monto = antes + numero + despues

    static func parse(_ texto: String) -> Parsed? {
        let t = texto.trimmingCharacters(in: .whitespaces)
        let patrones = ["^" + monto + #"\s+(.+)$"#, #"^(.+?)\s+"# + monto + "$"]
        for (i, patron) in patrones.enumerated() {
            guard let re = try? NSRegularExpression(pattern: patron, options: [.caseInsensitive]),
                  let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
                  let r1 = Range(m.range(at: 1), in: t), let r2 = Range(m.range(at: 2), in: t)
            else { continue }
            let (montoTexto, que) = i == 0 ? (String(t[r1]), String(t[r2])) : (String(t[r2]), String(t[r1]))
            // Más palabras ya es una frase, no un gasto. Con el monto al final
            // se pide menos: "hoy me siento cansado 3" no es un gasto.
            guard que.split(separator: " ").count <= (i == 0 ? 5 : 3),
                  que.rangeOfCharacter(from: .decimalDigits) == nil,
                  let valor = number(montoTexto), valor > 0
            else { continue }
            return Parsed(amount: valor, what: que,
                          category: FinanceCategories.guess(que, income: false))
        }
        return nil
    }

    /// Cómo se muestra el monto en la vista previa, sin saber la moneda.
    static func format(_ n: Double, symbol: String) -> String {
        n.truncatingRemainder(dividingBy: 1) == 0 ? "\(symbol)\(Int(n))" : symbol + String(format: "%.2f", n)
    }

    /// "1,500" y "1.500" son mil quinientos; "8,50" y "8.50", ocho y medio.
    static func number(_ s: String) -> Double? {
        var t = s.replacingOccurrences(of: "$", with: "").replacingOccurrences(of: " ", with: "")
        if let ultimo = t.lastIndex(where: { $0 == "," || $0 == "." }) {
            let decimales = t.distance(from: ultimo, to: t.endIndex) - 1
            if decimales == 3 {
                t.removeAll { $0 == "," || $0 == "." }
            } else {
                let entero = t[..<ultimo].filter { $0.isNumber }
                t = entero + "." + t[t.index(after: ultimo)...]
            }
        }
        return Double(t)
    }
}
