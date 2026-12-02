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

    let ts = TaskStore(fileURL: tmp.appendingPathComponent("tasks-\(UUID().uuidString).json"))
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
    let t = TaskStore(fileURL: url)
    t.addTasks([(text: "uno", groupId: nil, tier: nil, deadline: nil),
                (text: "dos", groupId: nil, tier: nil, deadline: nil)])
    let id = t.document.tasks[0].id
    check(!um.canUndo, "escribir tareas no se anota")
    t.toggleTask(id)
    check(t.pending().count == 1, "completada")
    um.undo()
    check(t.pending().count == 2, "deshacer la reabre")
    t.removeTask(id)
    check(t.document.tasks.count == 1, "borrada")
    um.undo()
    check(t.document.tasks.count == 2 && t.document.tasks[0].id == id, "deshacer la devuelve en su lugar")
    um.redo()
    check(t.document.tasks.count == 1, "rehacer la vuelve a borrar")
    t.addNote(title: "n", content: "una nota larga para el diario de hoy")
    let nota = t.document.notes[0].id
    t.removeNote(nota)
    um.undo()
    check(t.document.notes.count == 1, "deshacer devuelve la nota")

    // El tope: no se guardan más de treinta pasos.
    for _ in 0..<40 { s.toggle("a", on: "2026-12-05") }
    var pasos = 0
    while um.canUndo && pasos < 100 { um.undo(); pasos += 1 }
    check(pasos <= UndoCenter.limit, "no más de \(UndoCenter.limit) pasos guardados")
}

// MARK: - La página de Tareas

