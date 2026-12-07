import Charts
import SwiftUI

/// Cuerpo: lo que mide WHOOP, leído. Tres diales para hoy, las constantes con
/// su tendencia, las noches dibujadas sobre el reloj, los entrenamientos de la
/// semana y los cruces que ya tienen datos.
struct BodyView: View {
    @Environment(WhoopStore.self) private var whoop
    @Environment(HabitStore.self) private var habits
    @Environment(\.isCompact) private var isCompact
    @Environment(\.isActiveSection) private var isActive
    /// Los hábitos tal como estaban al esconder la pantalla: marcar uno en
    /// Hoy no tiene por qué rearmar Cuerpo, que está detrás.
    @State private var frozenHabits: [Habit]?
    @AppStorage("body.range") private var range = 30
    @State private var built = false
    @State private var editingAlerts = false
    @AppStorage(BodyReminder.briefKey) private var briefOn = false
    @AppStorage(BodyReminder.bedtimeKey) private var bedtimeOn = false

    static let sleepTint = Color.tint("#818cf8")
    static let strainTint = Color.tint("#38bdf8")

    private var todayKey: String { HabitDay.key(HabitDay.current()) }
    private var habitList: [Habit] {
        if !isActive, let frozenHabits { return frozenHabits }
        return habits.habits
    }

    private var engine: BodyEngine { BodyEngine(days: whoop.days, today: todayKey) }

    /// Tu objetivo de sueño: el del hábito que se cumple durmiendo.
    private var sleepGoal: Double {
        for h in habitList { if case .sleep(let horas)? = h.whoopRule { return horas } }
        return 7
    }

    /// Entrenamientos por semana que te pediste.
    private var workoutGoal: Int {
        habitList.first { $0.whoopRule == .workout }?.weeklyTarget ?? 7
    }

    /// El último día con recuperación: por la mañana WHOOP tarda en puntuar.
    private var heroKey: String? {
        engine.keys(last: 3).reversed().first { whoop.days[$0]?.recovery != nil || whoop.days[$0]?.sleepHours != nil }
    }

    var body: some View {
        Perf.view("Cuerpo: armar la pantalla") { contenido }
    }

    private var contenido: some View {
        let e = engine
        return ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                header
                if let key = heroKey, let dia = whoop.days[key] {
                    hero(e, key, dia)
                    vitals(e)
                    recovery(e)
                    sleep(e)
                    training(e)
                    BodyManualSection(built: built)
                    needle(e)
                } else {
                    empty
                    BodyManualSection(built: built)
                }
            }
            .padding(isCompact ? 16 : 28)
            .padding(.bottom, isCompact ? 100 : 0)
            .frame(maxWidth: 1040, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onChange(of: isActive, initial: true) { _, activa in
            frozenHabits = activa ? nil : habits.habits
        }
        .onAppear {
            built = false
            DispatchQueue.main.async { withAnimation(.easeOut(duration: 1.1)) { built = true } }
        }
    }

