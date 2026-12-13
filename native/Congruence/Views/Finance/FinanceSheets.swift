import SwiftUI

// MARK: - Detalle del día (DayDetailsModal.tsx)

/// A diferencia de la web, muestra también los fijos recurrentes que caen este
/// día aunque se hayan creado otro mes — en la web sólo aparecían el mes de origen.
struct DayDetailsSheet: View {
    let date: String

    @Environment(FinanceStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var editing: DayTransaction?
    @State private var adding: FlowType?

    private var transactions: [DayTransaction] { store.transactions(on: date) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(DateFormatter.es("d 'de' MMMM, yyyy").string(from: FinDate.date(date)))
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Palette.text)
                    Text("Detalles del día").microLabelStyle(Palette.textFaint, size: 9)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Palette.textMuted)
                        .frame(width: 28, height: 28)
                        .background(Palette.fill(0.05), in: Circle())
                }
                .buttonStyle(.pressable)
                .keyboardShortcut(.cancelAction)
            }
            .padding(.bottom, 24)

            section(.income)
                .padding(.bottom, 26)
            section(.expense)
        }
        .padding(26)
        .sheetWidth(440)
        .background(Palette.base)
        .sheet(item: $editing) { tx in
            TransactionSheet(mode: .edit(tx, onDate: date))
        }
        .sheet(item: Binding(get: { adding.map(AddKey.init) }, set: { adding = $0?.type })) { key in
            TransactionSheet(mode: .new(date: date, type: key.type, askDate: false))
        }
    }

    private func section(_ type: FlowType) -> some View {
        let items = transactions.filter { $0.type == type }
        let color = type == .income ? FinPalette.income : FinPalette.expense
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(type == .income ? "Entradas" : "Salidas").microLabelStyle(color, size: 10)
                Spacer()
                Button { adding = type } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus").font(.system(size: 9, weight: .bold))
                        Text("Agregar").font(.system(size: 10, weight: .bold)).tracking(1).textCase(.uppercase)
                    }
                    .foregroundStyle(color)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: Radius.inner))
                }
                .buttonStyle(.pressable)
            }
            if items.isEmpty {
                Text(type == .income ? "No hay entradas" : "No hay salidas")
                    .font(.system(size: 12)).italic()
                    .foregroundStyle(Palette.textFaint)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            } else {
                ForEach(items) { tx in
                    Button { editing = tx } label: { row(tx, color: color) }
                        .buttonStyle(.pressable)
                        .contextMenu {
                            // Sólo desde el día en que debía entrar: antes no hay nada que confirmar.
                            if tx.type == .income, tx.source == .event, date <= FinDate.todayKey(),
                               date >= (store.document.config.confirmIncomeSince ?? FinancialConfig.confirmIncomeDefault) {
                                let recibido = store.document.config.isReceived(tx.id, on: date)
                                Button(recibido ? "Todavía no entró" : "Ya entró") {
                                    store.setReceived(!recibido, eventId: tx.id, date: date)
                                }
                            }
                        }
                }
            }
        }
    }

    private func row(_ tx: DayTransaction, color: Color) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(tx.category.isEmpty ? "Sin categoría" : tx.category)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Palette.text)
                if let note = tx.note, !note.isEmpty {
                    Text(note).font(.system(size: 11)).foregroundStyle(Palette.textFaint).lineLimit(1)
                }
            }
            if tx.isRecurring {
                HStack(spacing: 3) {
                    Image(systemName: "repeat").font(.system(size: 8, weight: .bold))
                    Text("Fijo").font(.system(size: 9, weight: .bold)).textCase(.uppercase)
                }
                .foregroundStyle(FinPalette.recurring)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(FinPalette.recurring.opacity(0.12), in: Capsule())
                .help("Se repite el día \(tx.date.suffix(2)) de cada mes")
            }
            Spacer()
            if tx.type == .income, tx.source == .event {
                let recibido = store.document.config.isReceived(tx.id, on: date)
                Text(recibido ? "Recibido" : "Por cobrar")
                    .font(.system(size: 9, weight: .bold)).textCase(.uppercase)
                    .foregroundStyle(recibido ? FinPalette.income : Palette.textMuted)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background((recibido ? FinPalette.income : Palette.textMuted).opacity(0.12), in: Capsule())
            }
            Text((tx.type == .income ? "+" : "-") + Money.format(tx.amount, doc: store.document))
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(color)
        }
        .padding(12)
        .background(color.opacity(0.05), in: RoundedRectangle(cornerRadius: Radius.row))
        .overlay(RoundedRectangle(cornerRadius: Radius.row).stroke(color.opacity(0.12), lineWidth: 1))
        .contentShape(Rectangle())
    }
}