do {
    // Texto ↔ renglones.
    check(PageText.parse("○ comprar pan").text == "comprar pan", "casilla abierta")
    check(PageText.parse("● listo").kind == .task(done: true), "casilla hecha")
    check(PageText.parse("25nov").kind == .title, "renglón suelto es título")
    check(PageText.parse("○sin espacio").text == "sin espacio", "casilla sin espacio")
    check(PageText.parse("○ uno ").text == "uno ", "no recorta el espacio final mientras escribes")
    let l = PageLine(id: "a", kind: .task(done: false), text: "x")
    check(PageText.render(l) == "○ x", "se escribe con su casilla")

    // Los ids siguen a los renglones.
    var n = 0
    let nuevo = { () -> String in n += 1; return "n\(n)" }
    check(PageText.carry(old: ["a", "b", "c"], ids: ["1", "2", "3"], new: ["a", "b", "", "c"], makeId: nuevo) == ["1", "2", "n1", "3"], "Enter al final de un renglón")
    check(PageText.carry(old: ["○ abc"], ids: ["1"], new: ["○ ", "○ abc"], makeId: nuevo) == ["n2", "1"], "Enter al principio: el texto conserva su id")
    check(PageText.carry(old: ["○ abc"], ids: ["1"], new: ["○ ab", "○ c"], makeId: nuevo) == ["1", "n3"], "partir un renglón")
    check(PageText.carry(old: ["a", "b", "c"], ids: ["1", "2", "3"], new: ["a", "c"], makeId: nuevo) == ["1", "3"], "borrar el del medio")
    check(PageText.carry(old: ["a", "b"], ids: ["1", "2"], new: ["ab"], makeId: nuevo) == ["1"], "unir dos renglones")
    check(PageText.carry(old: ["a", "a", "a"], ids: ["1", "2", "3"], new: ["a", "a"], makeId: nuevo).count == 2, "renglones repetidos")
    check(PageText.carry(old: [], ids: [], new: ["x"], makeId: nuevo) == ["n4"], "desde vacío")

    // Pegar una nota de fuera.
    check(PageText.importing("- [ ] uno\n- [x] dos\nTítulo", intoTask: false, atBlankLine: true) == "○ uno\n● dos\nTítulo", "pegar una lista de Notas")
    check(PageText.importing("uno\ndos\n\ntres", intoTask: true, atBlankLine: false) == "uno\n○ dos\n○ tres", "pegar dentro de una casilla")
    check(PageText.importing("hola", intoTask: true, atBlankLine: false) == "hola", "pegar una palabra no cambia nada")
    check(PageText.exporting("25nov\n○ a\n● b") == "25nov\n- [ ] a\n- [x] b", "copiar saca casillas legibles")

    // Guardar la página en el almacén.
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("cg-page-\(UUID().uuidString).json")
    let t = TaskStore(fileURL: url)
    let anto = t.addGroup(name: "AntoEcom", color: "#e05252")
    t.applyPage([
        PageLine(id: "t1", kind: .title, text: "25nov"),
        PageLine(id: "a", kind: .task(done: false), text: "uno"),
        PageLine(id: "b", kind: .task(done: false), text: "dos"),
        PageLine(id: "vacia", kind: .task(done: false), text: ""),
        PageLine(id: "t2", kind: .title, text: "antoecom"),
        PageLine(id: "c", kind: .task(done: false), text: "tres"),
    ], known: [])
    check(t.document.tasks.count == 3, "tres tareas; la casilla vacía no se guarda")
    check(t.document.titles.count == 2, "dos títulos aparte de las tareas")
    check(t.pending().count == 3, "los títulos no son tareas")
    check(t.document.tasks.first { $0.id == "c" }?.groupId == anto, "bajo el título de un grupo, la tarea es de ese grupo")
    check(t.document.tasks.first { $0.id == "a" }?.groupId == nil, "bajo una fecha no tiene grupo")
    check(t.pageLines().map(\.id) == ["t1", "a", "b", "t2", "c"], "la página vuelve en el mismo orden")

    var pagina = t.pageLines()
    pagina[1].kind = .task(done: true)
    pagina[2].text = "dos cambiado"
    t.applyPage(pagina, known: Set(pagina.map(\.id)))
    check(t.document.tasks.first { $0.id == "a" }?.completed == true, "marcar en la página completa la tarea")
    check(t.document.tasks.first { $0.id == "b" }?.text == "dos cambiado", "el texto se actualiza")
    check(t.pageLines().map(\.id) == ["t1", "a", "b", "t2", "c"], "lo marcado se queda en su sitio")
    check(t.pending().count == 2, "y ya no cuenta como pendiente")

    // Algo que llegó de otro equipo y la página no conocía: no se borra.
    t.addTask(text: "de otro lado", priority: .normal, deadline: nil, groupId: nil)
    let conocidas = Set(pagina.map(\.id))
    pagina.removeAll { $0.id == "b" || $0.id == "a" }
    t.applyPage(pagina, known: conocidas)
    check(!t.document.tasks.contains { $0.id == "b" }, "borrar el renglón de una pendiente la borra")
    check(t.document.tasks.contains { $0.id == "a" && $0.completed }, "borrar el renglón de una hecha no borra la tarea")
    check(!t.pageLines().contains { $0.id == "a" }, "pero deja de verse en la página")
    check(t.document.tasks.contains { $0.text == "de otro lado" }, "lo que la página no conocía sigue ahí")
    check(t.pageLines().last?.text == "de otro lado", "y aparece al final")

    // Guardar lo mismo dos veces no cuenta como cambio.
    var cambios = 0
    t.onLocalChange = { cambios += 1 }
    let igual = t.pageLines()
    t.applyPage(igual, known: Set(igual.map(\.id)))
    t.applyPage(igual, known: Set(igual.map(\.id)))
    check(cambios <= 1, "guardar la página sin cambios no sube nada")

    // Una casilla que pasa a ser título deja de ser tarea.
    var otra = t.pageLines()
    let i = otra.firstIndex { $0.id == "c" }!
    otra[i].kind = .title
    t.applyPage(otra, known: Set(otra.map(\.id)))
    check(!t.document.tasks.contains { $0.id == "c" } && t.document.titles.contains { $0.id == "c" }, "quitar la casilla la vuelve título")

    // La primera vez, la página se arma con los grupos como títulos.
    let url2 = FileManager.default.temporaryDirectory.appendingPathComponent("cg-page-\(UUID().uuidString).json")
    let s2 = TaskStore(fileURL: url2)
    let g = s2.addGroup(name: "Juano", color: "#5b8dd9")
    s2.addTasks([(text: "suelta", groupId: nil, tier: nil, deadline: nil),
                 (text: "j1", groupId: g, tier: nil, deadline: nil),
                 (text: "j2", groupId: g, tier: nil, deadline: nil)])
    s2.seedPageIfNeeded()
    check(s2.pageLines().map(\.text) == ["suelta", "Juano", "j1", "j2"], "la página arranca como se veía la nota")
    s2.seedPageIfNeeded()
    check(s2.document.titles.count == 1, "armarla dos veces no duplica títulos")
    let nueva = s2.insertNoteLine("j3", groupId: g, after: s2.document.tasks.first { $0.text == "j1" }?.id)
    check(nueva != nil && s2.pageLines().map(\.text) == ["suelta", "Juano", "j1", "j3", "j2"], "una prioridad escrita en Semana cae en su lugar")
}

print(fallos == 0 ? "\n✓ \(hechas) comprobaciones, todas bien" : "\n✗ \(fallos) de \(hechas) fallaron")
exit(fallos == 0 ? 0 : 1)
