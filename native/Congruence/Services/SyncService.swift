import Foundation
import Observation
import CryptoKit

/// Sincroniza `habits_data` y `finances_data` con Supabase siguiendo las reglas
/// de la web (src/features/sync/SupabaseSync.tsx), más algunas de seguridad:
///
/// 1. Nunca sube nada antes de haber bajado con éxito. Si la lectura falla o no
///    se entiende, no se escribe: un error nunca puede pisar la cuenta.
/// 2. Al entrar con la cuenta gana lo más reciente, documento por documento:
///    la hora de escritura del archivo local contra `updated_at` de la nube.
///    Antes de decidir, los tres documentos locales se copian a
///    backups/antes-de-entrar-…, así que lo que pierda no se pierde de verdad.
///
///    Antes la nube mandaba siempre. Eso tenía sentido cuando la app nativa
///    estaba vacía; con días de trabajo en el Mac y una nube de hace meses,
///    entrar habría pisado todo lo nuevo con lo viejo.
/// 3. Hábitos y tareas: sin cambios locales se adopta la nube. Con cambios
///    locales, antes de subir se vuelve a leer la nube y se fusionan las tres
///    copias (lo último que coincidió, lo de acá y lo de allá; ver
///    `JSONMerge`): un hábito marcado en el iPhone y una tarea agregada en la
///    Mac sobreviven los dos, y lo que escribe el servidor (Trello) no se
///    pisa. Subirlos no toca `updated_at`.
/// 4. Finanzas, igual que la web: "el último que editó gana", comparando la
///    hora de la última edición local contra `updated_at` de la nube. Al subir
///    se sella `updated_at`, como hace cualquier dispositivo con la web.
/// 5. Antes de subir finanzas se vuelve a leer la nube y se suman los gastos
///    que no conocemos — los que tu Atajo de iPhone escribe directo en la base —
///    salvo los que borraste acá.
/// 6. Tareas y notas (`tasks_data`) van como los hábitos: sin tocar
///    `updated_at`.
/// 7. Los pilares viven en `stats_data.pillars`, al lado de los `checkIns` de
///    la web, que acá no se tocan. Antes de subir se vuelve a leer la columna:
///    se conserva todo lo demás y los cierres y revisiones se suman a los de
///    la nube en vez de pisarlos.
/// 8. Cada versión distinta que baja se guarda en
///    Application Support/Congruence/backups (las últimas 20 de cada una).
@MainActor
@Observable
final class SyncService {
    enum Status: Equatable {
        case signedOut
        case syncing
        case synced(Date)
        case error(String)
    }

    private(set) var status: Status
    /// Cuántas sincronizaciones seguidas fallaron, y cuándo salió bien la
    /// última. Un fallo suelto no es noticia; varios seguidos sí.
    private(set) var failureStreak = 0
    private(set) var lastSuccess: Date?

    private func markSynced() {
        let ahora = Date()
        failureStreak = 0
        lastSuccess = ahora
        status = .synced(ahora)
    }

    private func markFailed(_ error: Error) {
        failureStreak += 1
        status = .error(Self.describe(error))
    }

    private let habits: HabitStore
    private let finances: FinanceStore
    private let tasks: DiaryStore
    private let pillars: PillarStore
    /// Opcional: quien arma la app lo engancha después de crear el servicio.
    var whoop: WhoopStore?
    /// Peso, medidas y alimentación: viajan en `stats_data.body`.
    var body: BodyStore? {
        didSet { body?.onLocalChange = { [weak self] in Self.onMain { self?.bodyChanged() } } }
    }
    private var bodyPending: Bool {
        get { defaults.bool(forKey: "sync.body.pending") }
        set { defaults.set(newValue, forKey: "sync.body.pending") }
    }
    private func bodyChanged() {
        guard auth.isSignedIn else { return }
        bodyPending = true
        schedulePush()
    }
    /// Mezcla lo de la nube con lo de acá, entrada por entrada. Si acá hay
    /// algo que la nube no tiene, queda pendiente de subir.
    private func applyBody(_ stats: [String: JSONValue]?) {
        guard let body else { return }
        let remote = BodyDocument(json: stats?["body"]) ?? .empty
        let merged = BodyDocument.merged(local: body.document, remote: remote)
        body.adoptRemote(merged)
        if merged != remote { bodyPending = true }
    }
    private let auth: AuthService