// MARK: - Lo que falta cobrar

/// Los ingresos planificados que todavía no entraron. Un ingreso cuenta como
/// plata tuya cuando lo marcas acá, no cuando llega su fecha.
struct PendingIncomeSheet: View {
    @Environment(FinanceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// El banco elegido para cada ingreso, antes de confirmarlo.
    @State private var bancos: [String: String] = [:]

    private var doc: FinancesDocument { store.document }

    var body: some View {
        let lista = FinanceEngine.pendingIncome(doc: doc)
        let hoy = FinDate.todayKey()
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Falta cobrar")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Palette.text)
                    Text("Cuenta como tuyo cuando lo marcas").microLabelStyle(Palette.textFaint, size: 9)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Palette.textMuted)
                        .frame(width: 28, height: 28)
                        .background(Palette.fill(0.05), in: Circle())
                }
                .buttonStyle(.pressable)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Cerrar")
            }
            .padding(.bottom, 20)

            if lista.isEmpty {
                Text("Todo lo de este mes ya entró.")
                    .font(.system(size: 13)).foregroundStyle(Palette.textFaint)
                    .frame(maxWidth: .infinity).padding(.vertical, 24)
            } else {
                VStack(spacing: 10) {
                    ForEach(lista) { item in fila(item, hoy: hoy) }
                }
            }
        }
        #if os(iOS)
        // En el teléfono la hoja es más alta que la lista: que empiece arriba.
        .frame(maxHeight: .infinity, alignment: .top)
        .presentationDetents([.medium, .large])
        #endif
        .padding(26)
        .sheetWidth(440)
        .background(Palette.base)
    }

    private func fila(_ item: FinanceEngine.PendingIncome, hoy: String) -> some View {
        let e = item.event
        let llego = item.date <= hoy
        let fecha = DateFormatter.es("d 'de' MMMM").string(from: FinDate.date(item.date))
        let cuentas = doc.config.accounts
        let elegido = bancos[item.id] ?? e.account
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(e.category.isEmpty ? "Ingreso" : e.category)
                        .font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.text)
                    Text(llego ? (item.date == hoy ? "Se esperaba hoy" : "Se esperaba el \(fecha)")
                               : "Se espera el \(fecha)")
                        .font(.system(size: 11)).foregroundStyle(Palette.textFaint)
                }
                Spacer()
                Text("+" + Money.format(e.amount, doc: doc))
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(FinPalette.income.opacity(llego ? 1 : 0.55))
            }
            if llego {
                if !cuentas.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: 6) {
                            ForEach(cuentas) { c in
                                Chip(label: c.name, isSelected: elegido == c.id, tint: FinPalette.income) {
                                    bancos[item.id] = c.id
                                }
                            }
                        }
                        .selectionGroup()
                    }
                    .scrollIndicators(.hidden)
                }
                Button {
                    withAnimation(.smooth(duration: 0.3)) {
                        store.setReceived(true, eventId: e.id, date: item.date, account: elegido)
                    }
                } label: {
                    Text(cuentas.isEmpty || elegido != nil ? "Ya entró" : "Ya entró, sin banco")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(FinPalette.income)
                        .frame(maxWidth: .infinity).frame(height: 30)
                        .background(FinPalette.income.opacity(0.12), in: RoundedRectangle(cornerRadius: Radius.inner))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
            }
        }
        .padding(12)
        .background(Palette.nested, in: RoundedRectangle(cornerRadius: Radius.row))
        .overlay(RoundedRectangle(cornerRadius: Radius.row).stroke(Palette.hairlineFaint, lineWidth: 1))
    }
}