    // MARK: - Cabecera

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Text(DateFormatter.es("EEEE, d 'de' MMMM").string(from: Date()).sentenceCased)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.textMuted)
                Text("Cuerpo")
                    .font(.system(size: 34, weight: .black))
                    .tracking(-0.8)
                    .foregroundStyle(Palette.text)
            }
            Spacer()
            if let fecha = whoop.updatedAt {
                HStack(spacing: 6) {
                    Circle().fill(Palette.positive).frame(width: 5, height: 5)
                    Text("WHOOP · \(DateFormatter.esShortTime.string(from: fecha))")
                        .microLabelStyle(Palette.textFaint, size: 9)
                }
                .padding(.bottom, 8)
            }
            if whoop.isConnected {
                Button { editingAlerts = true } label: {
                    Image(systemName: briefOn || bedtimeOn ? "bell.fill" : "bell")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(briefOn || bedtimeOn ? Palette.accent : Palette.textMuted)
                        .frame(width: 28, height: 26)
                        .background(Palette.fill(0.03), in: RoundedRectangle(cornerRadius: Radius.inner))
                        .overlay(RoundedRectangle(cornerRadius: Radius.inner).stroke(Palette.hairlineFaint, lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .help("Avisos de Cuerpo")
                .accessibilityLabel("Avisos de Cuerpo")
                .padding(.bottom, 3)
                .sheet(isPresented: $editingAlerts) { BodyReminderSheet() }
            }
        }
    }

    private var empty: some View {
        Text("WHOOP todavía no mandó datos. Cuando lleguen, aquí vas a ver cómo llega tu cuerpo.")
            .font(.system(size: 15, weight: .light, design: .serif))
            .italic()
            .foregroundStyle(Palette.textFaint)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 60)
    }

    // MARK: - Hoy: los tres diales

    private func zoneColor(_ r: Double?) -> Color {
        guard let r else { return Palette.textFaint }
        return r >= 67 ? Palette.positive : (r >= 34 ? Palette.warning : Palette.negative)
    }

    private func hero(_ e: BodyEngine, _ key: String, _ dia: WhoopDay) -> some View {
        let lectura = WhoopReading(day: key, in: whoop.days)
        let color = zoneColor(dia.recovery)
        let esHoy = key == todayKey
        let media = e.trend(.recovery, last: 30).mean

        let diales = HStack(alignment: .top, spacing: isCompact ? 6 : 28) {
            BodyDial(progress: built ? (dia.recovery ?? 0) / 100 : 0, color: color,
                     value: dia.recovery.map { "\(Int($0.rounded()))" } ?? "–", unit: "%",
                     label: "Recuperación",
                     sub: media.map { "media \(Int($0.rounded())) %" } ?? "",
                     size: isCompact ? 104 : 168, lead: true)
            BodyDial(progress: built ? min((dia.sleepPerformance ?? ((dia.sleepHours ?? 0) / sleepGoal * 100)) / 100, 1) : 0,
                     color: Self.sleepTint,
                     value: dia.sleepHours.map { BodyEngine.Metric.sleep.text($0) } ?? "–", unit: "h",
                     label: "Sueño",
                     sub: dia.sleepPerformance.map { "\(Int($0.rounded())) % de lo que pedía" } ?? "",
                     size: isCompact ? 92 : 132)
            BodyDial(progress: built ? min((dia.strain ?? 0) / 21, 1) : 0, color: Self.strainTint,
                     value: dia.strain.map { BodyEngine.Metric.strain.text($0) } ?? "–", unit: "",
                     label: "Esfuerzo",
                     sub: "de 21",
                     size: isCompact ? 92 : 132)
        }

        let texto = VStack(alignment: .leading, spacing: 10) {
            Text(esHoy ? "Cómo llegas hoy" : "Tu último dato")
                .microLabelStyle(color, size: 10)
            Text(titular(dia.recovery))
                .font(.system(size: isCompact ? 24 : 30, weight: .heavy))
                .tracking(-0.6)
                .foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
            if let frase = lectura?.phrase, !frase.isEmpty {
                Text(frase)
                    .font(.system(size: 14, weight: .regular, design: .serif))
                    .italic()
                    .foregroundStyle(Palette.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let b = dia.bedtime, let w = dia.wake {
                HStack(spacing: 14) {
                    reloj("moon.fill", DateFormatter.esShortTime.string(from: b))
                    reloj("sun.max.fill", DateFormatter.esShortTime.string(from: w))
                }
                .padding(.top, 4)
            }
        }

        return Group {
            if isCompact {
                VStack(alignment: .leading, spacing: 22) { texto; diales.frame(maxWidth: .infinity) }
            } else {
                HStack(alignment: .center, spacing: 32) {
                    texto.frame(maxWidth: 300, alignment: .leading)
                    Spacer(minLength: 0)
                    diales
                }
            }
        }
        .padding(isCompact ? 20 : 30)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .topTrailing) {
            // Un resplandor del color del día, al fondo.
            // Un degradado con la caída de un desenfoque: se ve igual y no
            // hay que difuminar 420 puntos en cada cuadro del scroll.
            SoftDisc(color: color.opacity(0.16), diameter: 420, blur: 90)
                .frame(width: 420, height: 420)
                .offset(x: 80, y: -160)
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
        .cardSurface(Radius.panel)
        .emphasized(radius: Radius.panel)
    }

    private func titular(_ r: Double?) -> String {
        guard let r else { return "Sin recuperación todavía" }
        if r >= 67 { return "Listo para empujar" }
        if r >= 34 { return "Día para sostener" }
        return "Día de mínimos"
    }

    private func reloj(_ symbol: String, _ hora: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10)).foregroundStyle(Palette.textFaint)
            Text(hora).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(Palette.textMuted)
        }
    }

    // MARK: - Constantes

    private func vitals(_ e: BodyEngine) -> some View {
        let cols = Array(repeating: GridItem(.flexible(), spacing: 14), count: isCompact ? 2 : 4)
        return LazyVGrid(columns: cols, spacing: 14) {
            vital(e, .hrv, "waveform.path.ecg", Palette.positive)
            vital(e, .rhr, "heart.fill", Palette.negative)
            vital(e, .sleep, "moon.zzz.fill", Self.sleepTint)
            vital(e, .strain, "flame.fill", Self.strainTint)
        }
    }

    private func vital(_ e: BodyEngine, _ m: BodyEngine.Metric, _ symbol: String, _ tint: Color) -> some View {
        let semana = e.trend(m, last: 7)
        let base = e.trend(m, last: 30).mean
        let serie = e.series(m, last: 14).map(\.value)
        let dif: Double? = { if let a = semana.mean, let b = base { return a - b }; return nil }()
        let mejora = dif.map { m.higherIsBetter ? $0 >= 0 : $0 <= 0 } ?? true

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(tint)
                Text(m.label).microLabelStyle(Palette.textMuted, size: 9)
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(semana.mean.map(m.text) ?? "–")
                    .font(.system(size: 28, weight: .bold)).monospacedDigit()
                    .foregroundStyle(Palette.text)
                Text(m.unit).font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.textFaint)
            }
            BodySpark(values: serie, tint: tint, drawn: built)
                .frame(height: 30)
            if let dif, abs(dif) >= (m == .sleep || m == .strain ? 0.1 : 1) {
                HStack(spacing: 4) {
                    Image(systemName: dif > 0 ? "arrow.up.right" : "arrow.down.right")
                        .font(.system(size: 8, weight: .heavy))
                    Text("\(m.text(abs(dif))) \(m.unit) frente a 30 días".replacingOccurrences(of: "  ", with: " "))
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(m == .strain ? Palette.textMuted : (mejora ? Palette.positive : Palette.negative))
            } else {
                Text("Igual que tus 30 días").font(.system(size: 10, weight: .medium)).foregroundStyle(Palette.textFaint)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(Radius.card)
    }

    // MARK: - Recuperación, día a día

    private func recovery(_ e: BodyEngine) -> some View {
        let puntos = e.series(.recovery, last: range)
        let t = e.trend(.recovery, last: range)
        let verdes = puntos.compactMap(\.value).filter { $0 >= 67 }.count
        let rojos = puntos.compactMap(\.value).filter { $0 < 34 }.count

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle("Recuperación")
                Spacer()
                HStack(spacing: 14) {
                    ForEach([14, 30, 90], id: \.self) { n in
                        FilterLabel(text: "\(n) días", isSelected: range == n, tint: Palette.accent) {
                            withAnimation(.smooth(duration: 0.3)) { range = n }
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline, spacing: 18) {
                    grande(t.mean.map { "\(Int($0.rounded()))" } ?? "–", "%", "media")
                    if let d = t.delta, abs(d) >= 1 {
                        cambio(d, "frente a los \(range) días anteriores", bueno: d >= 0)
                    }
                    Spacer()
                    leyenda(Palette.positive, "\(verdes) verdes")
                    leyenda(Palette.negative, "\(rojos) rojos")
                }
                Chart {
                    ForEach(puntos) { p in
                        if let v = p.value {
                            BarMark(x: .value("Día", p.key), y: .value("Recuperación", built ? v : 0),
                                    width: .ratio(0.72))
                                .foregroundStyle(zoneColor(v).opacity(p.key == todayKey ? 1 : 0.78))
                                .cornerRadius(3)
                        } else {
                            BarMark(x: .value("Día", p.key), y: .value("Recuperación", 0))
                        }
                    }
                    if let m = t.mean {
                        RuleMark(y: .value("Media", m))
                            .foregroundStyle(Palette.textFaint)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    }
                }
                .chartYScale(domain: 0...100)
                .chartYAxis {
                    AxisMarks(position: .leading, values: [0, 34, 67, 100]) { _ in
                        AxisGridLine().foregroundStyle(Palette.hairlineFaint)
                        AxisValueLabel().font(.system(size: 9)).foregroundStyle(Palette.textFaint)
                    }
                }
                .chartXAxis { dayAxis(puntos.map(\.key)) }
                .frame(height: 170)
            }
            .padding(20)
            .cardSurface(Radius.card)
        }
    }

    // MARK: - Sueño, sobre el reloj

    private struct Night: Identifiable {
        var key: String
        var start: Int
        var end: Int
        var hours: Double
        var id: String { key }
    }

    private func minutes(_ d: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    private func sleep(_ e: BodyEngine) -> some View {
        let s = e.sleep(last: 30, goal: sleepGoal)
        let claves = e.keys(last: isCompact ? 10 : 14)
        let noches: [Night] = claves.compactMap { k in
            guard let d = whoop.days[k], let b = d.bedtime, let w = d.wake, let h = d.sleepHours else { return nil }
            let ini = WhoopRule.nightMinutes(minutes(b))
            var fin = minutes(w) + 1440
            if fin <= ini { fin += 1440 }
            return Night(key: k, start: ini, end: fin, hours: h)
        }
        let lo = ((noches.map(\.start).min() ?? 1380) / 60) * 60 - 30
        let hi = ((noches.map(\.end).max() ?? 1920) / 60 + 1) * 60 + 30

        let grafico = Chart {
            ForEach(claves, id: \.self) { k in
                if let n = noches.first(where: { $0.key == k }) {
                    BarMark(x: .value("Noche", k),
                            yStart: .value("Acostado", n.start),
                            yEnd: .value("Despierto", built ? n.end : n.start),
                            width: .ratio(0.5))
                        .foregroundStyle(Self.sleepTint.opacity(n.hours >= sleepGoal ? 0.95 : 0.4))
                        .cornerRadius(7)
                        .annotation(position: .bottom, spacing: 4) {
                            Text(BodyEngine.Metric.sleep.text(n.hours))
                                .font(.system(size: 9, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(n.hours >= sleepGoal ? Palette.textMuted : Palette.textFaint)
                        }
                } else {
                    PointMark(x: .value("Noche", k), y: .value("Hora", lo)).opacity(0)
                }
            }
            if let b = s.bedtime {
                RuleMark(y: .value("Habitual", WhoopRule.nightMinutes(b)))
                    .foregroundStyle(Self.sleepTint.opacity(0.55))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
            }
        }
        .chartYScale(domain: .automatic(includesZero: false, reversed: true))
        .chartYScale(domain: lo...hi)
        .chartYAxis {
            AxisMarks(position: .leading, values: Array(stride(from: (lo / 120 + 1) * 120, through: hi, by: 120))) { v in
                AxisGridLine().foregroundStyle(Palette.hairlineFaint)
                AxisValueLabel {
                    if let m = v.as(Int.self) {
                        Text(WhoopRule.text(minutes: m % 1440)).font(.system(size: 9)).foregroundStyle(Palette.textFaint)
                    }
                }
            }
        }
        .chartXAxis { dayAxis(claves, every: 1, weekday: true) }
        .frame(height: 250)

        let datos = VStack(alignment: .leading, spacing: 18) {
            dato("Media de 30 noches", s.mean.map { WhoopReading.hours($0) } ?? "–",
                 "\(s.nightsOnGoal) de \(s.nightsCounted) llegaron a \(WhoopReading.hours(sleepGoal))")
            dato("Te acuestas", s.bedtime.map { WhoopRule.text(minutes: $0) } ?? "–",
                 s.regularity.map { "se mueve ± \(WhoopReading.span(minutes: $0))" } ?? "")
            dato("Deuda de la semana", s.debt.map { $0 < 0.05 ? "Ninguna" : WhoopReading.hours($0) } ?? "–",
                 "frente a \(WhoopReading.hours(sleepGoal)) por noche")
            if let peor = s.worstWeekday, let mejor = s.bestWeekday {
                dato("Tu peor noche", "Los \(BodyEngine.weekdayName(peor))", "la mejor, los \(BodyEngine.weekdayName(mejor))")
            }
        }

        return VStack(alignment: .leading, spacing: 14) {
            sectionTitle("Sueño")
            Group {
                if isCompact {
                    VStack(alignment: .leading, spacing: 22) { grafico; datos }
                } else {
                    HStack(alignment: .top, spacing: 28) {
                        grafico
                        datos.frame(width: 210, alignment: .leading)
                    }
                }
            }
            .padding(20)
            .cardSurface(Radius.card)
        }
    }

    // MARK: - Entrenamiento

    private func training(_ e: BodyEngine) -> some View {
        let semanas = e.workoutWeeks(8)
        let actual = semanas.last
        let lunes = actual?.start ?? todayKey
        let sesiones = e.recentWorkouts(limit: 40).filter { $0.workout.isTraining }.prefix(isCompact ? 4 : 5)

        let semana = VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(actual?.activeDays ?? 0)")
                    .font(.system(size: 44, weight: .heavy)).monospacedDigit()
                    .foregroundStyle(Palette.text)
                Text("de \(workoutGoal) esta semana")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.textMuted)
            }
            HStack(spacing: 8) {
                ForEach(0..<7, id: \.self) { i in
                    let k = BodyEngine.shift(lunes, by: i)
                    let d = whoop.days[k]
                    let entreno = d?.workouts.contains(where: \.isTraining) == true
                    let futuro = k > todayKey
                    VStack(spacing: 6) {
                        ZStack {
                            Circle()
                                .fill(entreno ? Self.strainTint : Palette.fill(0.05))
                                .frame(width: 30, height: 30)
                            if entreno {
                                Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy))
                                    .foregroundStyle(Palette.onAccent)
                            } else if k == todayKey {
                                Circle().stroke(Self.strainTint, lineWidth: 1.5).frame(width: 30, height: 30)
                            }
                        }
                        .opacity(futuro ? 0.45 : 1)
                        Text(["L", "M", "X", "J", "V", "S", "D"][i])
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(k == todayKey ? Palette.text : Palette.textFaint)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            Chart(semanas) { w in
                BarMark(x: .value("Semana", w.start), y: .value("Días", built ? w.activeDays : 0), width: .ratio(0.55))
                    .foregroundStyle(Self.strainTint.opacity(w.start == lunes ? 1 : 0.45))
                    .cornerRadius(4)
                RuleMark(y: .value("Objetivo", workoutGoal))
                    .foregroundStyle(Palette.textFaint)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
            }
            .chartYScale(domain: 0...7)
            .chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks(values: semanas.map(\.start)) { v in
                    AxisValueLabel {
                        if let k = v.as(String.self) {
                            Text(Self.corto.string(from: BodyEngine.date(k) ?? Date()))
                                .font(.system(size: 9)).foregroundStyle(Palette.textFaint)
                        }
                    }
                }
            }
            .frame(height: 90)
            Text("Días con entrenamiento por semana. Las caminatas no cuentan.")
                .font(.system(size: 10)).foregroundStyle(Palette.textFaint)
        }

        let lista = VStack(alignment: .leading, spacing: 0) {
            Text("Últimas sesiones").microLabelStyle(Palette.textMuted, size: 9).padding(.bottom, 10)
            if sesiones.isEmpty {
                Text("WHOOP todavía no registró ninguna.").font(.system(size: 12)).foregroundStyle(Palette.textFaint)
            }
            ForEach(Array(sesiones)) { s in
                HStack(spacing: 12) {
                    Image(systemName: Self.symbol(s.workout.sport))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Self.strainTint)
                        .frame(width: 34, height: 34)
                        .background(Self.strainTint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(BodyEngine.sportName(s.workout.sport))
                            .font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text)
                        Text(Self.largo.string(from: BodyEngine.date(s.key) ?? Date()).sentenceCased)
                            .font(.system(size: 11)).foregroundStyle(Palette.textFaint)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(Int(s.workout.minutes.rounded())) min")
                            .font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(Palette.text)
                        if let st = s.workout.strain {
                            Text("esfuerzo \(BodyEngine.Metric.strain.text(st))")
                                .font(.system(size: 11)).monospacedDigit().foregroundStyle(Palette.textFaint)
                        }
                    }
                }
                .padding(.vertical, 9)
                .overlay(alignment: .bottom) {
                    if s.id != sesiones.last?.id { Rectangle().fill(Palette.hairlineFaint).frame(height: 1) }
                }
            }
        }

        return VStack(alignment: .leading, spacing: 14) {
            sectionTitle("Entrenamiento")
            Group {
                if isCompact {
                    VStack(alignment: .leading, spacing: 26) { semana; lista }
                } else {
                    HStack(alignment: .top, spacing: 36) {
                        semana.frame(maxWidth: .infinity, alignment: .leading)
                        lista.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(20)
            .cardSurface(Radius.card)
        }
    }

    // MARK: - Qué te mueve la aguja

    @ViewBuilder
    private func needle(_ e: BodyEngine) -> some View {
        let cruces = Array(e.insights(habits: habitList, sleepGoal: sleepGoal).prefix(4))
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("Qué te mueve la aguja")
            if cruces.isEmpty {
                Text("Todavía no hay días suficientes para comparar. Hacen falta al menos diez de cada lado.")
                    .font(.system(size: 13, design: .serif)).italic()
                    .foregroundStyle(Palette.textFaint)
                    .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                    .cardSurface(Radius.card)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: isCompact ? 1 : 2), spacing: 14) {
                    ForEach(cruces) { c in cruce(c) }
                }
                Text("Son tus propios días, no una prueba de causa: dicen \"cuando pasa esto, suele pasar aquello\".")
                    .font(.system(size: 10)).foregroundStyle(Palette.textFaint)
            }
        }
    }

    private func cruce(_ c: BodyEngine.Insight) -> some View {
        let dif = Int(c.difference.rounded())
        let tope = max(c.yes, c.no, 1)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                Text(c.title)
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text("\(dif > 0 ? "+" : "")\(dif) pts")
                    .font(.system(size: 13, weight: .heavy)).monospacedDigit()
                    .foregroundStyle(dif >= 0 ? Palette.positive : Palette.negative)
            }
            barra(c.yesLabel, c.yes, c.yesDays, tope, c.yes >= c.no ? Palette.positive : Palette.fill(0.22))
            barra(c.noLabel, c.no, c.noDays, tope, c.no > c.yes ? Palette.positive : Palette.fill(0.22))
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(Radius.card)
    }

    private func barra(_ label: String, _ valor: Double, _ dias: Int, _ tope: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.textMuted)
                Spacer()
                Text("\(Int(valor.rounded())) %").font(.system(size: 12, weight: .bold)).monospacedDigit().foregroundStyle(Palette.text)
                Text("· \(dias) días").font(.system(size: 10)).monospacedDigit().foregroundStyle(Palette.textFaint)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.fill(0.05))
                    Capsule().fill(color).frame(width: built ? g.size.width * valor / 100 : 0)
                }
            }
            .frame(height: 6)
        }
    }

    // MARK: - Piezas

    private func sectionTitle(_ t: String) -> some View {
        Text(t).font(.system(size: 20, weight: .heavy)).tracking(-0.3).foregroundStyle(Palette.text)
    }

    private func grande(_ valor: String, _ unidad: String, _ pie: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(valor).font(.system(size: 34, weight: .heavy)).monospacedDigit().foregroundStyle(Palette.text)
            Text(unidad).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.textFaint)
            Text(pie).font(.system(size: 11)).foregroundStyle(Palette.textFaint).padding(.leading, 4)
        }
    }

    private func cambio(_ d: Double, _ pie: String, bueno: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: d > 0 ? "arrow.up.right" : "arrow.down.right").font(.system(size: 9, weight: .heavy))
            Text("\(Int(abs(d).rounded())) pts \(pie)").font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(bueno ? Palette.positive : Palette.negative)
    }

    private func leyenda(_ color: Color, _ texto: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(texto).font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(Palette.textMuted)
        }
    }

    private func dato(_ label: String, _ valor: String, _ pie: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).microLabelStyle(Palette.textFaint, size: 9)
            Text(valor).font(.system(size: 22, weight: .bold)).monospacedDigit().foregroundStyle(Palette.text)
            if !pie.isEmpty {
                Text(pie).font(.system(size: 11)).foregroundStyle(Palette.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Las claves son días en UTC: se escriben en UTC para no correrse un día.
    private static func formato(_ f: String) -> DateFormatter {
        let d = DateFormatter()
        d.locale = Locale(identifier: "es")
        d.timeZone = TimeZone(identifier: "UTC")
        d.dateFormat = f
        return d
    }
    private static let corto = formato("d MMM")
    private static let largo = formato("EEEE d 'de' MMMM")
    private static let diaSemana = formato("EEEEE")
    private static let numero = formato("d")

    private func dayAxis(_ claves: [String], every paso: Int? = nil, weekday: Bool = false) -> some AxisContent {
        let cada = paso ?? max(1, claves.count / 7)
        let visibles = claves.enumerated().filter { (claves.count - 1 - $0.offset) % cada == 0 }.map(\.element)
        return AxisMarks(values: visibles) { v in
            AxisValueLabel {
                if let k = v.as(String.self), let d = BodyEngine.date(k) {
                    Text(weekday ? Self.diaSemana.string(from: d).uppercased() : Self.numero.string(from: d))
                        .font(.system(size: 9, weight: k == todayKey ? .heavy : .regular))
                        .foregroundStyle(k == todayKey ? Palette.text : Palette.textFaint)
                }
            }
        }
    }

    static func symbol(_ sport: String) -> String {
        switch sport.lowercased() {
        case "running":                       return "figure.run"
        case "walking":                       return "figure.walk"
        case "cycling", "spin":               return "figure.outdoor.cycle"
        case "swimming":                      return "figure.pool.swim"
        case "stairmaster":                   return "figure.stair.stepper"
        case "yoga":                          return "figure.yoga"
        case "ultimate":                      return "figure.disc.sports"
        case "soccer":                        return "figure.soccer"
        case "tennis", "padel":               return "figure.tennis"
        case "weightlifting", "weightlifting_msk", "powerlifting", "functional-fitness", "functional_fitness":
            return "dumbbell.fill"
        default:                              return "bolt.heart.fill"
        }
    }
}

/// Un dial de tres cuartos de vuelta, con el número al centro.
struct BodyDial: View {
    var progress: Double
    var color: Color
    var value: String
    var unit: String
    var label: String
    var sub: String
    var size: CGFloat
    var lead = false

    var body: some View {
        let grosor = size * (lead ? 0.085 : 0.08)
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .trim(from: 0, to: 0.75)
                    .stroke(Palette.ringTrack, style: StrokeStyle(lineWidth: grosor, lineCap: .round))
                    .rotationEffect(.degrees(135))
                Circle()
                    .trim(from: 0, to: 0.75 * max(0.001, min(progress, 1)))
                    .stroke(
                        AngularGradient(colors: [color.opacity(0.55), color], center: .center,
                                        startAngle: .degrees(0), endAngle: .degrees(270 * max(progress, 0.2))),
                        style: StrokeStyle(lineWidth: grosor, lineCap: .round))
                    .rotationEffect(.degrees(135))
                    .shadow(color: Palette.glow(color, 0.55), radius: size * 0.07)
                VStack(spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(value)
                            .font(.system(size: size * (lead ? 0.3 : 0.27), weight: .heavy))
                            .monospacedDigit()
                            .foregroundStyle(lead ? color : Palette.text)
                            .contentTransition(.numericText())
                        if !unit.isEmpty {
                            Text(unit).font(.system(size: size * 0.1, weight: .bold)).foregroundStyle(Palette.textFaint)
                        }
                    }
                }
                Text(label)
                    .microLabelStyle(Palette.textMuted, size: size < 110 ? 7.5 : 9)
                    .offset(y: size * 0.4)
            }
            .frame(width: size, height: size)
            if !sub.isEmpty {
                Text(sub)
                    .font(.system(size: 10, weight: .medium)).monospacedDigit()
                    .foregroundStyle(Palette.textFaint)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(maxWidth: size + 10)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(value) \(unit)")
    }
}

