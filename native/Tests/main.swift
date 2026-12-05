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

// MARK: - La página, tecleando

do {
    let e = FakeEditor()
    check(e.text == "○ ", "la página vacía ofrece una casilla")
    e.type("uno\ndos")
    check(e.text == "○ uno\n○ dos", "Enter en una casilla abre otra casilla")
    e.type("\n")
    check(e.lines.last == "○ ", "casilla nueva vacía")
    e.type("\n")
    check(e.lines.last == "", "Enter en una casilla vacía sale de la lista")
    e.type("25nov\n")
    check(e.lines.suffix(2) == ["25nov", ""], "Enter en texto normal sigue con texto normal")
    e.type("[] llamar")
    check(e.lines.last == "○ llamar", "[] y espacio crea una casilla")
    e.type("\n\n- pan\nleche")
    check(e.lines.suffix(2) == ["– pan", "– leche"], "guion y espacio crea una lista, y Enter la sigue")
    e.type("\n\n* a")
    check(e.lines.last == "• a", "asterisco y espacio crea viñetas")

    // Sangría.
    e.type("\t")
    check(e.lines.last == "\t• a", "Tab sangra un ítem de lista")
    e.type("\nb")
    check(e.lines.last == "\t• b", "Enter conserva la sangría")
    e.type("\n\n")
    check(e.lines.last == "• ", "Enter en un ítem sangrado vacío primero quita la sangría")
    e.type("\n")
    check(e.lines.last == "", "y otro Enter sale de la lista")
    e.end(of: 0)
    e.type("\t\t\t\t\t")
    check(e.lines[0] == "\t\t\t○ uno", "la sangría tiene tope")
    e.select(5)
    e.backspace(); e.backspace(); e.backspace()
    check(e.lines[0] == "○ uno", "borrar al principio quita la sangría de a una")
    e.backspace()
    check(e.lines[0] == "uno", "y después quita la casilla")
    e.core.perform(.check)
    check(e.lines[0] == "○ uno", "el botón de casilla la pone")
    e.core.perform(.check)
    check(e.lines[0] == "uno", "y la quita")
    e.core.perform(.check)

    // El cursor no se queda delante de la casilla.
    e.select(0)
    check(e.pageSelection.location == 2, "el cursor salta al texto de la casilla")

    // Marcar.
    e.core.toggleDone(at: 0)
    check(e.lines[0] == "● uno", "marcar cambia la casilla")
    check(e.core.currentLines()[0].kind == .task(done: true), "y la línea queda hecha")
    e.core.toggleDone(at: 0)

    // Estilos.
    let fecha = e.lines.firstIndex(of: "25nov")!
    e.end(of: fecha)
    check(e.core.currentLines()[fecha].style == .body, "un renglón suelto es texto normal")
    e.core.perform(.style(.heading))
    check(e.core.currentLines()[fecha].style == .heading, "encabezado")
    e.type("\nx")
    check(e.core.currentLines()[fecha + 1].style == .body, "después de un encabezado viene cuerpo")
    e.backspace(); e.backspace()
    e.end(of: 1)
    e.core.perform(.style(.title))
    check(e.lines[1] == "dos" && e.core.currentLines()[1].style == .title, "título quita la casilla")
    e.core.perform(.check)
    check(e.lines[1] == "○ dos", "y la casilla vuelve")

    // Negrita.
    e.select(2, 3)
    e.core.perform(.mark(PageMark.bold))
    check(e.core.currentLines()[0].marks == [PageMark(loc: 0, len: 3, flags: 1)], "negrita sobre la selección")
    e.select(3, 1)
    e.core.perform(.mark(PageMark.italic))
    check(e.core.currentLines()[0].marks.count == 3, "cursiva encima de negrita parte los tramos")
    e.select(2, 3)
    e.core.perform(.mark(PageMark.italic))
    e.core.perform(.mark(PageMark.italic))
    e.core.perform(.mark(PageMark.bold))
    check(e.core.currentLines()[0].marks.isEmpty, "quitar negrita y cursiva deja el texto limpio")
    e.end(of: 0)
    e.core.perform(.mark(PageMark.bold))
    e.type("X")
    check(e.core.currentLines()[0].marks == [PageMark(loc: 3, len: 1, flags: 1)], "negrita sin selección vale para lo próximo que escribas")
    e.type("Y")
    check(e.core.currentLines()[0].marks == [PageMark(loc: 3, len: 2, flags: 1)], "y sigue mientras escribes")

    // Mover un renglón: el id va con el texto.
    let antes = e.core.currentLines()
    e.end(of: 0)
    e.core.perform(.moveDown)
    let despues = e.core.currentLines()
    check(despues[1].id == antes[0].id && despues[1].text == antes[0].text && despues[0].id == antes[1].id, "bajar un renglón lo cambia con el de abajo, con su id")
    check(despues[1].marks == antes[0].marks, "y con su negrita")
    e.core.perform(.moveUp)
    check(e.core.currentLines().map(\.id) == antes.map(\.id), "subirlo lo devuelve")

    // Borrar un renglón y que vuelva (⌘Z): es la misma línea.
    let id1 = e.core.currentLines()[1].id
    let l1 = e.lines[1]
    let inicio = (e.lines[0] as NSString).length + 1
    e.select(inicio, (l1 as NSString).length + 1)
    e.backspace()
    check(!e.core.currentLines().contains { $0.id == id1 }, "renglón borrado")
    e.select(inicio)
    e.storage.replaceCharacters(in: NSRange(location: inicio, length: 0), with: l1 + "\n")
    e.core.textChanged()
    check(e.core.currentLines()[1].id == id1, "si vuelve igual, vuelve con su id")
}

