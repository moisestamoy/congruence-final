import Charts
import SwiftUI

/// Lo que se anota a mano en Cuerpo.
enum BodyEntry: String, Identifiable {
    case weight, measures, food
    var id: String { rawValue }
}

/// La parte de Cuerpo que rellenas tú: peso, medidas y alimentación.
struct BodyManualSection: View {
    @Environment(BodyStore.self) private var store
    @Environment(HabitStore.self) private var habits
    @Environment(\.isCompact) private var isCompact
    @State private var editing: BodyEntry?
    var built = true

    static let weightTint = Color.tint("#f472b6")
    static let foodTint = Color.tint("#34d399")

    private var today: String { HabitDay.key(HabitDay.current()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Composición")
                .font(.system(size: 20, weight: .heavy)).tracking(-0.3).foregroundStyle(Palette.text)
            if isCompact {
                VStack(spacing: 14) { weightCard; foodCard; measuresCard }
            } else {
                HStack(alignment: .top, spacing: 14) {
                    weightCard
                    VStack(spacing: 14) { foodCard; measuresCard }
                        .frame(width: 330)
                }
            }
        }
        .sheet(item: $editing) { BodyEntrySheet(entry: $0) }
    }

    // MARK: - Peso

    private func kg(_ v: Double) -> String { String(format: "%.1f", v).replacingOccurrences(of: ".", with: ",") }

