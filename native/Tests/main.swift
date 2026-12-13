import Foundation

// Comprobaciones de la lógica pura: porcentaje y racha, gasto rápido, día del
// Diario y finanzas antes del inicio. Se corre con ./run.sh; no toca tus datos
// (cada store escribe en una carpeta temporal).

var fallos = 0
var hechas = 0
func check(_ condicion: @autoclosure () -> Bool, _ que: String, line: Int = #line) {
    hechas += 1
    if !condicion() { fallos += 1; print("  ✗ \(que)  (línea \(line))") }
}
func seccion(_ nombre: String) { print("· \(nombre)") }

let tmp = FileManager.default.temporaryDirectory
    .appendingPathComponent("congruence-tests-\(UUID().uuidString)", isDirectory: true)
try! FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmp) }

func habit(_ id: String, weekly: Int? = nil, since: String? = nil, archived: Bool? = nil) -> Habit {
    var h = Habit(id: id, title: id, subtitle: nil, type: .boolean, goal: 1, unit: nil,
                  color: "#fff", icon: nil, identityAxis: nil, logs: [:], isDemo: false, archived: archived)
    h.weeklyTarget = weekly
    h.since = since
    return h
}
func store(_ habits: [Habit]) -> HabitStore {
    let url = tmp.appendingPathComponent(UUID().uuidString + ".json")
    try! JSONEncoder().encode(HabitsDocument(habits: habits)).write(to: url)
    return HabitStore(fileURL: url)
}
func day(_ s: String) -> Date { HabitDay.formatter.date(from: s)! }

// MARK: Porcentaje y racha
seccion("Porcentaje del día")
do {
    let s = store([habit("a"), habit("b")])
    check(s.congruence(on: "2026-12-01") == 0, "sin marcas es 0")
    s.toggle("a", on: "2026-12-01")
    check(s.congruence(on: "2026-12-01") == 50, "uno de dos es 50")
    s.toggle("b", on: "2026-12-01")
    check(s.congruence(on: "2026-12-01") == 100, "dos de dos es 100")
    s.markSkip("a", on: "2026-12-02", status: .rest)
    s.markSkip("b", on: "2026-12-02", status: .rest)
    check(s.congruence(on: "2026-12-02") == -1, "día en pausa es -1")
}

seccion("Archivados")
do {
    let s = store([habit("a"), habit("viejo", archived: true)])
    s.toggle("a", on: "2026-12-01")
    check(s.congruence(on: "2026-12-01") == 100, "un archivado no baja el porcentaje")
    check(s.habits.map(\.id) == ["a"], "los archivados no se listan")
    check(s.archivedHabits.map(\.id) == ["viejo"], "los archivados se pueden recuperar")
    check(s.document.habits.count == 2, "el archivado sigue en el documento")
    check(s.streak(endingOn: day("2026-12-01")) == 1, "la racha lo ignora")
}

seccion("Fecha de creación")
do {
    let s = store([habit("a"), habit("nuevo", since: "2026-12-03")])
    s.toggle("a", on: "2026-12-01")
    check(s.congruence(on: "2026-12-01") == 100, "un día anterior al hábito no lo pide")
    s.toggle("a", on: "2026-12-03")
    check(s.congruence(on: "2026-12-03") == 50, "desde su día sí cuenta")
    s.toggle("nuevo", on: "2026-12-02")
    s.toggle("a", on: "2026-12-02")
    check(s.congruence(on: "2026-12-02") == 100, "una marca puesta hacia atrás cuenta")
    let sin = store([habit("a"), habit("b")])
    sin.toggle("a", on: "2026-12-01")
    check(sin.congruence(on: "2026-12-01") == 50, "sin fecha de creación, como siempre")
    let t = store([])
    t.add(habit("x"))
    check(t.habits.first?.since == HabitDay.key(HabitDay.current()), "un hábito nuevo nace hoy")
    var editado = t.habits[0]; editado.title = "otro"
    t.update(editado)
    check(t.habits.first?.since == HabitDay.key(HabitDay.current()), "editar conserva la fecha")
}

seccion("Día que no pedía nada")
do {
    // Semana del lunes 30 nov al domingo 6 dic de 2026.
    let s = store([habit("gym", weekly: 2)])
    s.toggle("gym", on: "2026-11-30")
    s.toggle("gym", on: "2026-12-01")
    check(s.congruence(on: "2026-12-02") == -1, "mínimo semanal cubierto y sin marcas: no aplica")
    check(s.streak(endingOn: day("2026-12-04")) == 5, "esos días no cortan la racha")
    check(s.congruence(on: "2026-12-07") == 0, "la semana siguiente vuelve a pedirse")
    let m = store([habit("gym", weekly: 2), habit("leer")])
    m.toggle("gym", on: "2026-11-30"); m.toggle("gym", on: "2026-12-01")
    check(m.congruence(on: "2026-12-02") == 0, "con un hábito diario pendiente sigue siendo 0")
    let v = store([habit("nuevo", since: "2026-12-10")])
    check(v.congruence(on: "2026-12-01") == 0, "antes de existir no es un día en pausa")
    check(v.streak(endingOn: day("2026-12-09")) == 0, "ni inventa racha hacia atrás")
}

seccion("Avisos de cambio de marcas")
do {
    let s = store([habit("a")])
    var avisos = 0
    s.onMarksChange = { avisos += 1 }
    s.toggle("a", on: "2026-12-01")
    check(avisos == 1, "marcar avisa (para quitar el recordatorio)")
    s.adoptRemote(s.document)
    check(avisos == 2, "lo que llega de la nube también")
}

// MARK: Diario
seccion("Diario de madrugada")
do {
    let cal = Calendar.current
    func nota(_ y: Int, _ m: Int, _ d: Int, _ h: Int) -> DiaryNote {
        var n = DiaryNote(title: "t", content: String(repeating: "palabra ", count: 6))
        let f = cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: 30))!
        n.raw["createdAt"] = .number(f.timeIntervalSince1970 * 1000)
        return n
    }
    check(nota(2026, 12, 2, 1).day == "2026-12-01", "la una de la madrugada es todavía ayer")
    check(nota(2026, 12, 2, 4).day == "2026-12-01", "las cuatro también")
    check(nota(2026, 12, 2, 5).day == "2026-12-02", "a las cinco ya es el día nuevo")
    check(nota(2026, 12, 2, 12).day == "2026-12-02", "una nota de mediodía no se mueve")
    check(nota(2026, 12, 2, 23).day == "2026-12-02", "ni una de la noche")

    let ts = DiaryStore(fileURL: tmp.appendingPathComponent("tasks-\(UUID().uuidString).json"))
    var doc = ts.document
    doc.notes = [nota(2026, 12, 2, 1), nota(2026, 12, 2, 13)]
    ts.adoptRemote(doc)
    check(ts.diaryDays() == ["2026-12-01", "2026-12-02"], "cada nota marca su día de hábitos")
    check(ts.notes(on: day("2026-12-01")).count == 1, "la de madrugada aparece en el día anterior")
    check(ts.notes(on: day("2026-12-02")).count == 1, "y no en el siguiente")
    check(ts.daysWithNotes().map { HabitDay.key($0) } == ["2026-12-02", "2026-12-01"], "días con notas, por día de hábitos")
}

seccion("Empezar de cero y el Diario")
do {
    var d = habit("diario")
    d.setDiary(true, since: "2026-11-01")
    let s = store([d])
    s.diaryDays = { ["2026-11-10", "2026-11-11"] }
    s.syncDiary()
    check(s.habits[0].logs.count == 2, "las notas marcan el hábito")
    s.startOver(removingHabits: false)
    s.syncDiary()
    check(s.habits[0].logs.isEmpty, "tras empezar de cero, las notas viejas no vuelven a marcar")
    check(s.habits[0].diarySince == HabitDay.key(HabitDay.current()), "el Diario cuenta desde hoy")
}