private struct AddKey: Identifiable {
    let type: FlowType
    var id: String { type.rawValue }
}

// MARK: - Movimiento: alta y edición (TransactionModal.tsx)

struct TransactionSheet: View {
    enum Mode {
        case new(date: String, type: FlowType, askDate: Bool)
        /// `onDate`: el día desde el que lo abriste. En un recurrente puede no
        /// ser su fecha original.
        case edit(DayTransaction, onDate: String)
    }

    let mode: Mode

    @Environment(FinanceStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var type: FlowType
    @State private var date: Date
    @State private var amountText: String
    @State private var category: String
    @State private var note: String
    @State private var isRecurring: Bool
    @State private var account: String?
    @State private var creatingAccounts = false
    @State private var confirmingDelete = false
    /// "café 3,5 ayer revolut": escrito de corrido, llena el formulario.
    @State private var quickText = ""
    @State private var quickParsed = false
    @FocusState private var quickFocused: Bool
    /// El último banco usado: lo normal es pagar casi todo con el mismo.
    @AppStorage("fin.lastAccount") private var lastAccount = ""

    init(mode: Mode) {
        self.mode = mode
        switch mode {
        case .new(let d, let t, _):
            _type = State(initialValue: t)
            _date = State(initialValue: FinDate.date(d))
            _amountText = State(initialValue: "")
            _category = State(initialValue: "")
            _note = State(initialValue: "")
            _isRecurring = State(initialValue: false)
            _account = State(initialValue: UserDefaults.standard.string(forKey: "fin.lastAccount").flatMap { $0.isEmpty ? nil : $0 })
        case .edit(let tx, _):
            _type = State(initialValue: tx.type)
            _date = State(initialValue: FinDate.date(tx.date))
            _amountText = State(initialValue: MonthTable.plain(tx.amount))
            _category = State(initialValue: tx.category)
            _note = State(initialValue: tx.note ?? "")
            _isRecurring = State(initialValue: tx.isRecurring)
            _account = State(initialValue: tx.account)
        }
    }

    private var editing: DayTransaction? {
        if case .edit(let tx, _) = mode { return tx }
        return nil
    }

    private var asksForDateAndType: Bool {
        switch mode {
        case .new(_, _, let ask): return ask
        case .edit: return true
        }
    }

    private var amount: Double? {
        guard let v = Double(amountText.replacingOccurrences(of: ",", with: ".")), v > 0 else { return nil }
        return (v * 100).rounded() / 100
    }

    private var tint: Color { type == .income ? FinPalette.income : FinPalette.expense }

    private var categories: [String] {
        var list = type == .income ? FinanceCategories.income : FinanceCategories.expense
        // Una categoría que ya existe en tus datos pero no está en la lista (p. ej.
        // "🍔 Comida fuera") se ofrece igual, para no cambiártela al editar.
        if !category.isEmpty && !list.contains(category) { list.insert(category, at: 0) }
        return list
    }

    private var title: String {
        if editing != nil { return type == .income ? "Editar ingreso" : "Editar gasto" }
        return type == .income ? "Nueva entrada" : "Nuevo gasto"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 18, weight: .bold)).foregroundStyle(tint)
                if !asksForDateAndType {
                    Text(DateFormatter.es("d 'de' MMMM").string(from: date))
                        .microLabelStyle(Palette.textFaint, size: 9)
                }
            }

            if editing == nil { quickLine }

            recurringToggle

            if asksForDateAndType {
                HStack(alignment: .top, spacing: 14) {
                    field("¿Qué tipo?") {
                        HStack(spacing: 6) {
                            Chip(label: "Gasto", isSelected: type == .expense, tint: FinPalette.expense,
                                 fillsWidth: true) { type = .expense }
                            Chip(label: "Ingreso", isSelected: type == .income, tint: FinPalette.income,
                                 fillsWidth: true) { type = .income }
                        }
                        .selectionGroup()
                    }
                    field("¿Cuándo?") {
                        DatePicker("", selection: $date, displayedComponents: .date)
                            .labelsHidden()
                            .datePickerStyle(.compact)
                            .environment(\.locale, Locale(identifier: "es"))
                    }
                }
            }

            field("Monto (\(Money.symbol(for: store.document.config.currency)))") {
                TextField("", text: $amountText, prompt: Text("0,00"))
                    .textFieldStyle(.plain)
                    .fieldKind(.amount)
                    .font(.system(size: 26, weight: .bold, design: .monospaced))
                    .foregroundStyle(Palette.text)
                    .padding(.horizontal, 14)
                    .frame(height: 52)
                    .background(Palette.inputBackground, in: RoundedRectangle(cornerRadius: Radius.row))
                    .overlay(RoundedRectangle(cornerRadius: Radius.row)
                        .stroke(amount != nil ? tint.opacity(0.5) : Palette.hairlineFaint, lineWidth: 1))
            }

            field("Categoría") {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 6)], spacing: 6) {
                        ForEach(categories, id: \.self) { c in
                            Chip(label: c, isSelected: category == c, tint: tint, fillsWidth: true) {
                                category = c
                            }
                        }
                    }
                    .selectionGroup()
                }
                .frame(maxHeight: 150)
            }

            let cuentas = store.document.config.accounts
            if !cuentas.isEmpty {
                field(type == .income ? "Entra a" : "Sale de") {
                    ScrollView(.horizontal) {
                        HStack(spacing: 6) {
                            ForEach(cuentas) { c in
                                Chip(label: c.name, isSelected: account == c.id, tint: tint) { account = c.id }
                            }
                            Chip(label: "Sin cuenta", isSelected: selectedAccount == nil, tint: tint) { account = nil }
                        }
                        .selectionGroup()
                    }
                    .scrollIndicators(.hidden)
                }
            } else {
                // Sin bancos todavía: desde aquí mismo se pueden crear.
                Button { creatingAccounts = true } label: {
                    Label("Separar por bancos", systemImage: "building.columns")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.textFaint)
                }
                .buttonStyle(.pressable)
                .sheet(isPresented: $creatingAccounts) { AccountsSheet() }
            }

            field("Descripción (opcional)") {
                DarkField(placeholder: "Detalles…", text: $note)
            }

            HStack(spacing: 10) {
                if editing != nil {
                    Button("Borrar") { confirmingDelete = true }
                        .buttonStyle(.pressable)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.negative)
                }
                Spacer()
                Button("Cancelar") { dismiss() }
                    .buttonStyle(.pressable)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.textMuted)
                    .keyboardShortcut(.cancelAction)
                Button(action: save) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                        Text(editing != nil ? "Guardar cambios" : "Agregar")
                    }
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(amount != nil ? Palette.onAccent : Palette.textFaint)
                    .padding(.horizontal, 20)
                    .frame(height: 36)
                    .background(Capsule().fill(amount != nil ? tint : Palette.fill(0.06)))
                    .shadow(color: amount != nil ? tint.opacity(0.35) : .clear, radius: 12, y: 3)
                }
                .buttonStyle(.pressable)
                .disabled(amount == nil)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(26)
        .sheetScroll()
        .sheetWidth(480)
        .background(Palette.base)
        .animation(.smooth(duration: 0.2), value: type)
        .confirmationDialog("¿Borrar este registro?", isPresented: $confirmingDelete) {
            Button("Borrar", role: .destructive) {
                if let editing { store.delete(editing) }
                dismiss()
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            if editing?.isRecurring == true {
                Text("Es un fijo recurrente: se borra de todos los meses.")
            }
        }
    }

    /// Una línea para escribir el gasto como lo dirías. Lo que entiende se
    /// ve abajo en el formulario; Enter lo guarda.
    private var quickLine: some View {
        HStack(spacing: 10) {
            Image(systemName: quickParsed ? "checkmark.circle.fill" : "text.cursor")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(quickParsed ? FinPalette.income : Palette.textFaint)
                .contentTransition(.symbolEffect(.replace))
            ZStack(alignment: .leading) {
                if quickText.isEmpty {
                    Text("Escríbelo: café 3,5 ayer revolut")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Palette.textFaint.opacity(0.7))
                        .allowsHitTesting(false)
                }
                TextField("", text: $quickText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Palette.text)
                    .focused($quickFocused)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { if quickParsed { save() } }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(Palette.inputBackground, in: RoundedRectangle(cornerRadius: Radius.row))
        .overlay(RoundedRectangle(cornerRadius: Radius.row)
            .stroke(quickParsed ? FinPalette.income.opacity(0.5) : Palette.hairlineFaint, lineWidth: 1))
        .onChange(of: quickText) { applyQuick() }
        .onAppear {
            // Abrir y escribir, sin tocar nada antes.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { quickFocused = true }
        }
    }

    private func applyQuick() {
        let doc = store.document
        guard let p = QuickExpense.parse(quickText, accounts: doc.config.accounts,
                                         learned: QuickExpense.learnedCategories(doc.realExpenses))
        else { quickParsed = false; return }
        quickParsed = true
        type = .expense
        amountText = MonthTable.plain(p.amount)
        category = p.category
        note = p.what
        if let dia = p.date { date = FinDate.date(dia) }
        if let banco = p.account { account = banco }
    }

    private var recurringToggle: some View {
        let day = Calendar.current.component(.day, from: date)
        return Button { isRecurring.toggle() } label: {
            HStack(spacing: 12) {
                Image(systemName: "repeat")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(isRecurring ? Color(light: Color(hex: "#5b21b6"), dark: Color(hex: "#c4b5fd")) : Palette.textFaint)
                    .frame(width: 32, height: 32)
                    .background(
                        RoundedRectangle(cornerRadius: Radius.control)
                            .fill(isRecurring ? FinPalette.recurring.opacity(0.3) : Palette.fill(0.05))
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(isRecurring ? "Se repite cada mes" : "Repetir cada mes")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(isRecurring ? Color(light: Color(hex: "#4c1d95"), dark: Color(hex: "#ddd6fe")) : Palette.textMuted)
                    Text(isRecurring
                         ? "Se suma el día \(day) de todos los meses"
                         : "Para fijos: alquiler, salario, suscripciones…")
                        .font(.system(size: 10))
                        .foregroundStyle(isRecurring ? FinPalette.recurring : Palette.textFaint)
                }
                Spacer()
                Capsule()
                    .fill(isRecurring ? FinPalette.recurring : Palette.fill(0.1))
                    .frame(width: 40, height: 22)
                    .overlay(alignment: isRecurring ? .trailing : .leading) {
                        Circle().fill(.white).frame(width: 16, height: 16).padding(3)
                    }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: Radius.card)
                    .fill(isRecurring ? FinPalette.recurring.opacity(0.12) : Palette.fill(0.03))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Radius.card)
                    .stroke(isRecurring ? FinPalette.recurring.opacity(0.5) : Palette.hairline, lineWidth: 1.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .animation(.smooth(duration: 0.2), value: isRecurring)
    }

    /// La cuenta elegida, si todavía existe. Una que borraste no se arrastra.
    private var selectedAccount: String? {
        account.flatMap { id in store.document.config.accounts.contains { $0.id == id } ? id : nil }
    }

    private func save() {
        guard let amount else { return }
        let key = HabitDay.key(date)
        let cat = category.isEmpty ? (type == .income ? "🪙 Otros ingresos" : "📦 Otros") : category
        if let editing {
            store.update(editing, date: key, type: type, amount: amount, category: cat,
                         isRecurring: isRecurring, note: note, account: selectedAccount)
        } else {
            store.add(date: key, type: type, amount: amount, category: cat,
                      isRecurring: isRecurring, note: note, account: selectedAccount)
        }
        if !store.document.config.accounts.isEmpty { lastAccount = selectedAccount ?? "" }
        dismiss()
    }

    @ViewBuilder
    private func field<C: View>(_ label: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).microLabelStyle(Palette.textFaint, size: 9)
            content()
        }
    }
}