    private var weightCard: some View {
        let d = store.document
        let pesos = d.weights
        let ultimo = pesos.last
        let visibles = Array(pesos.suffix(60))
        let suave: [BodyDocument.Weight] = visibles.compactMap { w in
            d.smoothedWeight(on: w.day).map { BodyDocument.Weight(day: w.day, kg: $0) }
        }
        let valores = visibles.map(\.kg) + (d.weightGoal.map { [$0] } ?? [])
        let lo = (valores.min() ?? 0) - 1, hi = (valores.max() ?? 1) + 1

        return VStack(alignment: .leading, spacing: 16) {
            cardHeader("scalemass.fill", "Peso", Self.weightTint, "Anotar peso") { editing = .weight }
            if let ultimo {
                let cambios = [(7, "en 7 días"), (30, "en 30 días")].compactMap { n, pie in
                    d.weightChange(over: n, until: ultimo.day).flatMap { abs($0) >= 0.05 ? ($0, pie) : nil }
                }
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(kg(ultimo.kg))
                            .font(.system(size: isCompact ? 38 : 44, weight: .heavy)).monospacedDigit()
                            .foregroundStyle(Palette.text)
                        Text("kg").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.textFaint)
                    }
                    .lineLimit(1).fixedSize()
                    if !isCompact {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(cambios, id: \.1) { delta($0.0, $0.1) }
                        }
                    }
                    Spacer()
                    if let meta = d.weightGoal {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("Objetivo").microLabelStyle(Palette.textFaint, size: 9)
                            Text("\(kg(meta)) kg").font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundStyle(Palette.text)
                            let falta = ultimo.kg - meta
                            Text(abs(falta) < 0.05 ? "ahí estás" : "\(falta > 0 ? "sobran" : "faltan") \(kg(abs(falta)))")
                                .font(.system(size: 10)).monospacedDigit().foregroundStyle(Palette.textMuted)
                        }
                    }
                }
                if isCompact, !cambios.isEmpty {
                    HStack(spacing: 14) { ForEach(cambios, id: \.1) { delta($0.0, $0.1) } }
                }
                if visibles.count >= 2 {
                    Chart {
                        ForEach(visibles) { w in
                            PointMark(x: .value("Día", BodyEngine.date(w.day) ?? Date()), y: .value("Peso", w.kg))
                                .symbolSize(18)
                                .foregroundStyle(Self.weightTint.opacity(0.35))
                        }
                        ForEach(suave) { w in
                            LineMark(x: .value("Día", BodyEngine.date(w.day) ?? Date()), y: .value("Media", w.kg))
                                .interpolationMethod(.catmullRom)
                                .foregroundStyle(Self.weightTint)
                                .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round))
                        }
                        if let meta = d.weightGoal {
                            RuleMark(y: .value("Objetivo", meta))
                                .foregroundStyle(Palette.textFaint)
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                        }
                    }
                    .chartYScale(domain: lo...hi)
                    .chartYAxis {
                        AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                            AxisGridLine().foregroundStyle(Palette.hairlineFaint)
                            AxisValueLabel().font(.system(size: 9)).foregroundStyle(Palette.textFaint)
                        }
                    }
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 4)) { v in
                            AxisValueLabel {
                                if let f = v.as(Date.self) {
                                    Text(Self.corta.string(from: f)).font(.system(size: 9)).foregroundStyle(Palette.textFaint).fixedSize()
                                }
                            }
                        }
                    }
                    .environment(\.timeZone, TimeZone(identifier: "UTC")!)
                    .frame(height: 170)
                    Text("Los puntos son cada pesada; la línea, la media de siete días, que es la que cuenta.")
                        .font(.system(size: 10)).foregroundStyle(Palette.textFaint)
                } else {
                    hint("Con dos pesadas aparece la curva. Pésate siempre a la misma hora.")
                }
            } else {
                hint("Anota tu peso cuando te peses. La curva usa la media de siete días para que un día raro no te engañe.")
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(Radius.card)
    }

    private func delta(_ c: Double, _ pie: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: c > 0 ? "arrow.up.right" : "arrow.down.right").font(.system(size: 8, weight: .heavy))
            Text("\(kg(abs(c))) kg \(pie)").font(.system(size: 11, weight: .medium)).monospacedDigit()
        }
        .foregroundStyle(Palette.textMuted)
    }

    // MARK: - Alimentación

    private var foodCard: some View {
        let d = store.document
        let hoy = d.food(on: today)
        let meta = d.proteinGoal
        let dias = (0..<7).reversed().map { BodyEngine.shift(today, by: -$0) }
        let tope = max(meta ?? 0, dias.compactMap { d.food(on: $0).protein }.max() ?? 0, 1)
        let habito = habits.habits.first { $0.title.uppercased().hasPrefix("ALIMENTA") && !$0.isArchived }

        return VStack(alignment: .leading, spacing: 14) {
            cardHeader("fork.knife", "Alimentación", Self.foodTint, "Anotar hoy") { editing = .food }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(hoy.protein.map { "\(Int($0.rounded()))" } ?? "–")
                    .font(.system(size: 30, weight: .heavy)).monospacedDigit().foregroundStyle(Palette.text)
                Text(meta.map { "de \(Int($0.rounded())) g de proteína" } ?? "g de proteína hoy")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.textMuted)
                Spacer()
                if let habito, habito.logs[today]?.completed == true {
                    Label("Hábito hecho", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.positive)
                }
            }
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(dias, id: \.self) { k in
                    let p = d.food(on: k).protein
                    VStack(spacing: 5) {
                        ZStack(alignment: .bottom) {
                            Capsule().fill(Palette.fill(0.05)).frame(width: 14, height: 44)
                            if let p {
                                Capsule()
                                    .fill(Self.foodTint.opacity(meta.map { p >= $0 } ?? true ? 1 : 0.5))
                                    .frame(width: 14, height: built ? max(6, 44 * p / tope) : 6)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        Text(["L", "M", "X", "J", "V", "S", "D"][BodyEngine.weekday(k) - 1])
                            .font(.system(size: 9, weight: k == today ? .heavy : .regular))
                            .foregroundStyle(k == today ? Palette.text : Palette.textFaint)
                    }
                }
            }
            if let nota = hoy.note, !nota.isEmpty {
                Text(nota).font(.system(size: 12, design: .serif)).italic()
                    .foregroundStyle(Palette.textMuted).lineLimit(3)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(Radius.card)
    }

    // MARK: - Medidas

    private var measuresCard: some View {
        let todas = store.document.measures
        let ultima = todas.last
        let anterior = todas.dropLast().last

        return VStack(alignment: .leading, spacing: 12) {
            cardHeader("ruler.fill", "Medidas", Palette.accent, "Anotar medidas") { editing = .measures }
            if let ultima {
                ForEach(BodyDocument.measureKeys.filter { ultima.values[$0.key] != nil }, id: \.key) { m in
                    let v = ultima.values[m.key] ?? 0
                    HStack {
                        Text(m.label).font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.textMuted)
                        Spacer()
                        if let antes = anterior?.values[m.key], abs(v - antes) >= 0.05 {
                            Text("\(v > antes ? "+" : "−")\(kg(abs(v - antes)))")
                                .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(Palette.textFaint)
                        }
                        Text("\(kg(v)) cm").font(.system(size: 13, weight: .bold)).monospacedDigit()
                            .foregroundStyle(Palette.text).frame(minWidth: 70, alignment: .trailing)
                    }
                }
                Text("Del \(BodyManualSection.fecha.string(from: BodyEngine.date(ultima.day) ?? Date()))"
                     + (anterior.map { " · antes, el \(BodyManualSection.fecha.string(from: BodyEngine.date($0.day) ?? Date()))" } ?? ""))
                    .font(.system(size: 10)).foregroundStyle(Palette.textFaint)
            } else {
                hint("Una vez cada dos o cuatro semanas alcanza. Aquí ves la última frente a la anterior.")
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(Radius.card)
    }

    static let fecha: DateFormatter = {
        let d = DateFormatter()
        d.locale = Locale(identifier: "es"); d.timeZone = TimeZone(identifier: "UTC"); d.dateFormat = "d 'de' MMM"
        return d
    }()

    static let corta: DateFormatter = {
        let d = DateFormatter()
        d.locale = Locale(identifier: "es"); d.timeZone = TimeZone(identifier: "UTC"); d.dateFormat = "d MMM"
        return d
    }()

    // MARK: - Piezas

    private func cardHeader(_ symbol: String, _ title: String, _ tint: Color, _ action: String,
                            _ run: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(tint)
            Text(title).microLabelStyle(Palette.textMuted, size: 9)
            Spacer()
            Button(action: run) {
                HStack(spacing: 4) {
                    Image(systemName: "plus").font(.system(size: 9, weight: .heavy))
                    Text(action).font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(tint)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(tint.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.pressable)
        }
    }

    private func hint(_ t: String) -> some View {
        Text(t).font(.system(size: 13, design: .serif)).italic()
            .foregroundStyle(Palette.textFaint).fixedSize(horizontal: false, vertical: true)
    }
}

/// La hoja para anotar peso, medidas o lo que comiste hoy.
struct BodyEntrySheet: View {
    let entry: BodyEntry
    @Environment(BodyStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var day = HabitDay.current()
    @State private var main = ""
    @State private var goal = ""
    @State private var note = ""
    @State private var measures: [String: String] = [:]
    @State private var loaded = false

    private var key: String { HabitDay.key(day) }

    static func number(_ t: String) -> Double? {
        let limpio = t.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let n = Double(limpio), n > 0, n < 1000 else { return nil }
        return n
    }

    private static func text(_ n: Double?) -> String {
        guard let n else { return "" }
        return (n == n.rounded() ? "\(Int(n))" : String(format: "%.1f", n)).replacingOccurrences(of: ".", with: ",")
    }

    private var title: String {
        switch entry {
        case .weight:   return "Peso"
        case .measures: return "Medidas"
        case .food:     return "Alimentación"
        }
    }

    private var canSave: Bool {
        switch entry {
        case .weight:   return Self.number(main) != nil
        case .measures: return measures.values.contains { Self.number($0) != nil }
        case .food:     return true
        }
    }

    var body: some View {
        SheetShell(title: title, canSave: canSave, onCancel: { dismiss() }, onSave: save) {
            VStack(alignment: .leading, spacing: 22) {
                campo("Día") {
                    DatePicker("", selection: $day, in: ...Date(), displayedComponents: .date)
                        .labelsHidden()
                        .environment(\.locale, Locale(identifier: "es"))
                }
                switch entry {
                case .weight:
                    campo("Peso (kg)") { DarkField(placeholder: "78,4", text: $main, kind: .amount) }
                    campo("Objetivo (kg), opcional") { DarkField(placeholder: "75", text: $goal, kind: .amount) }
                case .measures:
                    ForEach(BodyDocument.measureKeys, id: \.key) { m in
                        campo("\(m.label) (cm)") {
                            DarkField(placeholder: "–", text: Binding(get: { measures[m.key] ?? "" },
                                                                      set: { measures[m.key] = $0 }), kind: .amount)
                        }
                    }
                case .food:
                    campo("Proteína (g)") { DarkField(placeholder: "140", text: $main, kind: .amount) }
                    campo("Objetivo diario (g), opcional") { DarkField(placeholder: "150", text: $goal, kind: .amount) }
                    campo("Nota") { DarkField(placeholder: "Qué tal comiste", text: $note) }
                }
            }
        }
        .sheetWidth(420)
        .onAppear { if !loaded { load(); loaded = true } }
        .onChange(of: key) { _, _ in load() }
    }

    private func campo<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).microLabelStyle(Palette.textFaint, size: 9)
            content()
        }
    }

    /// Lo que ya había ese día, para corregirlo en vez de duplicarlo.
    private func load() {
        let d = store.document
        switch entry {
        case .weight:
            main = Self.text(d.weights.first { $0.day == key }?.kg)
            goal = Self.text(d.weightGoal)
        case .measures:
            let previas = d.measures.first { $0.day == key }?.values ?? [:]
            measures = previas.mapValues { Self.text($0) }
        case .food:
            let f = d.food(on: key)
            main = Self.text(f.protein); note = f.note ?? ""
            goal = Self.text(d.proteinGoal)
        }
    }

    private func save() {
        switch entry {
        case .weight:
            store.setWeight(Self.number(main), on: key)
            store.setGoal("weight", Self.number(goal))
        case .measures:
            store.setMeasures(measures.compactMapValues(Self.number), on: key)
        case .food:
            store.setFood(.init(protein: Self.number(main), note: note), on: key)
            store.setGoal("protein", Self.number(goal))
        }
        dismiss()
    }
}
