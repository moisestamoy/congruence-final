import SwiftUI

/// Paleta de los hábitos — la misma que ofrece la web.
private let habitColors = [
    "#fbbf24", "#34d399", "#60a5fa", "#f472b6", "#a78bfa", "#fb7185", "#2dd4bf",
    // Segunda fila: los mismos tonos del resto de la app, para no repetir color entre hábitos.
    "#fb923c", "#a3e635", "#22d3ee", "#818cf8", "#e879f9", "#f87171", "#e5e7eb"
]
/// Cómo se llama cada color, para quien no lo ve.
private let habitColorNames: [String: String] = [
    "#fbbf24": "Ámbar", "#34d399": "Verde", "#60a5fa": "Azul", "#f472b6": "Rosa",
    "#a78bfa": "Violeta", "#fb7185": "Coral", "#2dd4bf": "Turquesa",
    "#fb923c": "Naranja", "#a3e635": "Lima", "#22d3ee": "Cian", "#818cf8": "Índigo",
    "#e879f9": "Fucsia", "#f87171": "Rojo", "#e5e7eb": "Gris claro"
]
private let habitIcons = ["💪", "⭐", "📚", "🥑", "🧠", "🌱", "🎸", "🏃", "💧", "🧘"]

/// Crear y editar usan la misma hoja: si `existing` viene, se precarga y se
/// guarda sobre el mismo id (el historial lo conserva el store).
struct HabitEditorSheet: View {
    let existing: Habit?
    let onSave: (Habit) -> Void
    var onDelete: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.isCompact) private var isCompact

    @State private var title: String
    @State private var icon: String
    @State private var color: String
    @State private var isNumeric: Bool
    @State private var goalText: String
    @State private var unit: String
    @State private var axis: IdentityAxis
    @State private var weeklyTarget: Int?
    @State private var pillar: PillarId?
    @State private var isDiary = false
    /// Se cumple con WHOOP: qué regla, y sus valores mientras se escriben.
    @State private var whoopKind: String?
    @State private var whoopHours = "7"
    @State private var whoopBedtime = "23:30"
    @State private var confirmingDelete = false

    init(existing: Habit? = nil,
         initialPillar: PillarId? = nil,
         initialTitle: String = "",
         onSave: @escaping (Habit) -> Void,
         onDelete: (() -> Void)? = nil) {
        self.existing = existing
        self.onSave = onSave
        self.onDelete = onDelete
        _title = State(initialValue: existing?.title ?? initialTitle)
        _icon = State(initialValue: existing?.icon ?? "💪")
        _color = State(initialValue: existing?.color ?? habitColors[0])
        _isNumeric = State(initialValue: existing?.type == .numeric)
        _goalText = State(initialValue: existing.map { String(Int($0.goal)) } ?? "30")
        _unit = State(initialValue: existing?.unit ?? "min")
        _axis = State(initialValue: existing?.identityAxis ?? .physical)
        _weeklyTarget = State(initialValue: existing?.weeklyTarget)
        _pillar = State(initialValue: existing?.pillar ?? initialPillar)
        _isDiary = State(initialValue: existing?.isDiary ?? false)
        switch existing?.whoopRule {
        case .sleep(let h)?:
            _whoopKind = State(initialValue: "sleep")
            _whoopHours = State(initialValue: h == h.rounded() ? String(Int(h)) : String(h))
        case .bedtime(let m)?:
            _whoopKind = State(initialValue: "bedtime")
            _whoopBedtime = State(initialValue: WhoopRule.text(minutes: m))
        case .workout?:
            _whoopKind = State(initialValue: "workout")
        case nil: break
        }
    }

    private var trimmed: String {
        title.trimmingCharacters(in: .whitespaces)
    }

    private var canSave: Bool { !trimmed.isEmpty }
    private var tint: Color { .tint(color) }

    /// El hábito tal como quedará. Se arma con los mismos datos que se guardan,
    /// así que la vista previa no puede mentir.
    private var draft: Habit {
        Habit(
            id: "preview",
            title: trimmed.isEmpty ? "Tu hábito" : trimmed.uppercased(),
            subtitle: nil,
            type: isNumeric ? .numeric : .boolean,
            goal: max(Double(goalText) ?? 1, 1),
            unit: isNumeric ? unit : nil,
            color: color,
            icon: icon,
            identityAxis: axis,
            logs: ["preview": HabitLog(date: "preview", completed: true,
                                       value: isNumeric ? (Double(goalText) ?? 1) : nil)],
            isDemo: false
        )
    }

    var body: some View {
        SheetShell(
            title: existing == nil ? "Nuevo objetivo" : "Editar objetivo",
            canSave: canSave,
            onCancel: { dismiss() },
            onSave: save,
            onDelete: onDelete == nil ? nil : { confirmingDelete = true }
        ) {
            VStack(alignment: .leading, spacing: 22) {
                preview

                section("Nombre") {
                    DarkField(placeholder: "Entrenar", text: $title)
                }

                section("Ícono") {
                    // En el teléfono, cinco por fila y más grandes: diez en una
                    // fila quedaban apretados y chicos para el dedo.
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6),
                                             count: isCompact ? 5 : 10),
                              alignment: .leading, spacing: 6) {
                        ForEach(habitIcons, id: \.self) { option in
                            Button { icon = option } label: {
                                Text(option)
                                    .font(.system(size: isCompact ? 24 : 16))
                                    .frame(maxWidth: isCompact ? .infinity : 34)
                                    .frame(height: isCompact ? 52 : 34)
                                    .background(
                                        RoundedRectangle(cornerRadius: Radius.control)
                                            .fill(icon == option ? tint.opacity(0.14) : .clear)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: Radius.control)
                                            .stroke(icon == option ? tint.opacity(0.5) : .clear,
                                                    lineWidth: 1)
                                    )
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.pressable)
                        }
                    }
                    .animation(.smooth(duration: 0.2), value: icon)
                }

                section("Color") {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(isCompact ? 30 : 20), spacing: isCompact ? 14 : 10), count: 7),
                              alignment: .leading, spacing: isCompact ? 14 : 12) {
                        ForEach(habitColors, id: \.self) { option in
                            Button { color = option } label: {
                                Circle()
                                    .fill(Color.tint(option))
                                    .frame(width: isCompact ? 30 : 20, height: isCompact ? 30 : 20)
                                    .overlay(
                                        Circle()
                                            .stroke(Color.tint(option).opacity(0.5),
                                                    lineWidth: color == option ? 2 : 0)
                                            .padding(-4)
                                    )
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.pressable)
                            .accessibilityLabel(habitColorNames[option] ?? "Color")
                            .accessibilityAddTraits(color == option ? .isSelected : [])
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // El anillo del elegido sobresale: sin este margen se
                    // cortaba contra el borde izquierdo.
                    .padding(.leading, 5)
                    .padding(.vertical, 5)
                    .animation(.smooth(duration: 0.2), value: color)
                }

                section("Eje de identidad") {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3),
                        spacing: 8
                    ) {
                        ForEach(IdentityAxis.allCases, id: \.self) { option in
                            Chip(label: option.label,
                                 isSelected: axis == option,
                                 tint: tint,
                                 fillsWidth: true) { axis = option }
                        }
                    }
                    .selectionGroup()
                }

                section("Pilar") {
                    VStack(alignment: .leading, spacing: 8) {
                        LazyVGrid(
                            columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3),
                            spacing: 8
                        ) {
                            Chip(label: "Ninguno", isSelected: pillar == nil, tint: tint, fillsWidth: true) { pillar = nil }
                            ForEach(PillarId.allCases, id: \.self) { option in
                                Chip(label: option.label, isSelected: pillar == option,
                                     tint: tint, fillsWidth: true) { pillar = option }
                            }
                        }
                        .selectionGroup()
                        if pillar != nil {
                            Text("Es tu acción diaria por ese pilar. Se marca aquí, en Hábitos; en Pilares sólo se ve cómo va.")
                                .font(.system(size: 10))
                                .foregroundStyle(Palette.textFaint)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                Divider().overlay(Palette.hairlineFaint)

                section("Cada cuánto") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Chip(label: "Todos los días",
                                 isSelected: weeklyTarget == nil, tint: tint) {
                                weeklyTarget = nil
                            }
                            Chip(label: "Veces por semana",
                                 isSelected: weeklyTarget != nil, tint: tint) {
                                if weeklyTarget == nil { weeklyTarget = 4 }
                            }
                            Spacer()
                        }
                        .selectionGroup()

                        if let target = weeklyTarget {
                            HStack(spacing: 6) {
                                ForEach(1...6, id: \.self) { n in
                                    Chip(label: "\(n)", isSelected: target == n, tint: tint) {
                                        weeklyTarget = n
                                    }
                                }
                                Spacer()
                            }
                            .selectionGroup()
                            Text("Al llegar a \(target) esta semana queda tachado y deja de pedirse hasta el lunes.")
                                .font(.system(size: 10))
                                .foregroundStyle(Palette.textFaint)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .animation(.smooth(duration: 0.2), value: weeklyTarget)
                }

                section("Cómo se cumple") {
                    HStack(spacing: 8) {
                        Chip(label: "Sí o no", isSelected: !isNumeric && !isDiary && whoopKind == nil, tint: tint) {
                            isNumeric = false
                            isDiary = false
                            whoopKind = nil
                        }
                        Chip(label: "Una cantidad", isSelected: isNumeric && !isDiary && whoopKind == nil, tint: tint) {
                            isNumeric = true
                            isDiary = false
                            whoopKind = nil
                        }
                        Chip(label: "Al escribir en el Diario", isSelected: isDiary, tint: tint) {
                            isDiary = true
                            isNumeric = false
                            whoopKind = nil
                        }
                        Spacer()
                    }
                    .selectionGroup()
                    HStack(spacing: 8) {
                        Chip(label: "Con WHOOP", isSelected: whoopKind != nil, tint: tint) {
                            if whoopKind == nil { whoopKind = "sleep" }
                            isDiary = false
                            isNumeric = false
                        }
                        Spacer()
                    }
                    if let kind = whoopKind {
                        HStack(spacing: 8) {
                            Chip(label: "Sueño", isSelected: kind == "sleep", tint: tint) { whoopKind = "sleep" }
                            Chip(label: "Hora de acostarte", isSelected: kind == "bedtime", tint: tint) { whoopKind = "bedtime" }
                            Chip(label: "Entrenamiento", isSelected: kind == "workout", tint: tint) { whoopKind = "workout" }
                            Spacer()
                        }
                        .selectionGroup()
                        if kind == "sleep" {
                            HStack(spacing: 8) {
                                Text("Dormir al menos").font(.system(size: 12)).foregroundStyle(Palette.textMuted)
                                DarkField(placeholder: "7", text: $whoopHours, width: 64, kind: .amount)
                                Text("horas").font(.system(size: 12)).foregroundStyle(Palette.textMuted)
                                Spacer()
                            }
                        } else if kind == "bedtime" {
                            HStack(spacing: 8) {
                                Text("Acostarte antes de las").font(.system(size: 12)).foregroundStyle(Palette.textMuted)
                                DarkField(placeholder: "23:30", text: $whoopBedtime, width: 80)
                                Spacer()
                            }
                        }
                        Text("Se marca solo con lo que mide tu WHOOP, hasta una hora después de que lo calcule. También puedes marcarlo a mano.")
                            .font(.system(size: 10))
                            .foregroundStyle(Palette.textFaint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if isDiary {
                        Text("Se cumple solo el día que escribes una nota en el Diario. No se marca a mano: tocarlo te lleva a escribir.")
                            .font(.system(size: 10))
                            .foregroundStyle(Palette.textFaint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if isNumeric {
                    HStack(alignment: .bottom, spacing: 12) {
                        section("Meta") {
                            DarkField(placeholder: "30", text: $goalText, width: 80, kind: .amount)
                        }
                        section("Unidad") {
                            DarkField(placeholder: "min", text: $unit, width: 110)
                        }
                        Spacer()
                    }
                }
            }
            .animation(.smooth(duration: 0.25), value: isNumeric)
        }
        .confirmationDialog(
            "¿Borrar \(existing?.title ?? "este hábito")?",
            isPresented: $confirmingDelete
        ) {
            Button("Borrar hábito y su historial", role: .destructive) {
                onDelete?()
                dismiss()
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Se pierden todos los días registrados. Si solo quieres dejar de verlo, archívalo: conserva su historial.")
        }
    }

    /// La fila real, con el componente real, mostrada como se verá al cumplirla.
    private var preview: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Así se va a ver").microLabelStyle(Palette.textFaint, size: 9)

            HabitRow(
                habit: draft,
                day: "preview",
                weekDots: Array(repeating: false, count: 7),
                weekCount: 0,
                onToggle: {},
                onSetValue: { _ in },
                onSkip: { _ in }
            )
            .allowsHitTesting(false)
        }
    }

    private func save() {
        let goal = isNumeric ? (Double(goalText) ?? 1) : 1
        var habit = Habit(
            id: existing?.id ?? UUID().uuidString,
            title: trimmed.uppercased(),
            subtitle: nil,
            type: isNumeric ? .numeric : .boolean,
            goal: max(goal, 1),
            unit: isNumeric ? unit : nil,
            color: color,
            icon: icon,
            identityAxis: axis,
            logs: [:],
            isDemo: false
        )
        habit.weeklyTarget = weeklyTarget
        habit.pillar = pillar
        habit.setDiary(isDiary, since: HabitDay.key(HabitDay.current()))
        let regla: WhoopRule?
        switch whoopKind {
        case "sleep":   regla = .sleep(hours: Double(whoopHours.replacingOccurrences(of: ",", with: ".")) ?? 7)
        case "bedtime": regla = .bedtime(minutes: WhoopRule.minutes(from: whoopBedtime) ?? 1410)
        case "workout": regla = .workout
        default:        regla = nil
        }
        // Al editar, el día desde el que cuenta no se mueve.
        if let desde = existing?.whoopSince, regla != nil { habit.extras["whoopSince"] = .string(desde) }
        habit.setWhoop(regla, since: HabitDay.key(HabitDay.current()))
        onSave(habit)
        dismiss()
    }

    @ViewBuilder
    private func section<C: View>(_ label: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(label).microLabelStyle(Palette.textFaint, size: 9)
            content()
        }
    }
}

