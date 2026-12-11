import Foundation
import Observation

@Observable
final class HabitStore {
    /// Todo lo que vive en `habits_data`: los hábitos y lo que la web
    /// agregue. Se guarda y se sube entero, sin perder campos.
    private(set) var document: HabitsDocument

    /// Los hábitos vigentes. Los archivados siguen en el documento con su
    /// historial, pero no se piden, no se listan y no cuentan en el anillo:
    /// antes uno archivado desde la web le bajaba el porcentaje a cada día.
    var habits: [Habit] {
        let todos = document.habits
        if let listo = derived.active { return listo }
        let vigentes = todos.filter { !$0.isArchived }
        derived.active = vigentes
        return vigentes
    }

    /// Los archivados, para poder verlos y recuperarlos.
    var archivedHabits: [Habit] { document.habits.filter { $0.isArchived } }

    /// Se llama después de cada cambio hecho acá (no de los que llegan de la
    /// nube). La sincronización se engancha acá para subir.
    @ObservationIgnored var onLocalChange: (() -> Void)?
    /// Los días que tienen una nota de verdad en el Diario. Lo da la app al
    /// arrancar; el hábito del diario se cumple con esto.
    @ObservationIgnored var diaryDays: (() -> Set<String>)?
    /// Lo que midió WHOOP, por día: de ahí salen los hábitos que se cumplen con el cuerpo.
    @ObservationIgnored var whoopDays: (() -> [String: WhoopDay])?
    /// Se llama cuando cambian las marcas, vengan de acá, de un widget o de
    /// la nube. El recordatorio del día se engancha acá: antes sólo se quitaba
    /// con la pantalla de Hábitos abierta.
    @ObservationIgnored var onMarksChange: (() -> Void)?

    private let fileURL: URL
    @ObservationIgnored private lazy var writer = DiskWriter(url: fileURL)

    /// Lo que se calcula a partir del historial. Se vacía en cada cambio del
    /// documento, venga de acá o de la nube.
    private struct Derived {
        var active: [Habit]?
        var congruence: [String: Int] = [:]
        var streak: [String: Int] = [:]
        var ninety: [String: Int] = [:]
        var weekKeys: [String: [String]] = [:]
        var lastSeven: [String: [String]] = [:]
    }
    @ObservationIgnored private var derived = Derived()
    /// Sube con cada cambio del documento. Sirve a quien guarda cálculos
    /// propios sobre el historial (las estadísticas) para saber si valen.
    @ObservationIgnored private(set) var revision = 0

    private func invalidate() {
        derived = Derived()
        revision &+= 1
        onMarksChange?()
    }