do {
    // Guardar y volver a cargar: nada cambia y nada se pierde.
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("cg-page-\(UUID().uuidString).json")
    let store = TaskStore(fileURL: url)
    let g = store.addGroup(name: "Juano", color: "#5b8dd9")
    let e = FakeEditor(store: store)
    e.type("Plan")
    e.core.perform(.style(.title))
    e.type("\nJuano")
    e.core.perform(.style(.heading))
    e.type("\n[] llamar a Kevin\nmandar reporte\n\n- nota suelta")
    e.end(of: 2)
    e.select(e.pageSelection.location - 5, 5)
    e.core.perform(.mark(PageMark.bold))
    e.end(of: 3)
    e.type("\t")
    e.save()
    check(store.pending().count == 2, "dos tareas guardadas")
    check(store.document.titles.count == 3, "título, encabezado y un ítem de lista aparte")
    check(store.document.tasks.allSatisfy { $0.groupId == g }, "bajo el encabezado Juano, las tareas son de Juano")
    let kevin = store.document.tasks.first { $0.text == "llamar a Kevin" }
    check(kevin?.pageMarks == [PageMark(loc: 9, len: 5, flags: 1)], "la negrita se guarda aparte; el texto queda limpio")
    check(store.document.tasks.first { $0.text == "mandar reporte" }?.pageIndent == 1, "la sangría se guarda")
    let texto = e.text
    let ids = e.core.currentLines().map(\.id)
    e.core.sync(from: store.pageLines())
    check(e.text == texto && e.core.currentLines().map(\.id) == ids, "volver a leer lo guardado no mueve nada")

    let otra = FakeEditor(store: store)
    check(otra.text == texto, "otra ventana abre la misma página")
    check(PageText.settled(otra.core.currentLines()) == PageText.settled(e.core.currentLines()), "con los mismos estilos y negritas")
    check(otra.core.currentLines()[0].style == .title && otra.core.currentLines()[1].style == .heading, "título y encabezado sobreviven")

    // Algo que llega de fuera mientras la página está abierta.
    store.addTask(text: "desde el Notch", priority: .normal, deadline: nil, groupId: nil)
    e.core.sync(from: store.pageLines())
    check(e.lines.last == "○ desde el Notch", "una tarea añadida por fuera aparece al final")

    // Borrar todo no deja la página sin casilla, y deshacer devuelve las tareas enteras.
    let idKevin = kevin!.id
    e.select(0, (e.text as NSString).length)
    e.backspace()
    check(e.text == "○ ", "borrar todo deja una casilla")
    e.save()
    check(store.pending().isEmpty, "y las tareas se van")
    e.storage.replaceCharacters(in: NSRange(location: 0, length: e.storage.length), with: texto)
    e.core.textChanged()
    e.save()
    let vuelta = store.document.tasks.first { $0.id == idKevin }
    check(vuelta != nil && vuelta?.groupId == g, "al volver el texto, la tarea vuelve con su id y su grupo")
}

// MARK: - La bandeja del Notch

do {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("cg-inbox-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    let store = TaskStore(fileURL: base.appendingPathComponent("tasks.json"))
    store.applyPage([PageLine(id: "t", kind: .title, text: "Hoy", style: .heading),
                     PageLine(id: "a", kind: .task(done: false), text: "ya estaba")], known: [])
    let dir = TaskInbox.folder(base: base)
    func deja(_ nombre: String, _ json: String) {
        try? json.data(using: .utf8)!.write(to: dir.appendingPathComponent(nombre + ".json"))
    }
    deja("001", #"{"action":"add","id":"n1","text":"desde el Notch","deadline":"2026-12-02"}"#)
    deja("002", #"{"action":"add","id":"n1","text":"desde el Notch"}"#)
    deja("003", #"{"action":"done","id":"a","done":true}"#)
    deja("004", #"{"action":"done","id":"a","done":true}"#)
    deja("005", "esto no es una orden")
    TaskInbox.drain(into: store, base: base)
    check(store.document.tasks.filter { $0.id == "n1" }.count == 1, "la tarea del Notch entra una sola vez aunque la orden se repita")
    check(store.document.tasks.first { $0.id == "n1" }?.deadline == "2026-12-02", "con su fecha")
    check(store.pageLines().last?.id == "n1", "y va al final de la página")
    check(store.document.tasks.first { $0.id == "a" }?.completed == true, "marcar dos veces la deja hecha, no la devuelve")
    check((try? FileManager.default.contentsOfDirectory(atPath: dir.path))?.isEmpty == true, "la bandeja queda vacía, también de lo que no se entiende")
    deja("006", #"{"action":"done","id":"n1","done":false}"#)
    deja("007", #"{"action":"deadline","id":"n1"}"#)
    TaskInbox.drain(into: store, base: base)
    check(store.document.tasks.first { $0.id == "n1" }?.completed == false, "pendiente sigue pendiente")
    check(store.document.tasks.first { $0.id == "n1" }?.deadline == nil, "quitar la fecha")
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

print(fallos == 0 ? "\n✓ \(hechas) comprobaciones, todas bien" : "\n✗ \(fallos) de \(hechas) fallaron")
exit(fallos == 0 ? 0 : 1)