/// Marco compartido de las hojas: título, contenido y los dos botones.
struct SheetShell<Content: View>: View {
    let title: String
    let canSave: Bool
    let onCancel: () -> Void
    let onSave: () -> Void
    var onDelete: (() -> Void)? = nil
    /// Lo que dice el botón que confirma. "Guardar" casi siempre; una hoja
    /// que borra o reinicia dice lo que hace.
    var confirmLabel: String = "Guardar"
    @ViewBuilder var content: Content

    var body: some View {
        #if os(iOS)
        phoneBody
        #else
        desktopBody
        #endif
    }

    #if os(iOS)
    /// En el iPhone, una hoja de iPhone: Cancelar y Guardar arriba, donde
    /// los busca el pulgar y donde los ponen todas las apps, el título al
    /// centro, y el contenido desplazable. Antes era la ventana de la Mac
    /// con los botones abajo a la derecha y un hueco vacío encima.
    private var phoneBody: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Palette.text)
                HStack {
                    Button("Cancelar", action: onCancel)
                        .font(.system(size: 16))
                        .foregroundStyle(Palette.textMuted)
                    Spacer()
                    Button(confirmLabel, action: onSave)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(canSave ? Palette.accent : Palette.textFaint)
                        .disabled(!canSave)
                }
            }
            .buttonStyle(.pressable)
            .padding(.horizontal, 20)
            .padding(.top, 22)
            .padding(.bottom, 14)

            Divider().overlay(Palette.hairlineFaint)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    content
                    if let onDelete {
                        Button(action: onDelete) {
                            Text("Borrar")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Palette.negative)
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .background(RoundedRectangle(cornerRadius: Radius.control)
                                    .fill(Palette.negative.opacity(0.08)))
                        }
                        .buttonStyle(.pressable)
                        .padding(.top, 32)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 20)
                .padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.base)
        .presentationBackground(Palette.base)
        .presentationDragIndicator(.visible)
    }
    #endif

    private var desktopBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Palette.text)
                .padding(.bottom, 22)

            content

            Spacer(minLength: 26)

            HStack(spacing: 10) {
                if let onDelete {
                    Button("Borrar", action: onDelete)
                        .buttonStyle(.pressable)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.negative)
                        .frame(height: 34)
                        .contentShape(Rectangle())
                }

                Spacer()

                Button("Cancelar", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(.pressable)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.textMuted)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .contentShape(Rectangle())

                Button(confirmLabel, action: onSave)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.pressable)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(canSave ? Palette.onAccent : Palette.textFaint)
                    .padding(.horizontal, 20)
                    .frame(height: 34)
                    .background(
                        Capsule().fill(canSave ? Palette.accent : Palette.fill(0.06))
                    )
                    .shadow(color: canSave ? Palette.accent.opacity(0.35) : .clear,
                            radius: 14, y: 3)
                    .contentShape(Capsule())
                    .disabled(!canSave)
                    .animation(.smooth(duration: 0.25), value: canSave)
            }
        }
        .padding(26)
        .sheetWidth(480)
        .background(Palette.base)
    }
}