// MARK: Gasto rápido
seccion("Gasto rápido")
do {
    func p(_ t: String) -> (Double, String)? { QuickExpense.parse(t).map { ($0.amount, $0.what) } }
    func es(_ t: String, _ monto: Double, _ que: String, line: Int = #line) {
        let r = p(t)
        check(r?.0 == monto && r?.1 == que, "\"\(t)\" → \(monto) \(que) (salió \(String(describing: r)))", line: line)
    }
    es("12 café", 12, "café")
    es("café 12", 12, "café")
    es("$8.50 uber", 8.5, "uber")
    es("arriendo 1,500", 1500, "arriendo")
    es("5€ café", 5, "café")
    es("€5 café", 5, "café")
    es("5 € café", 5, "café")
    es("5 eur café", 5, "café")
    es("12,50 euros almuerzo", 12.5, "almuerzo")
    es("café 5€", 5, "café")
    es("café €5", 5, "café")
    es("café 5 eur", 5, "café")
    es("£3 té", 3, "té")
    es("R$20 açaí", 20, "açaí")
    es("5 europa viaje", 5, "europa viaje")
    check(p("hoy me siento cansado 3") == nil, "una frase no es un gasto")
    check(p("me fue bien en la reunión") == nil, "sin monto no es un gasto")
    check(p("5€") == nil, "un monto solo no alcanza")
}

seccion("Gasto rápido con día y banco")
do {
    // Viernes 11 de diciembre de 2026.
    let hoy = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 12))!
    let bancos = [BankAccount(id: "rb", name: "Revolut Business", balance: 0),
                  BankAccount(id: "r", name: "Revolut", balance: 0),
                  BankAccount(id: "b", name: "BBVA", balance: 0)]
    func q(_ t: String, aprendido: [String: String] = [:]) -> QuickExpense.Parsed? {
        QuickExpense.parse(t, accounts: bancos, today: hoy, learned: aprendido)
    }
    let a = q("café 3,5 ayer revolut")
    check(a?.amount == 3.5 && a?.what == "café" && a?.date == "2026-12-10" && a?.account == "r",
          "café 3,5 ayer revolut (salió \(String(describing: a)))")
    let b = q("12 almuerzo anteayer con bbva")
    check(b?.what == "almuerzo" && b?.date == "2026-12-09" && b?.account == "b", "anteayer con bbva")
    let c = q("uber 8 revolut business")
    check(c?.account == "rb" && c?.date == nil && c?.what == "uber", "el nombre más largo gana")
    let d = q("cena 30 el lunes")
    check(d?.date == "2026-12-07" && d?.what == "cena", "lunes es el último lunes")
    let e = q("cine 9 viernes")
    check(e?.date == "2026-12-04", "el mismo día de la semana es el de la semana pasada")
    let f = q("libro 15 3/12")
    check(f?.date == "2026-12-03" && f?.what == "libro", "día/mes")
    let g = q("hotel 80 28/12")
    check(g?.date == "2025-12-28", "un día/mes que no llegó es del año pasado")
    let h = q("café 3 hoy")
    check(h?.date == nil && h?.what == "café", "hoy es hoy")
    let i = q("café 3 antes de ayer")
    check(i?.date == "2026-12-09" && i?.what == "café", "antes de ayer")
    let j = q("club house 40", aprendido: ["club house": "🍔 Comida"])
    check(j?.category == "🍔 Comida", "una descripción conocida trae su categoría")
    check(q("ayer me fue bien en la reunión") == nil, "una frase con día no es un gasto")
    check(q("12 café")?.account == nil, "sin banco no inventa uno")
    let solo = [BankAccount(id: "rb", name: "Revolut Business", balance: 0)]
    let k = QuickExpense.parse("taxi 7 revolut", accounts: solo, today: hoy)
    check(k?.account == "rb" && k?.what == "taxi", "la primera palabra alcanza si es de un solo banco")

    let gastos = [DailyRealExpense(date: "2026-12-01", amount: 50, category: "🍔 Comida", note: "Club House · ARS 69.833,33"),
                  DailyRealExpense(date: "2026-12-02", amount: 5, category: "📦 Otros", note: "club house")]
    check(QuickExpense.learnedCategories(gastos)["club house"] == "🍔 Comida", "Otros no se aprende y la moneda original se ignora")
}

// MARK: Finanzas
seccion("Finanzas antes del inicio")
do {
    var doc = FinancesDocument(raw: [:])
    var cfg = doc.config
    cfg.raw["cycleStartYearMonth"] = .string("2026-12")
    cfg.raw["initialBalance"] = .number(1000)
    cfg.raw["monthlyBudget"] = .number(300)
    doc.raw["config"] = .object(cfg.raw)
    doc.raw["events"] = .array([.object([
        "id": .string("e1"), "date": .string("2026-10-05"), "type": .string("expense"),
        "amount": .number(500), "category": .string("Alquiler"), "isRecurring": .bool(true),
    ])])
    let hoy = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 12))!
    let meses = FinanceEngine.months(from: 2026, 11, horizon: 2, doc: doc, today: hoy)
    check(meses.count == 2, "dos meses")
    if meses.count == 2 {
        check(meses[0].beforeStart, "noviembre es anterior al inicio")
        let nov = FinanceEngine.stats(for: meses[0], doc: doc, today: "2026-11-30")
        check(nov.expenses == 0 && nov.income == 0 && nov.spent == 0 && nov.categories.isEmpty,
              "un mes anterior al inicio no suma fijos ni ingresos")
        check(!meses[1].beforeStart, "diciembre ya cuenta")
        let dic = FinanceEngine.stats(for: meses[1], doc: doc, today: "2026-11-30")
        check(dic.expenses >= 500, "en diciembre el fijo sí cuenta")
    }
}

// MARK: Reloj del día
seccion("Cambio de día")
do {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = .current
    func t(_ h: Int, _ m: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: h, minute: m))! }
    func hm(_ d: Date) -> String { let c = cal.dateComponents([.day, .hour, .minute], from: d); return "\(c.day!)-\(c.hour!):\(c.minute!)" }
    check(hm(DayClock.nextBoundary(after: t(23, 10), calendar: cal)) == "2-0:0", "de noche, el próximo corte es la medianoche")
    check(hm(DayClock.nextBoundary(after: t(1, 0), calendar: cal)) == "1-5:0", "de madrugada, las cinco")
    check(hm(DayClock.nextBoundary(after: t(9, 0), calendar: cal)) == "2-0:0", "de día, la medianoche")
    check(HabitDay.key(HabitDay.current(t(4, 59))) == "2026-11-30", "antes de las cinco sigue el día anterior")
    check(HabitDay.key(HabitDay.current(t(5, 0))) == "2026-12-01", "a las cinco empieza el día")
}

// MARK: Archivar, reordenar y deshacer
seccion("Archivar y restaurar")
do {
    let s = store([habit("a"), habit("b"), habit("c")])
    s.toggle("b", on: "2026-12-01")
    s.setArchived(true, for: "b")
    check(s.habits.map(\.id) == ["a", "c"], "archivar lo saca de la lista")
    check(s.archivedHabits.first?.logs["2026-12-01"]?.completed == true, "archivado conserva su historial")
    check(s.congruence(on: "2026-12-01") == 0, "su marca deja de contar en el día")
    s.move("a", by: 1)
    check(s.habits.map(\.id) == ["c", "a"], "bajar salta al archivado del medio")
    s.move("a", by: -1)
    check(s.habits.map(\.id) == ["a", "c"], "subir también")
    s.move("a", by: -1)
    check(s.habits.map(\.id) == ["a", "c"], "el primero no sube más")
    s.setArchived(false, for: "b")
    check(s.habits.count == 3, "restaurar lo devuelve")
    check(s.congruence(on: "2026-12-01") == 33, "y su marca vuelve a contar")
}