// MARK: - Presupuesto mensual

struct BudgetSheet: View {
    let year: Int
    let month: Int

    @Environment(FinanceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    private var currentBudget: Double {
        let ym = String(format: "%04d-%02d", year, month)
        let config = store.document.config
        return config.budgetChanges.sorted { $0.key > $1.key }
            .first { $0.key <= ym }?.value ?? config.monthlyFixedBudget
    }

    private var value: Double? { Double(text.replacingOccurrences(of: ",", with: ".")) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Presupuesto variable").font(.system(size: 18, weight: .bold))
                    .foregroundStyle(FinPalette.income)
                Text("Para comida, salidas y gastos del día a día, desde \(FinDate.monthTitle(year, month)) en adelante.")
                    .font(.system(size: 12)).foregroundStyle(Palette.textFaint)
            }
            DarkField(placeholder: MonthTable.plain(currentBudget), text: $text, kind: .amount)
            if let value, value > 0 {
                let days = FinanceEngine.daysIn(year, month)
                Text("≈ \(Money.format((value / Double(days)).rounded(.up), doc: store.document)) por día")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(FinPalette.daily)
                Text("Borra los ajustes diarios que hayas hecho en ese mes.")
                    .font(.system(size: 11)).foregroundStyle(Palette.textFaint)
            }
            currencyPicker

            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }
                    .buttonStyle(.pressable)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.textMuted)
                    .keyboardShortcut(.cancelAction)
                Button("Guardar") {
                    if let value, value >= 0 { store.setMonthlyBudget(value, year: year, month: month) }
                    dismiss()
                }
                .buttonStyle(.pressable)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(value != nil ? Palette.onAccent : Palette.textFaint)
                .padding(.horizontal, 20)
                .frame(height: 34)
                .background(Capsule().fill(value != nil ? FinPalette.accent : Palette.fill(0.06)))
                .disabled(value == nil)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(26)
        .sheetScroll()
        .sheetWidth(420)
        .background(Palette.base)
        .onAppear { text = MonthTable.plain(currentBudget) }
    }

    /// Se aplica al instante, como en la web: no es parte del presupuesto
    /// que se guarda con el botón.
    private var currencyPicker: some View {
        let actual = Currency(rawValue: store.document.config.currency ?? "EUR") ?? .EUR
        return VStack(alignment: .leading, spacing: 8) {
            Text("Moneda").microLabelStyle(Palette.textFaint, size: 9)
            HStack(spacing: 6) {
                ForEach(Currency.allCases) { c in
                    Button { store.setCurrency(c) } label: {
                        VStack(spacing: 2) {
                            Text(c.symbol).font(.system(size: 13, weight: .bold, design: .monospaced))
                            Text(c.rawValue).font(.system(size: 9, weight: .bold)).tracking(0.6)
                        }
                        .foregroundStyle(actual == c ? FinPalette.income : Palette.textMuted)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(RoundedRectangle(cornerRadius: Radius.control)
                            .fill(actual == c ? FinPalette.accent.opacity(0.14) : Palette.fill(0.04)))
                        .overlay(RoundedRectangle(cornerRadius: Radius.control)
                            .stroke(actual == c ? FinPalette.accent.opacity(0.45) : Palette.hairlineFaint,
                                    lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                }
            }
        }
    }
}