    private var hasPulled = false
    private var pushTask: Task<Void, Never>?
    private var isPushing = false
    /// La bajada en curso. Volver a la app, el reloj de cada minuto y el
    /// arranque piden bajar casi a la vez: se espera a la que ya está en vez
    /// de lanzar otra en paralelo.
    private var pullTask: Task<Void, Never>?
    /// Sube con cada escritura en la nube (y al cambiar de cuenta). Una bajada
    /// que leyó antes de esa escritura trae datos viejos: se descarta.
    private var writeGeneration = 0

    // MARK: Estado persistido

    private let defaults = UserDefaults.standard

    private var habitsPending: Bool {
        get { defaults.bool(forKey: "sync.pendingLocal") }
        set { defaults.set(newValue, forKey: "sync.pendingLocal") }
    }
    private var habitsLastHash: String? {
        get { defaults.string(forKey: "sync.lastHash") }
        set { defaults.set(newValue, forKey: "sync.lastHash") }
    }
    private var tasksPending: Bool {
        get { defaults.bool(forKey: "sync.tasks.pending") }
        set { defaults.set(newValue, forKey: "sync.tasks.pending") }
    }
    private var tasksLastHash: String? {
        get { defaults.string(forKey: "sync.tasks.lastHash") }
        set { defaults.set(newValue, forKey: "sync.tasks.lastHash") }
    }
    private var pillarsPending: Bool {
        get { defaults.bool(forKey: "sync.pillars.pending") }
        set { defaults.set(newValue, forKey: "sync.pillars.pending") }
    }
    private var pillarsLastHash: String? {
        get { defaults.string(forKey: "sync.pillars.lastHash") }
        set { defaults.set(newValue, forKey: "sync.pillars.lastHash") }
    }
    // Lo último que esta app y la nube tuvieron igual, por documento. Es la
    // tercera copia de la fusión; va a disco para sobrevivir un cierre con
    // cambios sin subir.
    private func baseURL(_ name: String) -> URL {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Congruence", isDirectory: true)
        return dir.appendingPathComponent("sync-base-\(name).json")
    }
    private func loadBase(_ name: String) -> JSONValue? {
        guard let data = try? Data(contentsOf: baseURL(name)) else { return nil }
        return try? JSONDecoder().decode(JSONValue.self, from: data)
    }
    /// La base de finanzas se guarda también en memoria: antes cada bajada
    /// (una por minuto) la leía del disco para compararla.
    private var financesBaseCache: JSONValue?
    /// La huella de lo último que se adoptó de la nube tal cual. Sólo en
    /// memoria: al abrir la app la primera bajada compara todo, como antes.
    private var financesAdoptedHash: String?
    /// Igual para WHOOP, que trae 90 días y casi nunca cambia de un minuto a otro.
    private var whoopAdoptedHash: String?
    private var financesBaseLoaded = false
    private func financesBaseValue() -> JSONValue? {
        if !financesBaseLoaded {
            financesBaseCache = loadBase("finances")
            financesBaseLoaded = true
        }
        return financesBaseCache
    }
    private func financesBase() -> FinancesDocument? {
        guard case .object(let raw)? = financesBaseValue() else { return nil }
        return FinancesDocument(raw: raw)
    }
    private func saveFinancesBase(_ value: JSONValue?) {
        financesBaseCache = value
        financesBaseLoaded = true
        saveBase("finances", value)
    }
    private func saveBase(_ name: String, _ value: JSONValue?) {
        guard let value, let data = try? JSONEncoder().encode(value) else {
            try? FileManager.default.removeItem(at: baseURL(name))
            return
        }
        try? data.write(to: baseURL(name), options: .atomic)
    }

    private var financesPending: Bool {
        get { defaults.bool(forKey: "sync.fin.pending") }
        set { defaults.set(newValue, forKey: "sync.fin.pending") }
    }
    /// Milisegundos, como `finance_local_edit_at` en la web.
    private var financesLocalEditAt: Double {
        get { defaults.double(forKey: "sync.fin.localEditAt") }
        set { defaults.set(newValue, forKey: "sync.fin.localEditAt") }
    }
    private var financesForceApplied: Double {
        get { defaults.double(forKey: "sync.fin.forceApplied") }
        set { defaults.set(newValue, forKey: "sync.fin.forceApplied") }
    }