seccion("Deshacer")
do {
    let um = UndoManager()
    um.groupsByEvent = false
    UndoCenter.shared.manager = um
    defer { UndoCenter.shared.manager = nil }

    let s = store([habit("a"), habit("b")])
    s.toggle("a", on: "2026-12-01")
    check(s.congruence(on: "2026-12-01") == 50, "marcado")
    um.undo()
    check(s.congruence(on: "2026-12-01") == 0, "deshacer quita la marca y el porcentaje se recalcula")
    um.redo()
    check(s.congruence(on: "2026-12-01") == 50, "rehacer la vuelve a poner")
    s.remove("b")
    check(s.habits.count == 1, "borrado")
    um.undo()
    check(s.habits.map(\.id) == ["a", "b"], "deshacer devuelve el hábito en su lugar")
    s.setArchived(true, for: "a")
    um.undo()
    check(s.habits.count == 2 && s.archivedHabits.isEmpty, "deshacer un archivado")

    var subidas = 0
    s.onLocalChange = { subidas += 1 }
    s.toggle("b", on: "2026-12-02")
    um.undo()
    check(subidas == 2, "deshacer también queda pendiente de subir")

    // Lo que llega de la nube descarta lo anotado para ese documento.
    s.toggle("a", on: "2026-12-03")
    var remoto = s.document
    remoto.habits.removeLast()
    s.adoptRemote(remoto)
    check(!um.canUndo, "una versión nueva de la nube vacía el deshacer")

    let url = tmp.appendingPathComponent(UUID().uuidString + ".json")
    let t = DiaryStore(fileURL: url)
    t.addNote(title: "n", content: "una nota larga para el diario de hoy")
    let nota = t.document.notes[0].id
    t.removeNote(nota)
    um.undo()
    check(t.document.notes.count == 1, "deshacer devuelve la nota")

    // La app ya no muestra tareas, pero las que haya en el documento (de la
    // web o de antes) viajan intactas: escribir una nota no las borra.
    let viejo = tmp.appendingPathComponent(UUID().uuidString + ".json")
    try? Data(##"{"tasks":[{"id":"a","text":"vieja","completed":false}],"groups":[{"id":"g","name":"G","color":"#fff"}],"notes":[],"soundEnabled":true}"##.utf8).write(to: viejo)
    let v = DiaryStore(fileURL: viejo)
    v.addNote(title: "n", content: "otra nota larga para el diario de hoy")
    check(v.document.raw["tasks"]?.arrayValue?.count == 1, "las tareas guardadas no se pierden al escribir")
    check(v.document.raw["groups"]?.arrayValue?.count == 1, "ni sus grupos")
    check(v.document.notes.count == 1, "y la nota queda")

    // El tope: no se guardan más de treinta pasos.
    for _ in 0..<40 { s.toggle("a", on: "2026-12-05") }
    var pasos = 0
    while um.canUndo && pasos < 100 { um.undo(); pasos += 1 }
    check(pasos <= UndoCenter.limit, "no más de \(UndoCenter.limit) pasos guardados")
}

// MARK: - WHOOP

do {
    let json: JSONValue = .object(["updatedAt": .string("2026-12-03T15:42:42.050Z"), "days": .object([
        "2026-12-01": .object(["recovery": .number(43), "sleepHours": .number(6.4), "strain": .number(14.6),
                               "bedtime": .string("2026-12-01T02:19:40.490Z"), "wake": .string("2026-12-01T09:39:41.070Z"),
                               "workouts": .array([.object(["sport": .string("running"), "minutes": .number(42), "strain": .number(9.1)])])]),
        "2026-12-02": .object(["recovery": .number(38), "sleepHours": .number(7.2), "strain": .number(11.7),
                               "bedtime": .string("2026-12-02T02:58:13.050Z")]),
        "2026-12-03": .object(["recovery": .number(57), "sleepHours": .number(6.3)]),
    ])])
    let dias = WhoopDay.days(in: json)
    check(dias.count == 3 && dias["2026-12-01"]?.recovery == 43 && dias["2026-12-01"]?.workouts.first?.minutes == 42, "los días de WHOOP se leen")
    check(dias["2026-12-01"]?.bedtime != nil && dias["2026-12-03"]?.bedtime == nil, "las fechas con milisegundos se entienden")
    check(WhoopDay.days(in: nil).isEmpty && WhoopDay.days(in: .string("x")).isEmpty, "sin datos no se rompe")

    let salta = TimeZone(identifier: "America/Argentina/Salta")!
    check(WhoopRule.sleep(hours: 7).met(dias["2026-12-02"]!) == true, "dormir 7,2 h cumple 7")
    check(WhoopRule.sleep(hours: 7).met(dias["2026-12-01"]!) == false, "dormir 6,4 h no cumple 7")
    check(WhoopRule.sleep(hours: 7).met(WhoopDay()) == nil, "sin dato de sueño no se decide")
    // 02:19 UTC son las 23:19 en Salta; 02:58 UTC, las 23:58.
    check(WhoopRule.bedtime(minutes: 23 * 60 + 30).met(dias["2026-12-01"]!, timeZone: salta) == true, "acostarse 23:19 cumple antes de 23:30")
    check(WhoopRule.bedtime(minutes: 23 * 60 + 30).met(dias["2026-12-02"]!, timeZone: salta) == false, "acostarse 23:58 no cumple 23:30")
    check(WhoopRule.bedtime(minutes: 30).met(dias["2026-12-02"]!, timeZone: salta) == true, "un límite de madrugada (00:30) deja pasar las 23:58")
    check(WhoopRule.bedtime(minutes: 23 * 60).met(dias["2026-12-01"]!, timeZone: TimeZone(identifier: "UTC")!) == false, "acostarse a las 02:19 no cumple antes de 23:00")
    check(WhoopRule.workout.met(dias["2026-12-01"]!) == true, "día con entrenamiento")
    check(WhoopRule.workout.met(dias["2026-12-02"]!) == false, "día puntuado sin entrenamiento")
    check(WhoopRule.workout.met(dias["2026-12-03"]!) == nil, "día en curso sin esfuerzo: todavía no se sabe")
    check(WhoopRule.minutes(from: "23:30") == 1410 && WhoopRule.minutes(from: "7") == 420 && WhoopRule.minutes(from: "25:00") == nil, "leer una hora escrita")

    // Hábitos que se marcan solos.
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("cg-whoop-\(UUID().uuidString).json")
    let s = HabitStore(fileURL: url)
    var sueno = Habit(id: "s", title: "DORMIR", subtitle: nil, type: .boolean, goal: 1, unit: nil, color: "#fff", icon: "😴",
                      identityAxis: .physical, logs: [:], isDemo: false)
    sueno.setWhoop(.sleep(hours: 7), since: "2026-12-02")
    check(sueno.whoopRule == .sleep(hours: 7) && sueno.whoopSince == "2026-12-02", "la regla se guarda en el hábito")
    s.add(sueno)
    var actual = dias
    s.whoopDays = { actual }
    s.syncWhoop()
    func marca(_ d: String) -> HabitLog? { s.document.habits.first { $0.id == "s" }?.logs[d] }
    check(marca("2026-12-02")?.completed == true && marca("2026-12-02")?.extras["auto"]?.stringValue == "whoop", "el día que dormiste 7 h queda marcado solo")
    check(marca("2026-12-03") == nil, "el que no, no")
    check(marca("2026-12-01") == nil, "y lo anterior al día en que creaste el hábito no fabrica historial")
    // El dato cambia: WHOOP corrige el sueño.
    actual["2026-12-02"]?.sleepHours = 6.8
    s.syncWhoop()
    check(marca("2026-12-02") == nil, "si el dato deja de cumplir, la marca automática se va")
    // Una marca a mano no se toca.
    s.toggle("s", on: "2026-12-03")
    actual["2026-12-03"]?.sleepHours = 5
    s.syncWhoop()
    check(marca("2026-12-03")?.completed == true, "lo marcado a mano se respeta aunque WHOOP diga que no")
    // Editar no pierde la regla ni mueve el día de inicio.
    var editado = s.document.habits.first { $0.id == "s" }!
    editado.setWhoop(.sleep(hours: 6), since: "2026-12-09")
    s.update(editado)
    let tras = s.document.habits.first { $0.id == "s" }!
    check(tras.whoopRule == .sleep(hours: 6) && tras.whoopSince == "2026-12-02", "editar cambia la regla y conserva desde cuándo cuenta")
    check(marca("2026-12-02")?.completed == true, "con el mínimo en 6 h, el día de 6,8 h vuelve a contar")
    editado.setWhoop(nil, since: "x")
    s.update(editado)
    check(s.document.habits.first { $0.id == "s" }?.isWhoop == false, "quitar WHOOP lo deja como hábito normal")
}

// La lectura del día para la tarjeta de Hoy.
do {
    var dias: [String: WhoopDay] = [:]
    for n in 1...10 {
        var d = WhoopDay(); d.sleepHours = 6.5; d.recovery = 50
        dias[String(format: "2026-11-%02d", n)] = d
    }
    var hoy = WhoopDay(); hoy.sleepHours = 6.3; hoy.recovery = 56.6; hoy.hrv = 47.8
    dias["2026-11-11"] = hoy
    let l = WhoopReading(day: "2026-11-11", in: dias)
    check(l?.recovery == 57 && l?.hrv == 48 && l?.zone == .yellow, "la lectura redondea y pone la zona")
    check(l?.phrase == "Dormiste 10 min menos que tu media. Día normal: haz lo tuyo.", "la frase compara con la media: \(l?.phrase ?? "nil")")
    check(WhoopReading.hours(6.3) == "6,3 h" && WhoopReading.span(minutes: 70) == "1 h 10 min", "horas y minutos se escriben bien")

    var rojo = WhoopDay(); rojo.sleepHours = 8; rojo.recovery = 20
    dias["2026-11-12"] = rojo
    let r = WhoopReading(day: "2026-11-12", in: dias)
    check(r?.zone == .red && r?.phrase.hasPrefix("Dormiste 1 h 30 min más que tu media.") == true, "más sueño y zona roja: \(r?.phrase ?? "nil")")

    check(WhoopReading(day: "2026-11-20", in: dias) == nil, "sin dato del día no hay lectura")
    var solo = WhoopDay(); solo.workouts = [WhoopWorkout(sport: "x", minutes: 30, strain: nil)]
    check(WhoopReading(day: "a", in: ["a": solo]) == nil, "un día con solo entrenamiento tampoco")
    var pocos = WhoopDay(); pocos.sleepHours = 7; pocos.recovery = 80
    let p = WhoopReading(day: "2026-11-03", in: ["2026-11-01": pocos, "2026-11-02": pocos, "2026-11-03": pocos])
    check(p?.phrase == "El cuerpo está para empujar.", "con pocas noches no se compara con la media")
}

// MARK: - Cuerpo

do {
    check(BodyEngine.shift("2026-12-01", by: -1) == "2026-11-30" && BodyEngine.weekday("2026-12-03") == 4, "fechas: restar un día y jueves = 4")
    let utc = TimeZone(identifier: "UTC")!
    func hora(_ key: String, _ h: Int, _ m: Int = 0) -> Date { BodyEngine.date(key)!.addingTimeInterval(Double(h * 3600 + m * 60)) }

    // 40 días: los pares, acostado a las 23:00, 7 h, recuperación 70 y entrenamiento;
    // los impares, a la 01:00, 5 h, recuperación 40 y descanso.
    var dias: [String: WhoopDay] = [:]
    let hoy = "2026-12-10"
    for n in 0..<40 {
        let k = BodyEngine.shift(hoy, by: -n)
        var d = WhoopDay()
        let bueno = n % 2 == 0
        d.recovery = bueno ? 70 : 40
        d.sleepHours = bueno ? 7 : 5
        d.hrv = 50; d.rhr = 60; d.strain = 10
        d.bedtime = bueno ? hora(BodyEngine.shift(k, by: -1), 23) : hora(k, 1)
        d.wake = hora(k, 7, 30)
        if bueno { d.workouts = [WhoopWorkout(sport: "weightlifting_msk", minutes: 60, strain: 9)] }
        dias[k] = d
    }
    let e = BodyEngine(days: dias, today: hoy, timeZone: utc)

    check(e.keys(last: 3) == ["2026-12-08", "2026-12-09", "2026-12-10"], "los últimos tres días, en orden")
    let t = e.trend(.recovery, last: 10)
    check(t.mean == 55 && t.previous == 55 && t.delta == 0 && t.count == 10, "la tendencia compara con el periodo anterior")
    check(BodyEngine(days: dias, today: BodyEngine.shift(hoy, by: -35), timeZone: utc).trend(.sleep, last: 30).previous == nil, "sin periodo anterior no hay comparación")
    check(e.series(.sleep, last: 2).map(\.value) == [5, 7], "la serie de sueño")

    let s = e.sleep(last: 30, goal: 6)
    check(s.mean == 6 && s.nightsOnGoal == 15 && s.nightsCounted == 30, "media de sueño y noches en objetivo")
    check(s.bedtime == 0 && s.wake == 450 && s.regularity == 60, "hora media de acostarte 00:00, despertar 07:30, dispersión 60 min: \(String(describing: s.bedtime)) \(String(describing: s.regularity))")
    check(s.debt == 3, "deuda de la semana: tres noches de 5 h frente a 6 = 3 h (\(String(describing: s.debt)))")

    let semanas = e.workoutWeeks(2)
    check(semanas.count == 2 && semanas[1].start == "2026-12-07" && semanas[1].sessions == 2 && semanas[0].sessions == 4 && semanas[0].minutes == 240, "entrenamientos por semana: \(semanas)")
    check(e.recentWorkouts(limit: 3).map(\.key) == ["2026-12-10", "2026-12-08", "2026-12-06"], "las últimas sesiones")
    check(e.sports(last: 30).first?.sessions == 15 && BodyEngine.sportName("weightlifting_msk") == "Pesas" && BodyEngine.sportName("1") == "Entrenamiento", "por deporte y con nombre legible")

    var np = Habit(id: "np", title: "NP", subtitle: nil, type: .boolean, goal: 1, unit: nil, color: "#fff", icon: "x", identityAxis: nil, logs: [:], isDemo: false)
    for n in 0..<40 where n % 2 == 1 {   // hecho los días impares: al día siguiente (par) la recuperación es 70
        let k = BodyEngine.shift(hoy, by: -n); np.logs[k] = HabitLog(date: k, completed: true)
    }
    let cruces = e.insights(habits: [np], sleepGoal: 6)
    var por: [String: BodyEngine.Insight] = [:]
    for c in cruces { por[c.id] = c }
    check(por["bedtime"]?.yes == 70 && por["bedtime"]?.no == 40 && por["bedtime"]?.yesDays == 20, "acostarte antes: 70 frente a 40")
    check(por["sleep"]?.yes == 70 && por["sleep"]?.no == 40, "dormir el objetivo")
    check(por["workout"]?.yes == 40 && por["workout"]?.no == 70, "el día después de entrenar")
    check(por["habit-np"]?.yes == 70 && por["habit-np"]?.no == 40 && por["habit-np"]?.title == "El día después de NP", "el cruce con un hábito")

    let pocos = BodyEngine(days: dias.filter { $0.key >= "2026-11-25" }, today: hoy, timeZone: utc)
    check(pocos.insights(habits: [np], sleepGoal: 6).isEmpty, "con menos de diez días de cada lado, calla")
    check(BodyEngine(days: [:], today: hoy).sleep(last: 30, goal: 6).mean == nil && BodyEngine(days: [:], today: hoy).insights().isEmpty, "sin datos no inventa nada")
}

do {
    var paseo = WhoopDay(); paseo.strain = 6; paseo.workouts = [WhoopWorkout(sport: "walking", minutes: 30, strain: 4)]
    check(WhoopRule.workout.met(paseo) == false, "una caminata no marca ENTRENAR")
    paseo.workouts.append(WhoopWorkout(sport: "running", minutes: 20, strain: 9))
    check(WhoopRule.workout.met(paseo) == true, "caminata y carrera: sí")
}

// MARK: - Cuerpo, lo anotado a mano

do {
    var a = BodyDocument()
    a.setWeight(80, on: "2026-12-01", at: 100)
    a.setWeight(79, on: "2026-12-03", at: 100)
    a.setFood(.init(protein: 140, note: " bien "), on: "2026-12-03", at: 100)
    a.setMeasures(["cintura": 84, "inventada": 1], on: "2026-12-01", at: 100)
    a.setGoal("weight", 75, at: 100)
    check(a.weights.map(\.kg) == [80, 79] && a.weightGoal == 75, "los pesos salen en orden y el objetivo se guarda")
    check(a.food(on: "2026-12-03") == .init(protein: 140, note: "bien") && a.food(on: "2026-12-02").isEmpty, "la comida del día, con la nota limpia")
    check(a.measures.first?.values == ["cintura": 84], "solo las medidas conocidas")
    check(a.smoothedWeight(on: "2026-12-03") == 79.5 && a.smoothedWeight(on: "2026-11-01") == nil, "la media de siete días")

    // Otro dispositivo: corrige el peso del día 3 más tarde, borra el del día 1 antes y suma un día nuevo.
    var b = BodyDocument()
    b.setWeight(78.5, on: "2026-12-03", at: 200)
    b.setWeight(nil, on: "2026-12-01", at: 50)
    b.setWeight(78, on: "2026-12-04", at: 150)
    b.raw["otraCosa"] = .string("se queda")
    let m = BodyDocument.merged(local: a, remote: b)
    check(m.weights.map(\.kg) == [80, 78.5, 78], "al mezclar gana la entrada más reciente: \(m.weights.map(\.kg))")
    check(BodyDocument.merged(local: b, remote: a).weights == m.weights, "la mezcla da lo mismo en los dos sentidos")
    check(m.food(on: "2026-12-03").protein == 140 && m.raw["otraCosa"] == .string("se queda"), "lo que solo tiene un lado se conserva")

    var c = m
    c.setWeight(nil, on: "2026-12-04", at: 300)
    check(BodyDocument.merged(local: m, remote: c).weights.count == 2, "un borrado más nuevo también viaja")
    check(BodyDocument(json: m.json) == m, "ida y vuelta por JSON")

    let url = FileManager.default.temporaryDirectory.appendingPathComponent("cg-body-\(UUID().uuidString).json")
    let s = BodyStore(fileURL: url)
    var avisos = 0
    s.onLocalChange = { avisos += 1 }
    s.setWeight(81.2, on: "2026-12-03")
    s.adoptRemote(BodyDocument.merged(local: s.document, remote: b))
    check(avisos == 1 && s.document.weights.count == 2, "anotar avisa para subir; lo que llega de la nube, no")
}

// MARK: - Avisos de Cuerpo

do {
    let dias = ["2026-12-03": WhoopDay(json: .object(["recovery": .number(57), "sleepHours": .number(6.3), "hrv": .number(43)]))]
    guard var r = WhoopReading(day: "2026-12-03", in: dias) else { fatalError("no hay lectura") }
    check(r.brief?.title == "Recuperación 57 % · Día para sostener", "titular del aviso: \(r.brief?.title ?? "nil")")
    check(r.brief?.body == "Sueño 6,3 h · VFC 43 ms\nDía normal: haz lo tuyo.", "cuerpo del aviso: \(r.brief?.body ?? "nil")")
    r.recovery = 20; check(r.headline == "Día de mínimos", "rojo es día de mínimos")
    r.recovery = nil; check(r.brief == nil, "sin recuperación no hay aviso")
    check(WhoopReading.windDown(bedtime: 46) == 16 && WhoopReading.windDown(bedtime: 10) == 1420 && WhoopReading.windDown(bedtime: 1410) == 1380, "media hora antes, también cruzando la medianoche")
}

// MARK: - Día de mínimos

seccion("Día de mínimos")
do {
    var hecho = habit("hecho"); hecho.logs["2026-12-04"] = HabitLog(date: "2026-12-04", completed: true)
    let s = store([habit("dormir"), habit("leer"), habit("entrenar"), hecho, habit("viejo", archived: true)])
    check(!s.hasEssentials, "sin elegir todavía no hay esenciales")
    s.setEssentials(["dormir"])
    check(s.hasEssentials && s.habits.first { $0.id == "dormir" }?.isEssential == true, "lo esencial se recuerda")
    s.markSkip("entrenar", on: "2026-12-04", status: .emergency, reason: "Viaje")
    s.startMinimumDay(on: "2026-12-04")
    let logs = Dictionary(uniqueKeysWithValues: s.document.habits.map { ($0.id, $0.logs["2026-12-04"]) })
    check(logs["dormir"]! == nil, "lo esencial se sigue pidiendo")
    check(logs["leer"]!?.isMinimumPause == true, "lo demás queda en descanso")
    check(logs["hecho"]!?.completed == true, "lo ya hecho no se toca")
    check(logs["entrenar"]!?.pauseReason == "Viaje", "una pausa puesta a mano se respeta")
    check(logs["viejo"]! == nil, "los archivados no se tocan")
    check(s.isMinimumDay(on: "2026-12-04") && !s.isMinimumDay(on: "2026-12-03"), "el día queda marcado, y sólo ese")
    check(s.congruence(on: "2026-12-04") == 50, "cuenta sólo lo esencial y lo hecho: \(s.congruence(on: "2026-12-04"))")
    s.toggle("dormir", on: "2026-12-04")
    check(s.congruence(on: "2026-12-04") == 100, "cumplido lo esencial, el día está completo")
    s.endMinimumDay(on: "2026-12-04")
    check(!s.isMinimumDay(on: "2026-12-04") && s.document.habits.first { $0.id == "leer" }?.logs["2026-12-04"] == nil,
          "volver al día normal quita sus pausas")
    check(s.document.habits.first { $0.id == "entrenar" }?.logs["2026-12-04"]?.pauseReason == "Viaje", "y deja las tuyas")
    s.clearSkip("entrenar", on: "2026-12-04")
    check(s.document.habits.first { $0.id == "entrenar" }?.logs["2026-12-04"] == nil, "quitar pausa la borra")
    s.clearSkip("hecho", on: "2026-12-04")
    check(s.document.habits.first { $0.id == "hecho" }?.logs["2026-12-04"]?.completed == true, "quitar pausa no toca una marca")
    let ida = try! JSONDecoder().decode(HabitsDocument.self, from: JSONEncoder().encode(s.document))
    check(ida.habits.first { $0.id == "dormir" }?.isEssential == true, "lo esencial viaja en el documento")
}

// MARK: - Finanzas entre dispositivos

seccion("Finanzas entre dispositivos")
do {
    func gasto(_ id: String, _ monto: Double) -> DailyRealExpense {
        DailyRealExpense(id: id, date: "2026-12-01", amount: monto, category: "🍔 Comida")
    }
    var base = FinancesDocument.empty
    base.realExpenses = [gasto("a", 10), gasto("b", 20)]
    base.overrides = [DailyOverride(date: "2026-12-01", budget: 30)]
    base.paidFixed = ["arriendo|2026-11"]

    // El iPhone borró "a"; la Mac, con cambios sin subir, agregó "c".
    var remoto = base; remoto.realExpenses = [gasto("b", 20)]
    var local = base; local.realExpenses.append(gasto("c", 5))
    var m = FinancesDocument.merged(base: base, local: local, remote: remoto)
    check(m.realExpenses.map(\.id) == ["b", "c"], "lo borrado en otro dispositivo no vuelve: \(m.realExpenses.map(\.id))")

    // Presupuesto cambiado acá, meta y aporte allá, fijos pagados en los dos.
    local = base; local.categoryBudgets = ["🍔 Comida": 200]; local.paidFixed.insert("luz|2026-12")
    local.overrides.append(DailyOverride(date: "2026-12-02", budget: 15))
    remoto = base; remoto.monthlyGoal = 900; remoto.savingsEntries = [SavingsEntry(amount: 50, note: "")]
    remoto.paidFixed.insert("gym|2026-12"); remoto.overrides.append(DailyOverride(date: "2026-12-03", budget: 40))
    var cfg = remoto.config; cfg.accounts = [BankAccount(id: "banco", name: "Banco", balance: 100)]; remoto.config = cfg
    m = FinancesDocument.merged(base: base, local: local, remote: remoto)
    check(m.categoryBudgets["🍔 Comida"] == 200 && m.monthlyGoal == 900 && m.savingsEntries.count == 1,
          "presupuesto de acá y meta de allá sobreviven los dos")
    check(m.paidFixed == ["arriendo|2026-11", "luz|2026-12", "gym|2026-12"], "los fijos pagados se suman: \(m.paidFixed.sorted())")
    check(m.overrides.map(\.date) == ["2026-12-01", "2026-12-02", "2026-12-03"], "los ajustes por día se suman: \(m.overrides.map(\.date))")
    check(m.config.accounts.count == 1 && m.config.monthlyFixedBudget == 1500, "las cuentas nuevas llegan sin tocar el resto de la configuración")

    // El mismo gasto editado en los dos lados: gana lo de acá.
    local = base; local.realExpenses[0].amount = 11
    remoto = base; remoto.realExpenses[0].amount = 12; remoto.realExpenses[1].amount = 25
    m = FinancesDocument.merged(base: base, local: local, remote: remoto)
    check(m.realExpenses.map(\.amount) == [11, 25], "mismo gasto en los dos: gana lo local; el otro se toma: \(m.realExpenses.map(\.amount))")

    // Borrado acá, editado allá: la edición lo salva; con la lápida, no.
    local = base; local.realExpenses.removeFirst()
    remoto = base; remoto.realExpenses[0].amount = 99
    check(FinancesDocument.merged(base: base, local: local, remote: remoto).realExpenses.count == 2, "borrado acá pero editado allá: se conserva")
    check(FinancesDocument.merged(base: base, local: local, remote: remoto, deleted: ["a"]).realExpenses.map(\.id) == ["b"],
          "con el borrado aún sin confirmar, no vuelve")

    // Sin base no se puede saber qué se borró: no se pierde nada.
    local = base; local.realExpenses = [gasto("a", 10), gasto("x", 1)]
    remoto = base; remoto.realExpenses = [gasto("b", 20), gasto("y", 2)]
    m = FinancesDocument.merged(base: nil, local: local, remote: remoto)
    check(Set(m.realExpenses.map(\.id)) == ["a", "b", "x", "y"], "sin base se conserva todo")
    check(FinancesDocument.merged(base: nil, local: local, remote: remoto, deleted: ["b"]).realExpenses.count == 3, "sin base, la lápida sigue valiendo")

    check(FinancesDocument.merged(base: base, local: base, remote: remoto) == remoto, "sin cambios acá se toma lo de la nube tal cual")
    check(FinancesDocument.merged(base: base, local: local, remote: local) == local, "iguales: no cambia nada")
}

// MARK: - Ingresos por confirmar

seccion("Ingresos por confirmar")
do {
    let hoy = HabitDay.formatter.date(from: "2026-12-10")!
    var doc = FinancesDocument.empty
    var cfg = doc.config
    cfg.accounts = [BankAccount(id: "rev", name: "Revolut", balance: 1000)]
    cfg.accountsSince = "2026-12-01"
    cfg.confirmIncomeSince = "2026-12-05"
    doc.config = cfg
    var viejo = FinancialEvent(id: "viejo", date: "2026-12-02", type: .income, amount: 300, category: "", isRecurring: false)
    viejo.account = "rev"
    var sueldo = FinancialEvent(id: "sueldo", date: "2026-12-08", type: .income, amount: 4000, category: "", isRecurring: false)
    sueldo.account = "rev"
    let futuro = FinancialEvent(id: "extra", date: "2026-12-20", type: .income, amount: 500, category: "", isRecurring: false)
    doc.events = [viejo, sueldo, futuro]

    var h = FinanceEngine.holdings(doc: doc, now: hoy)
    check(h.usesAccounts && h.today == 1300, "lo anterior a la fecha de corte ya cuenta; el sueldo sin confirmar no: \(h.today)")
    var p = FinanceEngine.pendingIncome(doc: doc, now: hoy)
    check(p.map(\.event.id) == ["sueldo", "extra"], "falta cobrar el atrasado y el que viene: \(p.map(\.event.id))")
    let mes = FinanceEngine.months(from: 2026, 12, horizon: 1, doc: doc, today: hoy)[0]
    var s = FinanceEngine.stats(for: mes, doc: doc, today: "2026-12-10")
    check(s.incomeSoFar == 300 && s.incomePending == 4500 && s.income == 4800,
          "el flujo hasta hoy sólo tiene lo confirmado: \(s.incomeSoFar) / \(s.incomePending)")

    // Lo confirmas: entra al banco y deja de faltar.
    cfg = doc.config; cfg.receivedIncome = ["sueldo|2026-12"]; doc.config = cfg
    h = FinanceEngine.holdings(doc: doc, now: hoy)
    p = FinanceEngine.pendingIncome(doc: doc, now: hoy)
    s = FinanceEngine.stats(for: FinanceEngine.months(from: 2026, 12, horizon: 1, doc: doc, today: hoy)[0], doc: doc, today: "2026-12-10")
    check(h.today == 5300 && p.map(\.event.id) == ["extra"] && s.incomeSoFar == 4300,
          "confirmado, suma al banco: \(h.today), falta \(p.map(\.event.id))")

    // Sin banco: confirmado va a "sin asignar", no a lo que tienes.
    var suelto = doc; suelto.events[1].account = nil
    h = FinanceEngine.holdings(doc: suelto, now: hoy)
    check(h.today == 1300 && h.unassigned == 4000, "sin banco queda aparte: \(h.today) + \(h.unassigned)")

    // Sin bancos: el saldo de la planilla menos lo que no entró.
    var plano = FinancesDocument.empty
    var c2 = plano.config; c2.initialBalance = 1000; c2.monthlyFixedBudget = 0; c2.confirmIncomeSince = "2026-12-05"; plano.config = c2
    plano.events = [FinancialEvent(id: "s", date: "2026-12-08", type: .income, amount: 4000, category: "", isRecurring: false)]
    h = FinanceEngine.holdings(doc: plano, now: hoy)
    check(!h.usesAccounts && h.today == 1000, "sin bancos, lo no cobrado se resta de la planilla: \(h.today)")

    // Dos dispositivos confirman ingresos distintos: quedan los dos.
    var a = doc, b = doc
    cfg = a.config; cfg.receivedIncome = ["sueldo|2026-12", "x|2026-12"]; a.config = cfg
    cfg = b.config; cfg.receivedIncome = ["sueldo|2026-12", "y|2026-12"]; b.config = cfg
    let m = FinancesDocument.merged(base: doc, local: a, remote: b)
    check(m.config.receivedIncome == ["sueldo|2026-12", "x|2026-12", "y|2026-12"],
          "las confirmaciones de cada dispositivo se suman: \(m.config.receivedIncome.sorted())")
    check(m.config.accounts.count == 1, "y la configuración sigue entera")
}

// MARK: Modo foco
seccion("Modo foco")
do {
    let hoy = day("2026-12-11")
    func con(_ id: String, hechos: Int, semanal: Int? = nil, since: String? = "2026-10-01") -> Habit {
        var h = habit(id, weekly: semanal, since: since)
        for i in 1...hechos { h.logs[HabitDay.key(HabitDay.adding(-i, to: hoy))] = HabitLog(date: "", completed: true) }
        return h
    }
    let lista = [con("entrenar", hechos: 12, semanal: 6), con("mindset", hechos: 3), con("alimentacion", hechos: 5),
                 con("np", hechos: 3), con("ventas", hechos: 2, semanal: 5), con("nota", hechos: 2),
                 con("roleplay", hechos: 1, semanal: 3), con("dormir", hechos: 7)]
    let s = FocusMode.suggestions(lista, today: hoy)
    check(s.count == 5, "de 8 quedan 3 (salió \(s.map(\.id)))")
    check(!s.contains { ["entrenar", "dormir", "alimentacion"].contains($0.id) }, "se quedan los que más se cumplen")
    check(abs((FocusMode.rate(lista[0], today: hoy) ?? 0) - 12.0 / (30.0 * 6 / 7)) < 0.001, "un semanal se mide contra su mínimo")
    check(FocusMode.rate(con("nuevo", hechos: 1, since: "2026-12-05"), today: hoy) == nil, "uno nuevo no se juzga")
    var esencial = con("esencial", hechos: 0 + 1)
    esencial.extras["essential"] = .bool(true)
    check(!FocusMode.suggestions(lista + [esencial], today: hoy).contains { $0.id == "esencial" }, "los esenciales no se proponen")
    check(FocusMode.suggestions(Array(lista.prefix(3)), today: hoy).isEmpty, "con tres o menos no propone nada")
    var pausado = con("pausado", hechos: 1)
    for i in 2...30 { pausado.logs[HabitDay.key(HabitDay.adding(-i, to: hoy))] = HabitLog(date: "", completed: false, status: .rest) }
    check(FocusMode.rate(pausado, today: hoy) == 1, "los días en pausa no cuentan")

    let st = store(lista)
    st.archive(s.map(\.id))
    check(st.habits.count == 3 && st.archivedHabits.count == 5, "archivar de una vez")
}

// MARK: Lo seguro y lo que viene
seccion("Lo seguro y lo que viene")
do {
    var doc = FinancesDocument.empty
    var cfg = doc.config
    cfg.raw["cycleStartYearMonth"] = .string("2026-12")
    cfg.raw["monthlyFixedBudget"] = .number(1550)
    cfg.initialBalance = 2000
    doc.config = cfg
    doc.events = [FinancialEvent(id: "com", date: "2026-12-15", type: .income, amount: 4000,
                                 category: "Comisiones", isRecurring: false)]
    doc.realExpenses = [DailyRealExpense(date: "2026-12-02", amount: 100, category: "🍔 Comida"),
                        DailyRealExpense(date: "2026-12-16", amount: 1822, category: "📦 Otros")]
    let hoy = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 12))!
    let o = FinanceEngine.outlook(doc: doc, now: hoy)
    check(o?.shortDate == "2026-12-16", "sin la comisión, el 16 no alcanza (salió \(String(describing: o?.shortDate)))")
    check(abs((o?.shortBy ?? 0) - 622) < 0.01, "faltan 622 ese día (salió \(o?.shortBy ?? 0))")
    check(abs((o?.endBalance ?? 0) - (o?.safeEndBalance ?? 0) - 4000) < 0.01, "con y sin cobrar difieren en la comisión")
    var cobrado = doc
    cobrado.config.receivedIncome = ["com|2026-12"]
    check(FinanceEngine.outlook(doc: cobrado, now: hoy)?.shortDate == nil, "cobrada, llegas a fin de mes")
    let p = FinanceEngine.dailyPace(doc: doc, now: hoy)
    check(abs((p?.perDay ?? 0) - 50) < 0.01 && p?.daysAhead == 20, "por día: lo que queda entre los 20 días que vienen")
    check(abs((p?.average ?? 0) - 100.0 / 11) < 0.01, "a cuánto vas: lo anotado entre los días que van")
    let v = FinanceEngine.coming(doc: doc, now: hoy)
    check(v.map(\.amount) == [4000, 1822], "lo que viene: la comisión y el gasto del 16 (salió \(v.map(\.amount)))")
    check(v.first?.pending == true && v.first?.isIncome == true, "la comisión, por cobrar")
}