/// Una curva chica de los últimos días, con el último punto marcado.
struct BodySpark: View {
    var values: [Double?]
    var tint: Color
    var drawn = true

    var body: some View {
        GeometryReader { g in
            let datos = values.enumerated().compactMap { i, v in v.map { (i, $0) } }
            if datos.count >= 2, let lo = datos.map(\.1).min(), let hi = datos.map(\.1).max() {
                let rango = max(hi - lo, 0.0001)
                let n = max(values.count - 1, 1)
                let punto: (Int, Double) -> CGPoint = { i, v in
                    CGPoint(x: g.size.width * CGFloat(i) / CGFloat(n),
                            y: 3 + (g.size.height - 6) * CGFloat(1 - (v - lo) / rango))
                }
                let linea = Path { p in
                    for (j, d) in datos.enumerated() {
                        j == 0 ? p.move(to: punto(d.0, d.1)) : p.addLine(to: punto(d.0, d.1))
                    }
                }
                let area = Path { p in
                    p.addPath(linea)
                    if let u = datos.last, let pr = datos.first {
                        p.addLine(to: CGPoint(x: punto(u.0, u.1).x, y: g.size.height))
                        p.addLine(to: CGPoint(x: punto(pr.0, pr.1).x, y: g.size.height))
                        p.closeSubpath()
                    }
                }
                ZStack {
                    area.fill(LinearGradient(colors: [tint.opacity(0.22), tint.opacity(0)], startPoint: .top, endPoint: .bottom))
                        .opacity(drawn ? 1 : 0)
                    linea.trim(from: 0, to: drawn ? 1 : 0)
                        .stroke(tint, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                    if let u = datos.last {
                        Circle().fill(tint).frame(width: 5, height: 5).position(punto(u.0, u.1)).opacity(drawn ? 1 : 0)
                    }
                }
            }
        }
    }
}