    /// El archivo local existía pero no se pudo leer: lo que hay en memoria no
    /// es tu historial. Mientras siga así no se sube nada de hábitos; la
    /// primera bajada con éxito repone el documento y lo apaga.
    private(set) var isUntrusted = false
    /// La nube no tiene este documento: no hay nada que reponer ni que pisar.
    func trustLocal() { isUntrusted = false }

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

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? HabitStore.defaultFileURL()
        let (doc, ilegible) = HabitStore.load(from: self.fileURL)
        self.document = doc
        self.isUntrusted = ilegible
    }

    // MARK: - Persistencia local

    private static func defaultFileURL() -> URL {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Congruence", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("habits.json")
    }

    /// El documento y si el archivo estaba pero no se entendió.
    private static func load(from url: URL) -> (HabitsDocument, Bool) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return (HabitsDocument(habits: seed), false)
        }
        if let data = try? Data(contentsOf: url) {
            if let doc = try? JSONDecoder().decode(HabitsDocument.self, from: data) {
                return (doc, false)
            }
            // Formato anterior: sólo el arreglo de hábitos.
            if let habits = try? JSONDecoder().decode([Habit].self, from: data) {
                return (HabitsDocument(habits: habits), false)
            }
        }
        // Ilegible: se aparta y se arranca vacío, sin ejemplos que confundan
        // ni un guardado que pise el archivo.
        StoreRecovery.quarantine(url)
        return (HabitsDocument(habits: []), true)
    }

    private func writeToDisk() {
        let copia = document
        writer.schedule { try? JSONEncoder().encode(copia) }
    }

    /// Cambio local: se guarda y se avisa para subirlo.
    private func commit() {
        invalidate()
        writeToDisk()
        onLocalChange?()
    }

    /// Versión que llega de la nube: reemplaza todo, se guarda, y NO avisa —
    /// si avisara, volvería a subir lo mismo que acaba de bajar.
    func adoptRemote(_ remote: HabitsDocument) {
        // Llegó algo distinto: lo anotado para deshacer ya no vale.
        if remote != document { UndoCenter.shared.clear(self) }
        document = remote
        isUntrusted = false
        invalidate()
        writeToDisk()
        syncDiary()
    }

    // MARK: - Deshacer y restaurar

    /// Anota cómo volver a `antes`. Al deshacer se anota el camino de vuelta,
    /// así ⇧⌘Z rehace.
    private func registerUndo(_ name: String, restoring antes: HabitsDocument) {
        UndoCenter.shared.register(self, name: name) { store in
            let actual = store.document
            store.document = antes
            store.commit()
            store.registerUndo(name, restoring: actual)
            store.syncDiary()
        }
    }

    /// Reemplaza todo por una copia guardada. Cuenta como cambio local: se
    /// guarda y se sube.
    func restore(_ doc: HabitsDocument) {
        UndoCenter.shared.clear(self)
        document = doc
        isUntrusted = false
        commit()
        syncDiary()
    }

    // MARK: - Mutaciones

    private func index(of id: String) -> Int? {
        document.habits.firstIndex { $0.id == id }
    }

    func toggle(_ habitId: String, on day: String) {
        guard let i = index(of: habitId) else { return }
        let antes = document
        let estaba = document.habits[i].logs[day]?.completed == true
        if estaba {
            document.habits[i].logs.removeValue(forKey: day)
        } else {
            document.habits[i].logs[day] = HabitLog(date: day, completed: true)
        }
        commit()
        registerUndo(estaba ? "Desmarcar hábito" : "Marcar hábito", restoring: antes)
    }

    func setValue(_ value: Double, for habitId: String, on day: String) {
        guard let i = index(of: habitId) else { return }
        let antes = document
        defer { registerUndo("Cambiar valor", restoring: antes) }
        if value <= 0 {
            document.habits[i].logs.removeValue(forKey: day)
        } else {
            document.habits[i].logs[day] = HabitLog(
                date: day,
                completed: value >= document.habits[i].goal,
                value: value
            )
        }
        commit()
    }

    func markSkip(_ habitId: String, on day: String, status: LogStatus, reason: String? = nil) {
        guard let i = index(of: habitId) else { return }
        let trimmed = reason?.trimmingCharacters(in: .whitespacesAndNewlines)
        let antes = document
        defer { registerUndo("Marcar pausa", restoring: antes) }
        document.habits[i].logs[day] = HabitLog(
            date: day,
            completed: false,
            status: status,
            pauseReason: (trimmed?.isEmpty == false) ? trimmed : nil
        )
        commit()
    }

    /// Quita la pausa de ese día: el hábito vuelve a pedirse.
    func clearSkip(_ habitId: String, on day: String) {
        guard let i = index(of: habitId), document.habits[i].logs[day]?.isPaused == true else { return }
        let antes = document
        document.habits[i].logs.removeValue(forKey: day)
        commit()
        registerUndo("Quitar pausa", restoring: antes)
        // Lo que se cumple solo (Diario, WHOOP) vuelve a marcarse si toca.
        syncDiary()
        syncWhoop()
    }

    // MARK: - Día de mínimos

    /// Ya elegiste alguna vez qué hábitos son esenciales.
    var hasEssentials: Bool { habits.contains { $0.extras["essential"] != nil } }

    /// Guarda cuáles son los esenciales: los que se piden aun en un día malo.
    func setEssentials(_ ids: Set<String>) {
        var cambio = false
        for i in document.habits.indices where !document.habits[i].isArchived {
            let valor = JSONValue.bool(ids.contains(document.habits[i].id))
            if document.habits[i].extras["essential"] != valor {
                document.habits[i].extras["essential"] = valor
                cambio = true
            }
        }
        if cambio { commit() }
    }

    /// Hay al menos un hábito en pausa por día de mínimos.
    func isMinimumDay(on day: String) -> Bool {
        habits.contains { $0.logs[day]?.isMinimumPause == true }
    }

    /// Pone en descanso lo que no es esencial y sigue sin tocar. Lo ya hecho,
    /// lo ya pausado y lo que tiene un valor a medias se respeta. Un solo
    /// paso para deshacer.
    func startMinimumDay(on day: String) {
        let antes = document
        let fecha = HabitDay.formatter.date(from: day) ?? Date()
        var cambio = false
        for i in document.habits.indices {
            let h = document.habits[i]
            guard !h.isArchived, !h.isEssential, h.logs[day] == nil, !weeklyMet(h, on: fecha) else { continue }
            if let desde = h.since, day < desde { continue }
            document.habits[i].logs[day] = HabitLog(date: day, completed: false, status: .rest,
                                                    pauseReason: HabitLog.minimumReason)
            cambio = true
        }
        guard cambio else { return }
        commit()
        registerUndo("Día de mínimos", restoring: antes)
    }

    /// Vuelve al día normal: quita sólo las pausas que puso el día de mínimos.
    func endMinimumDay(on day: String) {
        let antes = document
        var cambio = false
        for i in document.habits.indices where document.habits[i].logs[day]?.isMinimumPause == true {
            document.habits[i].logs.removeValue(forKey: day)
            cambio = true
        }
        guard cambio else { return }
        commit()
        registerUndo("Volver al día normal", restoring: antes)
        syncDiary()
        syncWhoop()
    }

    func add(_ habit: Habit) {
        var habit = habit
        // Desde hoy: los días anteriores no lo pedían, así que no bajan.
        if habit.since == nil { habit.since = HabitDay.key(HabitDay.current()) }
        document.habits.append(habit)
        commit()
        syncDiary()
        syncWhoop()
    }

    var diaryHabit: Habit? { document.habits.first { $0.isDiary && !$0.isArchived } }

    /// Pone al día el hábito del diario: cumplido en los días con nota,
    /// desmarcado si la nota ya no está. Sólo toca las marcas que puso él
    /// (`auto`): una pausa o una marca hecha a mano se respetan.
    func syncDiary() {
        guard let dias = diaryDays?(),
              let i = document.habits.firstIndex(where: { $0.isDiary && !$0.isArchived }) else { return }
        let desde = document.habits[i].diarySince ?? ""
        var logs = document.habits[i].logs
        var cambio = false
        for dia in dias where dia >= desde {
            // La pausa de un día de mínimos cede si igual escribiste.
            if let l = logs[dia], l.completed || (l.isPaused && !l.isMinimumPause) { continue }
            var log = HabitLog(date: dia, completed: true)
            log.extras["auto"] = .string("diary")
            logs[dia] = log
            cambio = true
        }
        for (dia, l) in logs where l.extras["auto"]?.stringValue == "diary" && !dias.contains(dia) {
            logs.removeValue(forKey: dia)
            cambio = true
        }
        guard cambio else { return }
        document.habits[i].logs = logs
        commit()
    }

    /// Pone al día los hábitos que se cumplen con WHOOP: marcados los días en
    /// que el dato cumple la regla, desmarcados si deja de cumplirla. Igual
    /// que el Diario, sólo toca sus propias marcas (`auto`): lo marcado o
    /// pausado a mano se respeta, y un día sin dato no se toca.
    func syncWhoop() {
        guard let dias = whoopDays?(), !dias.isEmpty else { return }
        var habits = document.habits
        var cambio = false
        for i in habits.indices where !habits[i].isArchived {
            guard let regla = habits[i].whoopRule else { continue }
            let desde = habits[i].whoopSince ?? ""
            var logs = habits[i].logs
            for (dia, datos) in dias where dia >= desde {
                let cumple = regla.met(datos)
                let propia = logs[dia]?.extras["auto"]?.stringValue == "whoop"
                if cumple == true {
                    if logs[dia] == nil || logs[dia]?.isMinimumPause == true {
                        var log = HabitLog(date: dia, completed: true)
                        log.extras["auto"] = .string("whoop")
                        logs[dia] = log
                        cambio = true
                    }
                } else if cumple == false, propia {
                    logs.removeValue(forKey: dia)
                    cambio = true
                }
            }
            if logs != habits[i].logs { habits[i].logs = logs }
        }
        guard cambio else { return }
        document.habits = habits
        commit()
    }

    /// Pone o quita el pilar al que sirve un hábito.
    func setPillar(_ pillar: PillarId?, for habitId: String) {
        guard let i = index(of: habitId), document.habits[i].pillar != pillar else { return }
        document.habits[i].pillar = pillar
        commit()
    }

    /// Empezar de cero: se borran las marcas de todos los días y, si se pide,
    /// también los hábitos. Quien llama guarda antes una copia.
    func startOver(removingHabits: Bool) {
        if removingHabits {
            document.habits = []
        } else {
            let hoy = HabitDay.key(HabitDay.current())
            for i in document.habits.indices {
                document.habits[i].logs = [:]
                // El Diario vuelve a contar desde hoy. Si no, la siguiente
                // pasada volvía a marcar cada día viejo con nota y la racha
                // borrada reaparecía sola.
                if document.habits[i].isDiary {
                    document.habits[i].extras["diarySince"] = .string(hoy)
                }
            }
        }
        commit()
    }

    func remove(_ habitId: String) {
        guard index(of: habitId) != nil else { return }
        let antes = document
        document.habits.removeAll { $0.id == habitId }
        commit()
        registerUndo("Borrar hábito", restoring: antes)
    }

    /// Archivar saca el hábito de la lista y del anillo sin perder un solo
    /// día de su historial. Restaurarlo lo devuelve tal como estaba.
    func setArchived(_ archived: Bool, for habitId: String) {
        guard let i = index(of: habitId), document.habits[i].isArchived != archived else { return }
        let antes = document
        document.habits[i].archived = archived ? true : nil
        commit()
        registerUndo(archived ? "Archivar hábito" : "Restaurar hábito", restoring: antes)
        syncDiary()
    }

    /// Archivar varios de una vez (el modo foco): un solo deshacer los
    /// devuelve todos.
    func archive(_ ids: [String]) {
        let antes = document
        var cambió = false
        for id in ids {
            guard let i = index(of: id), !document.habits[i].isArchived else { continue }
            document.habits[i].archived = true
            cambió = true
        }
        guard cambió else { return }
        commit()
        registerUndo(ids.count == 1 ? "Archivar hábito" : "Archivar hábitos", restoring: antes)
        syncDiary()
    }

    /// Cambia nombre, ícono, color, eje o tipo. El historial y los campos que
    /// la nativa no conoce no se tocan: editar nunca borra nada.
    func update(_ edited: Habit) {
        guard let i = index(of: edited.id) else { return }
        var merged = edited
        merged.logs = document.habits[i].logs
        merged.unreadableLogs = document.habits[i].unreadableLogs
        merged.unreadableLogsValue = document.habits[i].unreadableLogsValue
        merged.extras = document.habits[i].extras
        // Los extras guardados mandan para no perder nada de la web, pero la
        // frecuencia sí la edita esta hoja, así que esa pasa por encima.
        merged.weeklyTarget = edited.weeklyTarget
        merged.pillar = edited.pillar
        merged.setDiary(edited.isDiary, since: HabitDay.key(HabitDay.current()))
        merged.setWhoop(edited.whoopRule, since: HabitDay.key(HabitDay.current()))
        merged.archived = document.habits[i].archived
        merged.isDemo = false
        document.habits[i] = merged
        commit()
        syncDiary()
        syncWhoop()
    }

    /// Mueve un hábito una posición arriba (-1) o abajo (+1).
    func move(_ habitId: String, by offset: Int) {
        guard let i = index(of: habitId), offset != 0 else { return }
        // El vecino es el siguiente hábito a la vista: los archivados siguen
        // en la lista y antes un paso podía cambiarse con uno que no se ve.
        let paso = offset > 0 ? 1 : -1
        var j = i + paso
        while document.habits.indices.contains(j), document.habits[j].isArchived { j += paso }
        guard document.habits.indices.contains(j) else { return }
        document.habits.swapAt(i, j)
        commit()
    }

    /// Suelta un hábito arrastrado en el lugar de otro.
    func move(_ habitId: String, onto targetId: String) {
        guard habitId != targetId,
              let from = index(of: habitId),
              let to = index(of: targetId) else { return }
        let habit = document.habits.remove(at: from)
        document.habits.insert(habit, at: to)
        commit()
    }

    // MARK: - Congruencia

    /// Porcentaje de congruencia del día. Devuelve -1 cuando el día entero está
    /// en pausa (no es 0%: es "no aplica"), igual que `getCongruence` en la web.
    func congruence(on day: String) -> Int {
        // Leer `habits` deja anotado que la vista depende del documento,
        // aunque la respuesta salga de lo ya calculado.
        guard !habits.isEmpty else { return 0 }
        if let listo = derived.congruence[day] { return listo }
        let valor = computeCongruence(on: day)
        derived.congruence[day] = valor
        return valor
    }

    private func computeCongruence(on day: String) -> Int {
        var completed = 0
        var applicable = 0
        var hasAnyLog = false
        var cubiertos = 0

        let date = HabitDay.formatter.date(from: day) ?? Date()
        for habit in habits {
            let log = habit.logs[day]
            if log != nil { hasAnyLog = true }
            if log?.isPaused == true { continue }
            // Un día anterior a que el hábito existiera no lo pedía. Si ese
            // día tiene una marca (la pusiste hacia atrás), sí cuenta.
            if log == nil, let desde = habit.since, day < desde { continue }
            // Un hábito semanal que ya llegó a su mínimo sale del cálculo:
            // no se cumplió hoy, pero tampoco se está faltando a nada. Si
            // contara como pendiente, cumplir el objetivo bajaría el anillo.
            if habit.weeklyTarget != nil, log?.completed != true,
               weeklyMet(habit, on: date) { cubiertos += 1; continue }
            applicable += 1
            if log?.completed == true { completed += 1 }
        }

        // Sin marcas y sin nada que pedir porque lo semanal ya está cubierto:
        // no es un día en cero, es un día que no pedía nada. No corta la racha.
        if !hasAnyLog { return applicable == 0 && cubiertos > 0 ? -1 : 0 }
        if applicable == 0 { return -1 }
        return Int((Double(completed) / Double(applicable) * 100).rounded())
    }

    /// Días consecutivos con algo de congruencia, mirando hasta un año atrás.
    func streak(endingOn day: Date = HabitDay.current()) -> Int {
        let clave = HabitDay.key(day)
        _ = habits.count
        if let listo = derived.streak[clave] { return listo }
        var count = 0
        let today = congruence(on: clave)
        if today > 0 || today == -1 { count += 1 }

        for i in 1...365 {
            let c = congruence(on: HabitDay.key(HabitDay.adding(-i, to: day)))
            if c > 0 || c == -1 { count += 1 } else { break }
        }
        derived.streak[clave] = count
        return count
    }

    func level(for streak: Int) -> Int {
        switch streak {
        case 365...: return 6
        case 200...: return 5
        case 60...:  return 4
        case 30...:  return 3
        case 14...:  return 2
        default:     return 1
        }
    }

    /// Días congruentes dentro del arco de 90 días.
    func ninetyDayCongruentDays(endingOn day: Date = HabitDay.current()) -> Int {
        let clave = HabitDay.key(day)
        _ = habits.count
        if let listo = derived.ninety[clave] { return listo }
        let valor = (0..<90).reduce(into: 0) { acc, i in
            let c = congruence(on: HabitDay.key(HabitDay.adding(-i, to: day)))
            if c > 0 || c == -1 { acc += 1 }
        }
        derived.ninety[clave] = valor
        return valor
    }

    // MARK: - Hábitos con mínimo semanal

    /// El lunes de la semana de `day`, con el mismo corte de las 5 de la
    /// mañana que usa el resto de la app.
    static func weekStart(of day: Date) -> Date {
        // En Foundation el domingo es 1 y el lunes 2; queremos que la semana
        // empiece el lunes, así que corremos hacia atrás lo que haga falta.
        let weekday = Calendar.current.component(.weekday, from: day)
        return HabitDay.adding(-((weekday + 5) % 7), to: day)
    }

    /// Veces que se cumplió el hábito en la semana de `day`.
    func weekCount(for habit: Habit, on day: Date = HabitDay.current()) -> Int {
        weekKeys(of: day).reduce(into: 0) { acc, key in
            if habit.logs[key]?.completed == true { acc += 1 }
        }
    }

    /// Las siete fechas de la semana de `day`, de lunes a domingo. Se arman
    /// una vez por día: antes cada hábito formateaba las siete en cada lectura.
    private func weekKeys(of day: Date) -> [String] {
        let clave = HabitDay.key(day)
        if let listo = derived.weekKeys[clave] { return listo }
        let monday = Self.weekStart(of: day)
        let keys = (0..<7).map { HabitDay.key(HabitDay.adding($0, to: monday)) }
        derived.weekKeys[clave] = keys
        return keys
    }

    /// Los últimos siete días hasta `day`, del más viejo al más reciente.
    private func lastSevenKeys(endingOn day: Date) -> [String] {
        let clave = HabitDay.key(day)
        if let listo = derived.lastSeven[clave] { return listo }
        let keys = (0..<7).reversed().map { HabitDay.key(HabitDay.adding(-$0, to: day)) }
        derived.lastSeven[clave] = keys
        return keys
    }

    /// El mínimo de la semana ya está cubierto. A partir de acá el hábito deja
    /// de pedirse: ni cuenta como pendiente ni como cumplido del día.
    func weeklyMet(_ habit: Habit, on day: Date = HabitDay.current()) -> Bool {
        guard let target = habit.weeklyTarget else { return false }
        return weekCount(for: habit, on: day) >= target
    }

    /// Los últimos 7 días de un hábito, del más viejo al más reciente.
    func weekDots(for habit: Habit, endingOn day: Date = HabitDay.current()) -> [Bool] {
        lastSevenKeys(endingOn: day).map { habit.logs[$0]?.completed == true }
    }

    /// Los últimos 7 días del día completo: hubo congruencia o no.
    func congruenceWeekDots(endingOn day: Date = HabitDay.current()) -> [Bool] {
        lastSevenKeys(endingOn: day).map { congruence(on: $0) > 0 }
    }

    // MARK: - Datos de ejemplo (sólo en el primer arranque, sin cuenta)

    static let seed: [Habit] = [
        Habit(id: "1", title: "ENTRENAR", subtitle: "Ejemplo: hábito físico diario",
              type: .boolean, goal: 1, unit: nil, color: "#fbbf24", icon: "💪",
              identityAxis: .physical, logs: [:], isDemo: true),
        Habit(id: "2", title: "ALIMENTACIÓN IDEAL", subtitle: "Ejemplo: hábito de salud",
              type: .boolean, goal: 1, unit: nil, color: "#34d399", icon: "⭐",
              identityAxis: .physical, logs: [:], isDemo: true),
        Habit(id: "3", title: "LECTURA", subtitle: "Ejemplo: hábito de crecimiento",
              type: .numeric, goal: 30, unit: "min", color: "#60a5fa", icon: "📚",
              identityAxis: .growth, logs: [:], isDemo: true)
    ]
}