// MARK: Lo que Finanzas saca de tus gastos
seccion("Hormiga, suscripciones, colchón, semana, ánimo, pilares, ¿y si…?, calendario")
do {
    var doc = FinancesDocument.empty
    var cfg = doc.config
    cfg.raw["cycleStartYearMonth"] = .string("2026-11")
    cfg.raw["monthlyFixedBudget"] = .number(1550)
    cfg.initialBalance = 5000
    doc.config = cfg
    doc.events = [
        FinancialEvent(id: "spo", date: "2026-11-20", type: .expense, amount: 10.99, category: "Suscripciones",
                       isRecurring: true, note: "spotify"),
        FinancialEvent(id: "alq", date: "2026-11-01", type: .expense, amount: 450, category: "🏠 Vivienda",
                       isRecurring: true, note: "alquiler")
    ]
    func g(_ d: String, _ m: Double, _ c: String, _ n: String? = nil) -> DailyRealExpense {
        DailyRealExpense(date: d, amount: m, category: c, note: n)
    }
    doc.realExpenses = [
        g("2026-12-01", 3.5, "🍔 Comida", "café"), g("2026-12-03", 3.2, "🍔 Comida", "Café · ARS 5.000"),
        g("2026-12-05", 3.5, "🍔 Comida", "CAFÉ"), g("2026-12-09", 3.5, "🍔 Comida", "cafe"),
        g("2026-12-02", 40, "🍔 Comida fuera", "Club House"), g("2026-11-15", 41, "🍔 Comida fuera", "club house"),
        g("2026-12-04", 39.8, "🍔 Comida fuera", "club house"),
        g("2026-10-05", 12.99, "📦 Otros", "Netflix"), g("2026-11-05", 12.99, "📦 Otros", "netflix"),
        g("2026-12-05", 12.99, "📦 Otros", "Netflix"),
        g("2026-12-08", 60, "🏋️ Gimnasio"), g("2026-12-09", 30, "📚 Libros"),
        g("2026-12-10", 25, "🍔 Comida")
    ]
    let hoy = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 12))!

    let h = FinanceEngine.smallRepeats(doc: doc, now: hoy)
    check(h.first?.label == "Café" && h.first?.count == 4, "el café, cuatro veces, con o sin tilde ni ARS (salió \(h.map { ($0.label, $0.count) }))")
    check(abs((h.first?.total ?? 0) - 13.7) < 0.01, "el café suma 13,70")
    check(!h.contains { $0.key == "club house" }, "lo de 40 no es hormiga")

    let s = FinanceEngine.subscriptions(doc: doc, now: hoy)
    check(s.first { $0.id == "spo" }?.next == "2026-12-20" && s.first { $0.id == "spo" }?.isFixed == true,
          "spotify fijo, próximo cobro el 20")
    check(s.contains { $0.label == "Netflix" && !$0.isFixed && $0.next == "2027-01-05" },
          "netflix sale de los gastos, próximo el 5 ene (salió \(s.map { ($0.label, $0.next) }))")
    check(!s.contains { $0.label.lowercased() == "club house" }, "un restaurante repetido no es suscripción")
    check(!s.contains { $0.id == "alq" }, "el alquiler no es suscripción")

    let c = FinanceEngine.cushion(doc: doc, now: hoy)
    check(abs((c?.monthlyCost ?? 0) - (1550 + 450 + 10.99)) < 0.01, "un mes de vida: día a día más fijos")
    check((c?.months ?? 0) > 0 && (c?.until ?? "") > "2026-12-11", "el colchón cubre algo y llega a una fecha")

    let w = FinanceEngine.weekReview(doc: doc, now: hoy)
    check(w?.start == "2026-11-30" && w?.end == "2026-12-06" && w?.isCurrent == false,
          "un viernes, la semana que terminó (salió \(String(describing: w?.start)))")
    check(w?.plan == 52 + 6 * 50, "el plan de la semana: el diario de cada día (salió \(w?.plan ?? 0))")
    let domingo = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 20))!
    let wd = FinanceEngine.weekReview(doc: doc, now: domingo)
    check(wd?.start == "2026-12-07" && wd?.isCurrent == true, "el domingo, la semana en curso")
    check(wd?.unrecorded == ["2026-12-07", "2026-12-11", "2026-12-12"], "días sin anotar de la semana (salió \(wd?.unrecorded ?? []))")
    check(wd?.action.hasPrefix("Anota o cierra") == true, "la acción: cerrar los días sin anotar")

    var rec: [String: Double] = [:], hab: [String: Int] = [:]
    var conDias = doc
    var lista = conDias.realExpenses
    for d in 1...10 {
        let k = String(format: "2026-11-%02d", d + 20)
        lista.append(g(k, d <= 5 ? 20 : 60, "📦 Otros"))
        rec[k] = d <= 5 ? 80 : 20
        hab[k] = d <= 5 ? 90 : 30
    }
    conDias.realExpenses = lista
    let m = FinanceEngine.moodSpending(doc: conDias, recovery: rec, congruence: hab, now: hoy)
    check(m.count == 2 && abs((m.first?.good ?? 0) - 20) < 0.01 && abs((m.first?.bad ?? 0) - 60) < 0.01,
          "en verde 20 de media, en rojo 60 (salió \(m.map { ($0.good, $0.bad) }))")
    check(FinanceEngine.moodSpending(doc: doc, recovery: [:], congruence: [:], now: hoy).isEmpty, "sin datos, nada")

    check(FinanceEngine.guessPillar("🏋️ Gimnasio") == .fisico, "gimnasio → físico")
    check(FinanceEngine.guessPillar("🍔 Comida fuera") == .social, "comida fuera → social")
    check(FinanceEngine.guessPillar("Prestamo berni") == .financiero, "préstamo → financiero")
    check(FinanceEngine.guessPillar("🛒 Supermercado") == nil, "súper → lo básico")
    var elegido = doc
    elegido.categoryPillars = ["Gimnasio": FinanceEngine.noPillar, "Comida": "mental"]
    check(FinanceEngine.pillar(for: "🏋️ Gimnasio", doc: elegido) == nil, "lo elegido manda sobre lo adivinado")
    check(FinanceEngine.pillar(for: "🍔 Comida", doc: elegido) == .mental, "y se elige por nombre sin emoji")
    let mes = FinanceEngine.months(from: 2026, 12, horizon: 1, doc: doc, today: hoy)[0]
    let ps = FinanceEngine.pillarSpending(month: mes, doc: doc, today: "2026-12-11")
    check(abs(ps.reduce(0) { $0 + $1.share } - 1) < 0.001, "los pilares suman el 100 %")
    check(ps.contains { $0.pillar == .fisico && abs($0.total - 60) < 0.01 }, "físico: el gimnasio")

    func esc(_ t: String) -> FinanceEngine.Scenario? { FinanceEngine.parseScenario(t, now: hoy) }
    let moto = esc("moto 500 el 20")
    check(moto?.label == "Moto" && moto?.amount == 500 && moto?.date == "2026-12-20" && moto?.isIncome == false,
          "moto 500 el 20 (salió \(String(describing: moto)))")
    check(esc("+300 el 5")?.date == "2027-01-05" && esc("+300 el 5")?.isIncome == true, "un día que pasó es del mes que viene")
    check(esc("netflix 13 cada mes")?.monthly == true && esc("netflix 13 cada mes")?.date == "2026-12-11", "cada mes, desde hoy")
    check(esc("viaje 900 3/1")?.date == "2027-01-03", "3/1 es el 3 de enero que viene")
    check(esc("curso 200 15 ene")?.date == "2027-01-15" && esc("curso 200 15 ene")?.label == "Curso", "15 ene")
    check(esc("cena 80,5 mañana")?.amount == 80.5 && esc("cena 80,5 mañana")?.date == "2026-12-12", "mañana y coma decimal")
    check(esc("moto") == nil, "sin monto no hay escenario")
    let sim = FinanceEngine.applying([esc("moto 5000 el 20")!], to: doc)
    let antes = FinanceEngine.months(from: 2026, 12, horizon: 1, doc: doc, today: hoy)
    let despues = FinanceEngine.months(from: 2026, 12, horizon: 1, doc: sim, today: hoy)
    let imp = FinanceEngine.scenarioImpact(before: antes, after: despues, today: "2026-12-11")
    check(abs((imp?.lowBefore.balance ?? 0) - (imp?.lowAfter.balance ?? 0) - 5000) < 0.01, "la moto baja el mínimo en 5000")
    check(imp?.firstNegative == "2026-12-20", "y te deja en negativo el 20 (salió \(String(describing: imp?.firstNegative)))")
    check(doc.events.count == 2, "simular no toca el documento")

    let cal = FinanceEngine.paymentCalendar(year: 2026, month: 12, doc: doc, today: "2026-12-11")
    check(cal.count == 31 && cal[19].items.first?.label == "Spotify", "spotify el 20 en el calendario")
    check(cal[0].out == 450, "el alquiler el 1")
    check(cal[9].items.isEmpty, "lo ya pasado del día a día no sale")
    let semanas = FinanceEngine.paymentWeeks(cal)
    check(semanas.first?.out == 450 && semanas.count == 5, "semanas del mes con lo que sale (salió \(semanas.map(\.out)))")
}