    init(habits: HabitStore, finances: FinanceStore, tasks: DiaryStore, pillars: PillarStore, auth: AuthService) {
        self.habits = habits
        self.finances = finances
        self.tasks = tasks
        self.pillars = pillars
        self.auth = auth
        self.status = auth.isSignedIn ? .syncing : .signedOut
        habits.onLocalChange = { [weak self] in Self.onMain { self?.habitsChanged() } }
        finances.onLocalChange = { [weak self] in Self.onMain { self?.financesChanged() } }
        tasks.onLocalChange = { [weak self] in Self.onMain { self?.tasksChanged() } }
        pillars.onLocalChange = { [weak self] in Self.onMain { self?.pillarsChanged() } }
    }

    /// Los stores avisan desde la interfaz, o sea desde el hilo principal: ahí
    /// el aviso corre en el acto. Con un salto de por medio, una bajada que ya
    /// venía en camino podía ver "nada pendiente" y pisar lo recién escrito.
    nonisolated private static func onMain(_ work: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { work() }
        } else {
            Task { @MainActor in work() }
        }
    }

    // MARK: - Ciclo

    func refresh() async {
        guard auth.isSignedIn else { status = .signedOut; return }
        if let enCurso = pullTask {
            await enCurso.value
            return
        }
        await runPull(firstLogin: false)
    }

    /// Una bajada a la vez.
    private func runPull(firstLogin: Bool) async {
        let tarea = Task { [weak self] in
            guard let self else { return }
            await self.pull(adoptUnconditionally: false, firstLogin: firstLogin)
        }
        pullTask = tarea
        await tarea.value
        if pullTask == tarea { pullTask = nil }
    }

    func didSignIn() async {
        // Si había una bajada de la sesión anterior, que termine antes de
        // reiniciar el estado; lo que traiga ya no vale.
        while let enCurso = pullTask { await enCurso.value }
        writeGeneration += 1
        financesAdoptedHash = nil
        whoopAdoptedHash = nil
        backupLocalBeforeSignIn()
        habitsPending = false
        habitsLastHash = nil
        financesPending = false
        tasksPending = false
        tasksLastHash = nil
        pillarsPending = false
        pillarsLastHash = nil
        saveBase("habits", nil)
        saveBase("tasks", nil)
        saveFinancesBase(nil)
        finances.clearTombstones()
        hasPulled = false
        await runPull(firstLogin: true)
    }

    /// Copia los tres documentos locales, tal cual, antes del primer login.
    private func backupLocalBeforeSignIn() {
        let sello = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let carpeta = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Congruence/backups/antes-de-entrar-\(sello)", isDirectory: true)
        try? FileManager.default.createDirectory(at: carpeta, withIntermediateDirectories: true)
        habits.backupFile(to: carpeta)
        tasks.backupFile(to: carpeta)
        pillars.backupFile(to: carpeta)
        finances.backupFile(to: carpeta)
    }

    /// En el primer login, un documento local escrito después de la última
    /// escritura de la nube gana: se queda y se sube.
    private func localIsNewer(_ fecha: Date?, than nubeMs: Double) -> Bool {
        guard let fecha else { return false }
        return fecha.timeIntervalSince1970 * 1000 > nubeMs
    }

    func signOut() {
        pushTask?.cancel()
        auth.signOut()
        hasPulled = false
        habitsPending = false
        financesPending = false
        tasksPending = false
        pillarsPending = false
        status = .signedOut
    }

    private func habitsChanged() {
        // Con el archivo local ilegible no hay nada propio que subir: lo que
        // hay en memoria está vacío y fusionarlo borraría la nube.
        guard auth.isSignedIn, !habits.isUntrusted else { return }
        habitsPending = true
        schedulePush()
    }

    private func tasksChanged() {
        guard auth.isSignedIn, !tasks.isUntrusted else { return }
        tasksPending = true
        schedulePush()
    }

    private func pillarsChanged() {
        guard auth.isSignedIn, !pillars.isUntrusted else { return }
        pillarsPending = true
        schedulePush()
    }

    private func financesChanged() {
        guard auth.isSignedIn, !finances.isUntrusted else { return }
        financesPending = true
        // Se sella la edición ya, igual que la web: si la app se cierra o se
        // recarga antes de subir, esta edición sigue ganando contra la nube.
        financesLocalEditAt = Date().timeIntervalSince1970 * 1000
        schedulePush()
    }

    private func schedulePush() {
        pushTask?.cancel()
        pushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.push()
        }
    }

    // MARK: - Bajar

    private func pull(adoptUnconditionally force: Bool, firstLogin: Bool = false) async {
        status = .syncing
        do {
            // Si mientras se leía la nube terminó una subida, lo leído es de
            // antes de esa subida: adoptarlo desharía lo recién hecho. Se
            // vuelve a leer (pocas veces: si no para, lo hará la próxima).
            var leida: Row?
            var limpia = false
            for _ in 0..<3 {
                let generacion = writeGeneration
                let t = Perf.now()
                leida = try await fetchRow(columns: "habits_data,finances_data,tasks_data,stats_data,updated_at")
                Perf.note("bajada: red + leer", since: t)
                if generacion == writeGeneration { limpia = true; break }
            }
            guard limpia else {
                // No se consiguió una lectura limpia: no se toca nada.
                markSynced()
                return
            }
            guard let row = leida else {
                try await insertEmptyRow()
                habits.trustLocal(); tasks.trustLocal(); finances.trustLocal(); pillars.trustLocal()
                hasPulled = true
                habitsPending = true
                financesPending = true
                tasksPending = true
                pillarsPending = !pillars.document.isBlank
                await push()
                return
            }
            hasPulled = true

            if firstLogin {
                // Lo pendiente no se adopta: se queda y se sube.
                habitsPending = localIsNewer(habits.lastLocalWrite, than: row.updatedAt)
                tasksPending = localIsNewer(tasks.lastLocalWrite, than: row.updatedAt)
                // Pilares sin nada escrito no son trabajo local: no pisan los de la nube.
                pillarsPending = !pillars.document.isBlank
                    && localIsNewer(pillars.lastLocalWrite, than: row.updatedAt)
                if localIsNewer(finances.lastLocalWrite, than: row.updatedAt),
                   let fecha = finances.lastLocalWrite {
                    financesPending = true
                    financesLocalEditAt = fecha.timeIntervalSince1970 * 1000
                } else {
                    financesLocalEditAt = 0
                }
            }

            // Un documento local ilegible nunca gana: se repone con la nube.
            if habits.isUntrusted { habitsPending = false }
            if tasks.isUntrusted { tasksPending = false }
            if pillars.isUntrusted { pillarsPending = false }
            if finances.isUntrusted { financesPending = false; financesLocalEditAt = 0 }

            let tAplicar = Perf.now()
            defer { Perf.note("bajada: aplicar", since: tAplicar) }
            applyHabits(row, force: force)
            applyFinances(row, force: force)
            applyTasks(row, force: force)
            applyPillars(row, force: force)
            applyBody(row.stats)
            // WHOOP llega dentro de `stats_data`; la app sólo lo lee.
            if row.whoopHash == nil || row.whoopHash != whoopAdoptedHash {
                whoop?.adopt(row.stats?["whoop"])
                whoopAdoptedHash = row.whoopHash
            }

            if habitsPending || financesPending || tasksPending || pillarsPending || bodyPending {
                await push()
            } else {
                markSynced()
            }
        } catch {
            markFailed(error)
        }
    }

    private func applyHabits(_ row: Row, force: Bool) {
        guard let remote = row.habits else {
            habits.trustLocal()
            habitsPending = true   // la nube no tiene hábitos: subimos los locales
            return
        }
        let hash = row.habitsHash ?? Self.hash(remote)
        if force || !habitsPending {
            let cambio = force || hash != habitsLastHash || habits.isUntrusted
            habitsLastHash = hash
            // Antes de adoptar: al adoptar, el hábito del Diario puede marcar
            // días con nota. Eso es un cambio local y tiene que quedar
            // pendiente; apagándolo después, esas marcas nunca se subían.
            habitsPending = false
            // La base sólo se reescribe si la nube cambió (o si falta).
            if cambio || !FileManager.default.fileExists(atPath: baseURL("habits").path) {
                saveBase("habits", try? Self.jsonValue(remote))
            }
            if cambio { habits.adoptRemote(remote) }
        }
    }

    private func applyTasks(_ row: Row, force: Bool) {
        guard let remote = row.tasks else {
            tasks.trustLocal()
            tasksPending = true   // la nube no tiene tareas: subimos las locales
            return
        }
        let hash = row.tasksHash ?? Self.hash(remote)
        if force || !tasksPending {
            let cambio = force || hash != tasksLastHash || tasks.isUntrusted
            tasksLastHash = hash
            tasksPending = false
            if cambio || !FileManager.default.fileExists(atPath: baseURL("tasks").path) {
                saveBase("tasks", remote.json)
            }
            if cambio { tasks.adoptRemote(remote) }
        }
    }

    private func applyPillars(_ row: Row, force: Bool) {
        guard let remote = Self.pillars(in: row.stats) else {
            // La nube todavía no tiene pilares: si acá hay algo escrito, se sube.
            pillars.trustLocal()
            if !pillars.document.isBlank { pillarsPending = true }
            return
        }
        let hash = Self.hash(remote)
        if force || !pillarsPending {
            let cambio = force || hash != pillarsLastHash || pillars.isUntrusted
            pillarsLastHash = hash
            pillarsPending = false
            if cambio { pillars.adoptRemote(remote) }
        }
    }

    /// Los pilares dentro de `stats_data`, si están y se entienden.
    private static func pillars(in stats: [String: JSONValue]?) -> PillarsDocument? {
        guard let crudo = stats?["pillars"], case .object = crudo,
              let data = try? JSONEncoder().encode(crudo) else { return nil }
        return try? JSONDecoder().decode(PillarsDocument.self, from: data)
    }

    private func applyFinances(_ row: Row, force: Bool) {
        guard let remote = row.finances else {
            finances.trustLocal()
            financesPending = true
            return
        }
        let remoteForceAt = remote.forceAdoptAt
        let mustForce = remoteForceAt > financesForceApplied
        let doForce = force || mustForce
        // 1 ms de tolerancia: la nube guarda la hora truncada al milisegundo y acá
        // tiene decimales; sin margen, la nativa se creería siempre más nueva y
        // volvería a subir en cada apertura.
        let localAhead = !doForce && !finances.isUntrusted
            && (financesPending || financesLocalEditAt > row.updatedAt + 1)

        if doForce {
            finances.clearTombstones()
            if mustForce { financesForceApplied = remoteForceAt }
        }

        if localAhead {
            // Hay cambios sin subir: se mezclan con lo de la nube parte por
            // parte. Lo que otro dispositivo agregó, cambió o borró se toma;
            // si los dos tocaron lo mismo, gana lo de acá.
            let merged = FinancesDocument.merged(base: financesBase(), local: finances.document,
                                                 remote: remote, deleted: finances.deletedExpenseIds)
            if merged != finances.document { finances.adoptRemote(merged) }
            financesPending = true
            financesAdoptedHash = nil
        } else if !doForce, !finances.isUntrusted, let hash = row.financesHash,
                  hash == financesAdoptedHash {
            // La nube no cambió desde la última vez que se adoptó y acá no hay
            // nada pendiente: no hace falta comparar el documento entero. Es
            // el caso de casi todas las bajadas de cada minuto.
            financesLocalEditAt = row.updatedAt
            financesPending = false
        } else {
            // La base es lo que los dos lados tienen igual: lo recién bajado.
            if financesBaseValue() != remote.json { saveFinancesBase(remote.json) }
            finances.adoptRemote(remote)
            financesAdoptedHash = row.financesHash
            financesLocalEditAt = row.updatedAt
            financesPending = false
        }
    }

    // MARK: - Subir

    private func push() async {
        guard auth.isSignedIn, hasPulled,
              habitsPending || financesPending || tasksPending || pillarsPending || bodyPending, !isPushing else { return }
        isPushing = true
        defer { isPushing = false }
        status = .syncing
        let tSubir = Perf.now()
        defer { Perf.note("subida completa (con red)", since: tSubir) }

        // Un documento cuyo archivo local no se pudo leer no se sube nunca:
        // espera a que una bajada lo reponga.
        let sendHabits = habitsPending && !habits.isUntrusted
        let sendFinances = financesPending && !finances.isUntrusted
        let sendTasks = tasksPending && !tasks.isUntrusted
        let sendPillars = pillarsPending && !pillars.isUntrusted
        let sendBody = bodyPending && body != nil
        guard sendHabits || sendFinances || sendTasks || sendPillars || sendBody else {
            markSynced()
            return
        }
        let habitsBefore = habits.document
        let tasksBefore = tasks.document
        var habitsDoc = habitsBefore
        var tasksDoc = tasksBefore
        let pillarsBefore = pillars.document
        var pillarsDoc = pillarsBefore
        let bodyBefore = self.body?.document
        var bodyDoc = bodyBefore

        do {
            var body: [String: JSONValue] = [:]
            if sendHabits || sendTasks {
                // Releer la nube justo antes de escribir y fusionar: lo que
                // cambió allá desde la última vez no se pisa.
                let columnas = [sendHabits ? "habits_data" : nil, sendTasks ? "tasks_data" : nil]
                    .compactMap { $0 }.joined(separator: ",")
                let fresh = try await fetchRow(columns: columnas)
                if sendHabits {
                    var merged = try Self.jsonValue(habitsDoc)
                    if let remote = fresh?.habits {
                        merged = JSONMerge.threeWay(base: loadBase("habits"), local: merged,
                                                    remote: try Self.jsonValue(remote))
                        habitsDoc = try JSONDecoder().decode(HabitsDocument.self, from: JSONEncoder().encode(merged))
                    }
                    body["habits_data"] = try Self.jsonValue(habitsDoc)
                }
                if sendTasks {
                    if let remote = fresh?.tasks,
                       case let .object(merged) = JSONMerge.threeWay(base: loadBase("tasks"), local: tasksDoc.json,
                                                                    remote: remote.json) {
                        tasksDoc = DiaryDocument(raw: merged)
                    }
                    body["tasks_data"] = tasksDoc.json
                }
            }

            if sendPillars || sendBody {
                // Releer `stats_data` justo antes de escribir: los `checkIns`,
                // WHOOP y lo que la web guarde ahí se conservan tal cual, y los
                // cierres y revisiones de otro dispositivo se suman a los de acá.
                var stats = try await fetchRow(columns: "stats_data")?.stats ?? [:]
                if sendPillars {
                    if let remote = Self.pillars(in: stats) {
                        pillarsDoc = PillarsDocument.merged(local: pillarsDoc, remote: remote)
                    }
                    stats["pillars"] = try Self.jsonValue(pillarsDoc)
                }
                if sendBody, let local = bodyDoc {
                    let merged = BodyDocument.merged(local: local, remote: BodyDocument(json: stats["body"]) ?? .empty)
                    bodyDoc = merged
                    stats["body"] = merged.json
                }
                body["stats_data"] = .object(stats)
            }

            let financesBefore = finances.document
            var financesDoc = financesBefore
            let stamp = Date()
            if sendFinances {
                // Releer la nube justo antes de escribir, para no perder gastos
                // que llegaron por otro lado desde la última bajada.
                if let row = try await fetchRow(columns: "finances_data"), let remote = row.finances {
                    financesDoc = FinancesDocument.merged(base: financesBase(), local: financesDoc,
                                                          remote: remote, deleted: finances.deletedExpenseIds)
                }
                financesDoc.raw.removeValue(forKey: "_forceAdoptAt")
                body["finances_data"] = financesDoc.json
                body["updated_at"] = .string(Self.iso(stamp))
            }

            // En qué zona horaria vive este dispositivo: el conector de Claude la
            // usa para saber qué día es "hoy" aquí, y no en otro país.
            if !body.isEmpty { body["tz"] = .string(TimeZone.current.identifier) }
            try await writeRow(body)
            // Cualquier bajada que haya leído antes de este punto quedó vieja.
            writeGeneration += 1

            if sendHabits {
                habitsLastHash = Self.hash(habitsDoc)
                saveBase("habits", body["habits_data"])
                // Si editaste algo mientras subía, eso queda pendiente y no se pisa:
                // la próxima subida lo fusiona contra esta base.
                if habits.document == habitsBefore {
                    // Primero se apaga: adoptar puede marcar el hábito del
                    // Diario, y esa marca tiene que quedar pendiente.
                    habitsPending = false
                    if habitsDoc != habitsBefore { habits.adoptRemote(habitsDoc) }
                }
            }
            if sendTasks {
                tasksLastHash = Self.hash(tasksDoc)
                saveBase("tasks", tasksDoc.json)
                if tasks.document == tasksBefore {
                    tasksPending = false
                    if tasksDoc != tasksBefore { tasks.adoptRemote(tasksDoc) }
                }
            }
            if sendPillars {
                pillarsLastHash = Self.hash(pillarsDoc)
                // Si editaste algo mientras subía, eso queda pendiente y no se pisa.
                if pillars.document == pillarsBefore {
                    pillars.adoptRemote(pillarsDoc)
                    pillarsPending = false
                }
            }
            if sendBody, let bodyDoc, self.body?.document == bodyBefore {
                // Si anotaste algo mientras subía, eso queda pendiente.
                self.body?.adoptRemote(bodyDoc)
                bodyPending = false
            }
            if sendFinances {
                saveFinancesBase(body["finances_data"])
                // Si editaste algo mientras subía, eso queda pendiente y no se pisa.
                if finances.document == financesBefore {
                    if financesDoc != financesBefore { finances.adoptRemote(financesDoc) }
                    finances.clearTombstones()
                    financesPending = false
                }
                financesLocalEditAt = stamp.timeIntervalSince1970 * 1000
            }
            markSynced()
            if habitsPending || financesPending || tasksPending || pillarsPending || bodyPending { schedulePush() }
        } catch {
            markFailed(error)
        }
    }

    // MARK: - REST

    private struct Row: @unchecked Sendable {
        var habits: HabitsDocument?
        var finances: FinancesDocument?
        var tasks: DiaryDocument?
        /// `stats_data` tal cual, sin interpretar: acá sólo importan los pilares.
        var stats: [String: JSONValue]?
        /// `updated_at` en milisegundos (0 si no hay).
        var updatedAt: Double
        /// Las huellas de lo bajado, calculadas junto con la lectura (fuera
        /// del hilo de la pantalla): así aplicar no vuelve a codificar todo.
        var habitsHash: String?
        var financesHash: String?
        var tasksHash: String?
        var whoopHash: String?
    }

    private func fetchRow(columns: String) async throws -> Row? {
        let data = try await request("GET", query: "select=\(columns)")
        // Leer, interpretar, sacar huellas y respaldar es lo más pesado de
        // cada bajada (una por minuto y al volver a la ventana). Antes corría
        // en el hilo de la pantalla y se sentía como un tirón; ahora va aparte.
        return try await Task.detached(priority: .userInitiated) {
            try Self.parseRow(data)
        }.value
    }

    nonisolated private static func parseRow(_ data: Data) throws -> Row? {
        let tLeer = Perf.now()
        defer { Perf.note("bajada: interpretar y respaldar (\(data.count / 1024) KB, aparte)", since: tLeer) }
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let row = rows.first else { return nil }

        var out = Row(habits: nil, finances: nil, tasks: nil, stats: nil, updatedAt: 0)

        if let raw = row["habits_data"] as? [String: Any], !raw.isEmpty {
            let json = try JSONSerialization.data(withJSONObject: raw)
            let doc = try JSONDecoder().decode(HabitsDocument.self, from: json)
            let hash = Self.hash(doc)
            backup(json, name: "habits", hash: hash)
            out.habits = doc
            out.habitsHash = hash
        }
        if let raw = row["finances_data"] as? [String: Any], !raw.isEmpty {
            let json = try JSONSerialization.data(withJSONObject: raw)
            let doc = try JSONDecoder().decode(FinancesDocument.self, from: json)
            let hash = Self.hash(doc)
            backup(json, name: "finances", hash: hash)
            out.finances = doc
            out.financesHash = hash
        }
        if let raw = row["tasks_data"] as? [String: Any], !raw.isEmpty {
            let json = try JSONSerialization.data(withJSONObject: raw)
            let doc = try JSONDecoder().decode(DiaryDocument.self, from: json)
            let hash = Self.hash(doc)
            backup(json, name: "tasks", hash: hash)
            out.tasks = doc
            out.tasksHash = hash
        }
        if let raw = row["stats_data"] as? [String: Any] {
            let json = try JSONSerialization.data(withJSONObject: raw)
            out.stats = try JSONDecoder().decode([String: JSONValue].self, from: json)
            if raw["pillars"] != nil { backup(json, name: "stats", hash: Self.hash(out.stats)) }
            if let whoop = out.stats?["whoop"] { out.whoopHash = Self.hash(whoop) }
        }
        if let stamp = row["updated_at"] as? String {
            out.updatedAt = (Self.parseISO(stamp)?.timeIntervalSince1970 ?? 0) * 1000
        }
        return out
    }

    private func writeRow(_ body: [String: JSONValue]) async throws {
        let payload = try JSONEncoder().encode(body)
        let data = try await request("PATCH", query: "select=id", body: payload,
                                     prefer: "return=representation")
        let rows = (try? JSONSerialization.jsonObject(with: data)) as? [Any] ?? []
        if rows.isEmpty { throw SyncError.nothingUpdated }
    }

    private func insertEmptyRow() async throws {
        guard let userId = auth.session?.userId else { throw AuthError.sessionExpired }
        let body = try JSONEncoder().encode(["id": userId])
        _ = try await request("POST", query: nil, body: body, filterById: false,
                              prefer: "return=minimal")
    }

    private func request(_ method: String, query: String?, body: Data? = nil,
                         filterById: Bool = true, prefer: String? = nil,
                         isRetry: Bool = false) async throws -> Data {
        guard let userId = auth.session?.userId else { throw AuthError.sessionExpired }
        let token = try await auth.validAccessToken()

        var comps = URLComponents(url: SupabaseConfig.url.appendingPathComponent("rest/v1/user_data"),
                                  resolvingAgainstBaseURL: false)!
        var items: [URLQueryItem] = []
        if filterById { items.append(URLQueryItem(name: "id", value: "eq.\(userId)")) }
        if let query {
            for pair in query.split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
                items.append(URLQueryItem(name: kv[0], value: kv.count > 1 ? kv[1] : nil))
            }
        }
        comps.queryItems = items.isEmpty ? nil : items

        var req = URLRequest(url: comps.url!)
        req.httpMethod = method
        req.setValue(SupabaseConfig.publishableKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let prefer { req.setValue(prefer, forHTTPHeaderField: "Prefer") }
        req.httpBody = body

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw AuthError.network
        }

        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 && !isRetry {
            try await auth.refresh()
            return try await request(method, query: query, body: body, filterById: filterById,
                                     prefer: prefer, isRetry: true)
        }
        guard (200..<300).contains(code) else {
            throw SyncError.http(code, String(data: data, encoding: .utf8) ?? "")
        }
        return data
    }

    // MARK: - Copias de seguridad

    nonisolated private static func backup(_ json: Data, name: String, hash: String) {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Congruence/backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // Sólo versiones distintas, para que 20 copias sean 20 momentos distintos.
        let marker = dir.appendingPathComponent(".last-\(name)-hash")
        if (try? String(contentsOf: marker, encoding: .utf8)) == hash { return }

        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        try? json.write(to: dir.appendingPathComponent("\(name)-\(f.string(from: Date())).json"))
        try? hash.write(to: marker, atomically: true, encoding: .utf8)

        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil))?
            .filter { $0.lastPathComponent.hasPrefix("\(name)-") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent } ?? []
        for old in files.dropFirst(20) { try? FileManager.default.removeItem(at: old) }
    }

    // MARK: - Utilidades

    enum SyncError: LocalizedError {
        case nothingUpdated
        case http(Int, String)

        var errorDescription: String? {
            switch self {
            case .nothingUpdated: return "La nube no aceptó el cambio."
            case .http(let code, _): return "El servidor respondió con un error (\(code))."
            }
        }
    }

    nonisolated static func hash<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = (try? encoder.encode(value)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func jsonValue<T: Encodable>(_ value: T) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
    }

    static func iso(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }

    /// Postgres devuelve cosas como "2026-07-01T12:42:12.928+00:00".
    nonisolated static func parseISO(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    private static func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? "No se pudo sincronizar."
    }
}

extension SyncService {
    /// Varios fallos seguidos: ya no es un tropiezo de red, hay cambios que
    /// no están llegando a la nube.
    var needsAttention: Bool {
        if case .error = status { return failureStreak >= 3 }
        return false
    }

    /// El estado en una línea, igual en la barra y en Configuración.
    var statusLine: String {
        switch status {
        case .synced(let date):
            return "Sincronizado · \(DateFormatter.esShortTime.string(from: date))"
        case .syncing:
            return "Sincronizando…"
        case .error(let msg):
            guard needsAttention else { return "Sin sincronizar · \(msg)" }
            if let lastSuccess {
                return "Sin sincronizar desde las \(DateFormatter.esShortTime.string(from: lastSuccess)) · \(msg)"
            }
            return "Sin sincronizar tras \(failureStreak) intentos · \(msg)"
        case .signedOut:
            return "Sin cuenta"
        }
    }
}