// MARK: Poner al día los bancos
seccion("Poner al día los bancos")
do {
    let url = tmp.appendingPathComponent("fin-\(UUID().uuidString)", isDirectory: true)
    let fs = FinanceStore(directory: url)
    var doc = FinancesDocument.empty
    var cfg = doc.config
    cfg.raw["cycleStartYearMonth"] = .string("2026-12")
    cfg.raw["monthlyFixedBudget"] = .number(1550)
    cfg.initialBalance = 300
    cfg.accounts = [BankAccount(id: "a", name: "Revolut", balance: 200), BankAccount(id: "b", name: "Activo", balance: 100)]
    cfg.accountsSince = "2026-12-01"
    doc.config = cfg
    var conA = DailyRealExpense(date: "2026-12-05", amount: 30, category: "🍔 Comida"); conA.account = "a"
    doc.realExpenses = [conA, DailyRealExpense(date: "2026-12-06", amount: 50, category: "📦 Otros")]
    doc.events = [FinancialEvent(id: "spo", date: "2026-12-03", type: .expense, amount: 9, category: "Spotify",
                                 isRecurring: true, note: "spotify")]
    fs.restore(doc)
    let hoy = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 12))!
    let antes = FinanceEngine.accountBalances(doc: fs.document, today: "2026-12-11")
    check(antes.first { $0.id == "" }.map { abs($0.balance + 59) < 0.01 } == true, "antes: 59 sin banco (50 + spotify)")
    let corregido = fs.reconcileAccounts(["a": 120, "b": 60], now: hoy)
    let despues = FinanceEngine.accountBalances(doc: fs.document, today: "2026-12-11")
    check(despues.map(\.balance) == [120, 60], "los bancos quedan en lo real, sin 'sin asignar' (salió \(despues.map { ($0.name, $0.balance) }))")
    check(abs(corregido - (270 - 180)) < 0.01, "la app tenía 90 de más (salió \(corregido))")
    check(abs(FinanceEngine.holdings(doc: fs.document, now: hoy).today - 180) < 0.01, "tienes hoy: 180")
    check(abs((FinanceEngine.today(doc: fs.document, now: hoy)?.balance ?? 0) - 180) < 0.01, "y la planilla de hoy también")
    var gasto = DailyRealExpense(date: "2026-12-11", amount: 20, category: "🍔 Comida"); gasto.account = "a"
    var d2 = fs.document; d2.realExpenses = d2.realExpenses + [gasto]; fs.restore(d2)
    check(FinanceEngine.accountBalances(doc: fs.document, today: "2026-12-11").first?.balance == 100, "un gasto de hoy se resta solo")
    fs.assignUnbankedFixed(to: "b")
    check(fs.document.events.first?.account == "b", "los fijos sin banco pasan al elegido")
}

// MARK: Avisos de presupuesto
seccion("Avisos de presupuesto")
do {
    var doc = FinancesDocument.empty
    var cfg = doc.config
    cfg.raw["cycleStartYearMonth"] = .string("2026-12")
    cfg.raw["monthlyFixedBudget"] = .number(1000)
    doc.config = cfg
    doc.categoryBudgets = ["🍔 Comida": 200]
    let hoy = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 12))!
    func con(_ gastos: [(String, Double, String)]) -> [BudgetWatch.Crossing] {
        var d = doc
        d.realExpenses = gastos.map { DailyRealExpense(date: $0.0, amount: $0.1, category: $0.2) }
        return BudgetWatch.crossings(doc: d, now: hoy)
    }
    check(con([("2026-12-02", 100, "🍔 Comida")]).isEmpty, "lejos del límite, nada")
    let c80 = con([("2026-12-02", 170, "🍔 Comida")])
    check(c80.map(\.id) == ["2026-12|🍔 Comida|80"], "categoría al 85 %: aviso de 80 (salió \(c80.map(\.id)))")
    let c100 = con([("2026-12-02", 250, "🍔 Comida"), ("2026-12-03", 600, "🚕 Transporte")])
    check(c100.map(\.id).sorted() == ["2026-12|total|80", "2026-12|🍔 Comida|100"],
          "total al 85 % y categoría pasada (salió \(c100.map(\.id)))")
    check(c100.first { $0.id.hasSuffix("Comida|100") }?.marks.count == 2, "el 100 deja avisado también el 80")
    check(con([("2026-12-20", 5000, "📦 Otros")]).isEmpty, "un gasto con fecha futura todavía no cuenta")
    check(con([("2026-11-20", 5000, "📦 Otros")]).isEmpty, "uno del mes pasado tampoco")
    var avisado = doc
    avisado.config.budgetAlerts = ["2026-12|🍔 Comida|80", "2026-12|🍔 Comida|100"]
    avisado.realExpenses = [DailyRealExpense(date: "2026-12-02", amount: 250, category: "🍔 Comida")]
    check(BudgetWatch.crossings(doc: avisado, now: hoy).isEmpty, "lo ya avisado no se repite")
    avisado.config.budgetAlerts = ["2026-12|🍔 Comida|80"]
    check(BudgetWatch.crossings(doc: avisado, now: hoy).map(\.id) == ["2026-12|🍔 Comida|100"], "pasar del 80 al 100 avisa otra vez")

    let url = tmp.appendingPathComponent("fin-\(UUID().uuidString)", isDirectory: true)
    let fs = FinanceStore(directory: url)
    var cambios = 0
    fs.onDocumentChange = { cambios += 1 }
    fs.markBudgetAlerts(["2026-12|total|80"])
    fs.markBudgetAlerts(["2026-12|total|80"])
    check(fs.document.config.budgetAlerts == ["2026-12|total|80"] && cambios == 1, "marcar dos veces lo mismo no vuelve a guardar")
}

print(fallos == 0 ? "\n✓ \(hechas) comprobaciones, todas bien" : "\n✗ \(fallos) de \(hechas) fallaron")
exit(fallos == 0 ? 0 : 1)
