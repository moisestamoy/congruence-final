import SwiftUI

struct FinancesView: View {
    @Environment(FinanceStore.self) private var store
    @Environment(\.isCompact) private var isCompact

    @AppStorage("fin_horizon") private var horizon = 2
    @State private var viewYear: Int
    @State private var viewMonth: Int

    @State private var dayDetails: String?
    @State private var newTransaction = false
    @Environment(\.phonePlus) private var phonePlus
    @State private var editingBudget = false
    @State private var restarting = false
    @State private var showingGoals = false
    @State private var showingAlerts = false
    @AppStorage("fin.alerts.seen") private var seenAlerts = 0
    @State private var bellBounce = 0
    @State private var startingMonth = false
    @State private var editingAccounts = false
    /// Lo deja la notificación de la noche al tocar "Anotar".
    @AppStorage(FinanceReminder.addNowKey) private var addNow = false
    /// El día para el que "Sí, anotar" abrió un gasto.
    @State private var addingOn: String?
    /// "Diseño anterior" en Configuración: sin línea, franja ni panel.
    @AppStorage(FinanceLayout.classicKey) private var classic = false
    @AppStorage(FinanceLayout.sidePanelKey) private var sidePanel = true

    init() {
        let c = FinanceEngine.calendar.dateComponents([.year, .month], from: Date())
        _viewYear = State(initialValue: c.year!)
        _viewMonth = State(initialValue: c.month!)
    }

    private var doc: FinancesDocument { store.document }

    var body: some View {
        let months = FinanceEngine.months(from: viewYear, viewMonth, horizon: horizon, doc: doc)
        let viewed = months.first.map { FinanceEngine.stats(for: $0, doc: doc) } ?? .init()

        let lowest = classic ? nil : FinanceEngine.lowestDay(months)
        let bigThreshold = max(200, doc.config.monthlyFixedBudget * 0.25)

        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header(alerts: FinanceAlerts.scan(months))
                MonthStartBanner(onStart: { startingMonth = true })
                DayCloseBanner(onAddExpense: { addingOn = $0 })
                MetricCards(doc: doc, stats: viewed,
                            onSetBalance: { store.setCurrentBalance($0) },
                            onOpenGoals: { showingGoals = true },
                            onEditAccounts: { editingAccounts = true })
                if !classic {
                    FinanceSummaryStrip(lowest: lowest, doc: doc)
                }
                controlBar

                if !classic && sidePanel && !isCompact {
                    HStack(alignment: .top, spacing: 22) {
                        monthGrid(months, lowest: lowest?.date, bigThreshold: bigThreshold)
                        FinanceSidePanel(doc: doc, onHide: {
                            withAnimation(.smooth(duration: 0.25)) { sidePanel = false }
                        })
                        .frame(width: 300)
                    }
                } else {
                    monthGrid(months, lowest: lowest?.date, bigThreshold: bigThreshold)
                    if !classic && isCompact {
                        FinanceSidePanel(doc: doc)
                    }
                }

                LazyVGrid(columns: grid(520), spacing: 22) {
                    if let primero = months.first {
                        PayablesCard(month: primero, doc: doc)
                        CashFlowCard(month: primero, doc: doc)
                    }
                    AnnualCard(doc: doc)
                }

                LazyVGrid(columns: grid(520), spacing: 22) {
                    CategoryBreakdown(stats: viewed, doc: doc,
                                      title: FinDate.monthTitle(viewYear, viewMonth))
                    CategoryBudgetsPanel(stats: viewed, doc: doc)
                }
            }
            .padding(isCompact ? 16 : 28)
            .frame(maxWidth: 1800)
            .frame(maxWidth: .infinity)
        }
        // En el teléfono, la planilla abre en el día de hoy.
        .onAppear {
            guard !classic, isCompact else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                proxy.scrollTo(FinDate.todayKey(), anchor: .center)
            }
        }
        }
        .sheet(item: Binding(get: { dayDetails.map(DayKey.init) },
                             set: { dayDetails = $0?.id })) { key in
            DayDetailsSheet(date: key.id)
        }
        .sheet(item: Binding(get: { addingOn.map(DayKey.init) },
                             set: { addingOn = $0?.id })) { key in
            TransactionSheet(mode: .new(date: key.id, type: .expense, askDate: false))
        }
        // El + de la barra del teléfono, en Finanzas, anota un movimiento.
        .onChange(of: phonePlus.tick) { newTransaction = true }
        .onChange(of: addNow, initial: true) {
            guard addNow else { return }
            addNow = false
            newTransaction = true
        }
        .sheet(isPresented: $newTransaction) {
            TransactionSheet(mode: .new(date: FinDate.todayKey(), type: .expense, askDate: true))
        }
        .sheet(isPresented: $editingBudget) {
            BudgetSheet(year: viewYear, month: viewMonth)
        }
        .sheet(isPresented: $showingGoals) { SavingsGoalsSheet() }
        .sheet(isPresented: $startingMonth) { MonthStartSheet() }
        .sheet(isPresented: $editingAccounts) { AccountsSheet() }
        #if DEBUG
        // open Congruence.app --args -debugOpenGoals YES
        .onAppear {
            if UserDefaults.standard.bool(forKey: "debugOpenGoals") { showingGoals = true }
        }
        #endif
        .sheet(isPresented: $showingAlerts) {
            AlertsSheet(alerts: FinanceAlerts.scan(
                FinanceEngine.months(from: viewYear, viewMonth, horizon: horizon, doc: doc)), doc: doc)
        }
        .sheet(isPresented: $restarting) {
            RestartSheet(budget: doc.config.monthlyFixedBudget)
        }
        // Si el ciclo empieza más adelante, se abre en ese mes y no en uno
        // que todavía no cuenta.
        .onChange(of: doc.config.cycleStartYearMonth, initial: true) {
            if let inicio = FinanceEngine.pendingStart(doc: doc) {
                viewYear = inicio.year
                viewMonth = inicio.month
            }
        }
    }

    private func monthGrid(_ months: [MonthProjection], lowest: String?, bigThreshold: Double) -> some View {
        LazyVGrid(columns: grid(560), spacing: 22) {
            ForEach(months) { month in
                MonthTable(month: month, doc: doc,
                           onOpenDay: { dayDetails = $0 },
                           onSetDaily: { dia, valor in
                               if let valor { store.setDailyBudget(valor, on: dia) }
                               else { store.clearDailyBudget(on: dia) }
                           },
                           enhanced: !classic,
                           lowestDate: lowest,
                           bigThreshold: bigThreshold,
                           onAddOn: { addingOn = $0 })
            }
        }
    }

    /// Varias columnas si entran; en el teléfono, una.
    private func grid(_ minimum: CGFloat) -> [GridItem] {
        isCompact
            ? [GridItem(.flexible(), alignment: .top)]
            : [GridItem(.adaptive(minimum: minimum), spacing: 22, alignment: .top)]
    }

    // MARK: - Encabezado

    private func header(alerts: [FinanceAlerts.Alert]) -> some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Finanzas")
                    .font(.system(size: isCompact ? 30 : 40, weight: .black))
                    .tracking(-1)
                    .foregroundStyle(Palette.text)
                if !isCompact {
                    Text("Realidad financiera · tú decides qué hacer con ella")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(FinPalette.accent.opacity(0.6))
                }
            }
            Spacer()
            alertsButton(alerts)
            Button { newTransaction = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus").font(.system(size: 10, weight: .bold))
                    Text("Movimiento").font(.system(size: 11, weight: .bold)).tracking(1).textCase(.uppercase)
                }
                .foregroundStyle(Palette.onAccent)
                .padding(.horizontal, isCompact ? 12 : 16)
                .frame(height: 36)
                .background(FinPalette.accent, in: RoundedRectangle(cornerRadius: Radius.row))
                .shadow(color: FinPalette.accent.opacity(0.3), radius: 12)
            }
            .buttonStyle(.pressable)
            .keyboardShortcut("n", modifiers: .command)
            .help("Nuevo ingreso o gasto (⌘N)")
        }
    }

    /// La campana cuenta los tramos en riesgo o en déficit de lo que estás
    /// viendo. Roja si alguno cae por debajo de cero.
    private func alertsButton(_ alerts: [FinanceAlerts.Alert]) -> some View {
        let criticas = alerts.contains(where: \.critical)
        return Button {
            seenAlerts = alerts.count
            showingAlerts = true
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: alerts.isEmpty ? "bell" : "bell.badge")
                    .symbolEffect(.bounce, value: bellBounce)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(alerts.isEmpty ? Palette.textFaint
                                     : criticas ? FinPalette.expense : Palette.warning)
                    .frame(width: 36, height: 36)
                    .background(RoundedRectangle(cornerRadius: Radius.row).fill(Palette.fill(0.04)))
                    .overlay(RoundedRectangle(cornerRadius: Radius.row).stroke(Palette.hairlineFaint, lineWidth: 1))
                if !alerts.isEmpty {
                    Text("\(alerts.count)")
                        .font(.system(size: 8, weight: .black)).monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .frame(minWidth: 15, minHeight: 15)
                        .background(Capsule().fill(criticas ? FinPalette.expense : Palette.warning))
                        .offset(x: 5, y: -5)
                }
            }
        }
        .buttonStyle(.pressable)
        // Se mueve una sola vez por cada aviso que no habías visto, no cada
        // vez que abres la pantalla.
        .onAppear { ringIfNew(alerts.count) }
        .onChange(of: alerts.count) { _, n in ringIfNew(n) }
        .help(alerts.isEmpty ? "Sin alertas" : alerts.count == 1 ? "1 tramo en riesgo o déficit" : "\(alerts.count) tramos en riesgo o déficit")
        .accessibilityLabel("Alertas")
        .accessibilityValue(alerts.isEmpty ? "Sin alertas" : alerts.count == 1 ? "1 tramo en riesgo o déficit" : "\(alerts.count) tramos en riesgo o déficit")
    }

    private func ringIfNew(_ count: Int) {
        if count > seenAlerts {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { bellBounce += 1 }
        }
        seenAlerts = count
    }

    // MARK: - Barra de control

    @ViewBuilder
    private var controlBar: some View {
        if isCompact {
            VStack(spacing: 10) {
                if !classic { FinanceQuickLine() }
                HStack(spacing: 10) {
                    restartButton
                    horizonPicker
                    Spacer(minLength: 0)
                    budgetButton
                }
                monthNavigator
            }
        } else {
            HStack(spacing: 10) {
                restartButton
                horizonPicker
                if !classic {
                    FinanceQuickLine().frame(maxWidth: 440)
                }
                Spacer()
                if !classic && !sidePanel {
                    Button { withAnimation(.smooth(duration: 0.25)) { sidePanel = true } } label: {
                        Image(systemName: "sidebar.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Palette.textMuted)
                            .frame(width: 34, height: 34)
                            .background(Palette.fill(0.04), in: RoundedRectangle(cornerRadius: Radius.row))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .help("Mostrar el panel del costado")
                    .accessibilityLabel("Mostrar el panel del costado")
                }
                budgetButton
                monthNavigator
            }
        }
    }

    private var restartButton: some View {
        Button { restarting = true } label: {
            Image(systemName: "arrow.counterclockwise")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(FinPalette.expense)
                .frame(width: 34, height: 34)
                .background(FinPalette.expense.opacity(0.10), in: RoundedRectangle(cornerRadius: Radius.row))
                .overlay(RoundedRectangle(cornerRadius: Radius.row).stroke(FinPalette.expense.opacity(0.2), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .help("Reiniciar: nuevo ciclo o borrado total")
        .accessibilityLabel("Reiniciar finanzas")
    }

    private var horizonPicker: some View {
        HStack(spacing: 4) {
            ForEach([1, 2, 3, 4, 12], id: \.self) { m in
                Button { withAnimation(.smooth(duration: 0.3)) { horizon = m } } label: {
                    Text(m == 12 ? "1A" : "\(m)M")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.4)
                        .foregroundStyle(horizon == m ? FinPalette.income : Palette.textFaint)
                        .frame(minWidth: isCompact ? 30 : 34, minHeight: 28)
                        .background(
                            RoundedRectangle(cornerRadius: Radius.control)
                                .fill(horizon == m ? FinPalette.accent.opacity(0.18) : .clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
            }
        }
        .padding(3)
        .background(Palette.fill(0.04), in: RoundedRectangle(cornerRadius: Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(Palette.fill(0.07), lineWidth: 1))
    }

    private var budgetButton: some View {
        Button { editingBudget = true } label: {
            HStack(spacing: 6) {
                Image(systemName: "function").font(.system(size: 10, weight: .bold))
                if !isCompact {
                    Text("Presupuesto").font(.system(size: 10, weight: .bold)).tracking(1.4).textCase(.uppercase)
                }
            }
            .foregroundStyle(FinPalette.income)
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(FinPalette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: Radius.row))
            .overlay(RoundedRectangle(cornerRadius: Radius.row).stroke(FinPalette.accent.opacity(0.2), lineWidth: 1))
        }
        .buttonStyle(.pressable)
        .help("Presupuesto del mes")
        .accessibilityLabel("Presupuesto del mes")
    }

    private var monthNavigator: some View {
        HStack(spacing: 0) {
            navButton("chevron.left") { shift(-1) }
                .accessibilityLabel("Mes anterior")
            Text(rangeTitle)
                .font(.system(size: 11, weight: .bold))
                .tracking(0.8)
                .textCase(.uppercase)
                .foregroundStyle(Palette.text.opacity(0.85))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(minWidth: 190, maxWidth: isCompact ? .infinity : nil)
            navButton("chevron.right") { shift(1) }
                .accessibilityLabel("Mes siguiente")
        }
        .padding(3)
        .background(Palette.inputBackground, in: RoundedRectangle(cornerRadius: Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(Palette.fill(0.05), lineWidth: 1))
    }

    private var rangeTitle: String {
        let first = FinDate.monthTitle(viewYear, viewMonth)
        guard horizon > 1 else { return first }
        var (y, m) = (viewYear, viewMonth)
        for _ in 1..<horizon { (y, m) = FinanceEngine.next(y, m) }
        return "\(first) – \(FinDate.monthTitle(y, m))"
    }

    private func shift(_ delta: Int) {
        withAnimation(.smooth(duration: 0.25)) {
            (viewYear, viewMonth) = delta > 0
                ? FinanceEngine.next(viewYear, viewMonth)
                : FinanceEngine.previous(viewYear, viewMonth)
        }
    }

    private func navButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Palette.textMuted)
                .frame(width: 30, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
    }
}

private struct DayKey: Identifiable { let id: String }

// MARK: - Tarjetas de métricas (MetricCardsRow.tsx)

struct MetricCards: View {
    let doc: FinancesDocument
    let stats: FinanceEngine.MonthStats
    let onSetBalance: (Double) -> Void
    var onOpenGoals: () -> Void = {}
    var onEditAccounts: () -> Void = {}

    @State private var editingBalance = false
    @State private var draft = ""
    @State private var confirmingIncome = false
    @Environment(\.isCompact) private var isCompact

    private func money(_ n: Double) -> String { Money.format(n, doc: doc) }

    /// El saldo al final de ESTE mes (el de hoy), aunque estés mirando otro.
    private var projectedEnd: Double {
        let c = FinanceEngine.calendar.dateComponents([.year, .month], from: Date())
        return FinanceEngine.months(from: c.year!, c.month!, horizon: 1, doc: doc)
            .first?.days.last?.balance ?? 0
    }

    /// Lo que tienes hoy de verdad: tus bancos, sin lo que falta cobrar.
    private var holdings: FinanceEngine.Holdings { FinanceEngine.holdings(doc: doc) }
    private var currentBalance: Double { holdings.today }

    /// Los ingresos sin confirmar hasta fin de este mes.
    private var pending: [FinanceEngine.PendingIncome] { FinanceEngine.pendingIncome(doc: doc) }

    /// Lo que falta pagar de ESTE mes según el plan: fijos y diario.
    private var commitments: Double {
        let c = FinanceEngine.calendar.dateComponents([.year, .month], from: Date())
        return FinanceEngine.months(from: c.year!, c.month!, horizon: 1, doc: doc).first
            .map { FinanceEngine.stats(for: $0, doc: doc).planRemaining } ?? 0
    }

    private var currentSaved: Double {
        let year = String(FinanceEngine.calendar.component(.year, from: Date()))
        return currentBalance + doc.savingsEntries
            .filter { $0.date.hasPrefix(year) }
            .reduce(0) { $0 + $1.amount }
    }

    var body: some View {
        if stats.income == 0 && stats.expenses == 0 {
            FinCard(padding: 44) {
                VStack(spacing: 10) {
                    Image(systemName: "chart.line.uptrend.xyaxis")
                        .font(.system(size: 26))
                        .foregroundStyle(Palette.textFaint)
                    Text("Sin datos para este período")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Palette.textMuted)
                    Text("Registra ingresos y gastos para ver tu realidad financiera. Los números, tal como son, sin juicios.")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.textFaint)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
            }
        } else if isCompact {
            // En el teléfono, un carrusel: se ve una entera y asoma la
            // siguiente. Una debajo de otra se comían dos pantallas antes de
            // llegar a la planilla.
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    Group {
                        projectedCard.staggeredAppear(0)
                        netFlowCard.staggeredAppear(1)
                        paceCard.staggeredAppear(2)
                        goalCard.staggeredAppear(3)
                    }
                    .containerRelativeFrame(.horizontal, count: 10, span: 9, spacing: 12)
                }
                .fixedSize(horizontal: false, vertical: true)
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        } else {
            // Las cuatro a la misma altura: en fila si entran, si no de a dos.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 16) {
                    projectedCard.staggeredAppear(0)
                    netFlowCard.staggeredAppear(1)
                    paceCard.staggeredAppear(2)
                    goalCard.staggeredAppear(3)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 1000)

                VStack(spacing: 16) {
                    HStack(alignment: .top, spacing: 16) {
                        projectedCard.staggeredAppear(0); netFlowCard.staggeredAppear(1)
                    }
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(alignment: .top, spacing: 16) {
                        paceCard.staggeredAppear(2); goalCard.staggeredAppear(3)
                    }
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).microLabelStyle(Palette.textFaint, size: 9)
    }

    /// Los números grandes cuentan hasta el nuevo valor en vez de saltar:
    /// registrar un gasto se ve como lo que es, un cambio.
    private func bigNumber(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 32, weight: .black))
            .monospacedDigit()
            .tracking(-0.5)
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .contentTransition(.numericText())
            .animation(.smooth(duration: 0.5), value: text)
    }

    /// Lo de hoy en grande; lo que esperas, debajo y dicho como lo que es.
    /// Antes lo grande era la proyección a fin de mes y un ingreso contaba
    /// al llegar su fecha: daba la sensación de tener plata que no había entrado.
    private var projectedCard: some View {
        let h = holdings
        let porCobrar = pending.reduce(0) { $0 + $1.event.amount }
        let compromisos = commitments
        let libre = h.today - compromisos
        return FinCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    label("Tienes hoy")
                    Spacer()
                    Button {
                        if h.usesAccounts { onEditAccounts() } else {
                            draft = String(format: "%g", h.today)
                            editingBalance = true
                        }
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Palette.textFaint)
                            .frame(width: 22, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .help(h.usesAccounts ? "Corrige el saldo de tus bancos" : "Corrige tu saldo real de hoy")
                    .accessibilityLabel("Corregir saldo")
                }
                bigNumber((h.today < 0 ? "-" : "") + money(h.today),
                          color: h.today >= 0 ? Palette.text : FinPalette.expense)

                if editingBalance {
                    HStack(spacing: 6) {
                        TextField("", text: $draft)
                            .textFieldStyle(.plain)
                            .fieldKind(.signed)
                            .font(.system(size: 12, design: .monospaced))
                            .padding(.horizontal, 8)
                            .frame(width: 110, height: 24)
                            .background(Palette.fill(0.08), in: RoundedRectangle(cornerRadius: Radius.inner))
                            .onSubmit(commitBalance)
                        Button("✓", action: commitBalance).buttonStyle(.pressable)
                            .foregroundStyle(FinPalette.income)
                            .accessibilityLabel("Guardar saldo")
                        Button("✕") { editingBalance = false }.buttonStyle(.pressable)
                            .foregroundStyle(Palette.textFaint)
                            .keyboardShortcut(.cancelAction)
                            .accessibilityLabel("Cancelar")
                    }
                    .font(.system(size: 12, weight: .bold))
                }

                if porCobrar > 0 {
                    VStack(spacing: 6) {
                        HoldingsBar(have: max(0, h.today), pending: porCobrar)
                        HStack {
                            Text("En tus cuentas").microLabelStyle(Palette.textFaint, size: 8)
                            Spacer()
                            Button { confirmingIncome = true } label: {
                                HStack(spacing: 4) {
                                    Text("Falta cobrar \(money(porCobrar))")
                                        .font(.system(size: 10, weight: .bold)).monospacedDigit()
                                    Image(systemName: "chevron.right").font(.system(size: 7, weight: .bold))
                                }
                                .foregroundStyle(FinPalette.income)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.pressable)
                            .help("Marca lo que ya entró")
                        }
                    }
                }

                // Cada banco con su saldo de hoy; o la invitación a separarlos.
                AccountBalancesList(doc: doc, onEdit: onEditAccounts)

                Divider().overlay(Palette.fill(0.05))

                VStack(spacing: 6) {
                    outlook("Compromisos del mes", "− " + money(compromisos), Palette.textMuted)
                    outlook("Libre hoy, sin contar cobros", (libre < 0 ? "-" : "") + money(libre),
                            libre < 0 ? FinPalette.expense : Palette.text, strong: true)
                    if porCobrar > 0 {
                        outlook("Si cobras todo", (libre + porCobrar < 0 ? "-" : "") + money(libre + porCobrar),
                                Palette.textMuted)
                    }
                }

                if doc.monthlyGoal > 0 {
                    let reached = stats.net >= doc.monthlyGoal
                    VStack(spacing: 6) {
                        HStack {
                            Text("Meta mensual").microLabelStyle(Palette.textFaint, size: 8)
                            Spacer()
                            Text("\(money(max(0, stats.net))) / \(money(doc.monthlyGoal))")
                                .font(.system(size: 9, weight: .bold))
                                .monospacedDigit()
                                .foregroundStyle(reached ? FinPalette.income : Palette.textMuted)
                        }
                        ProgressLine(value: stats.net / doc.monthlyGoal,
                                     color: reached ? FinPalette.income : FinPalette.daily)
                    }
                }
            }
        }
        .sheet(isPresented: $confirmingIncome) { PendingIncomeSheet() }
    }

    private func outlook(_ nombre: String, _ valor: String, _ color: Color, strong: Bool = false) -> some View {
        HStack {
            Text(nombre).font(.system(size: 11)).foregroundStyle(Palette.textMuted).lineLimit(1)
            Spacer(minLength: 8)
            Text(valor).font(.system(size: 11, weight: strong ? .bold : .semibold)).monospacedDigit()
                .foregroundStyle(color)
                .contentTransition(.numericText())
        }
    }

    private func commitBalance() {
        let normalized = draft.replacingOccurrences(of: ".", with: "")
            .replacingOccurrences(of: ",", with: ".")
        // Acepta "21563", "21.563" (de-DE) y "21563.5".
        if let v = Double(draft.replacingOccurrences(of: ",", with: ".")) ?? Double(normalized) {
            onSetBalance(v)
        }
        editingBalance = false
    }

    /// Lo real hasta hoy arriba, lo proyectado abajo. Mezclarlos hacía que un
    /// mes sin un solo gasto mostrara -$1.500 como si ya hubiera pasado.
    /// Un mes que todavía no empezó sólo tiene proyección, y así se dice.
    private var netFlowCard: some View {
        let futuro = stats.spent == 0 && stats.incomeSoFar == 0 && stats.planRemaining > 0
        let valor = futuro ? stats.net : stats.netSoFar
        return FinCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    label(futuro ? "Flujo neto proyectado" : "Flujo neto hasta hoy")
                    Spacer()
                    Image(systemName: valor >= 0 ? "plus" : "minus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(valor >= 0 ? FinPalette.accent : FinPalette.expense)
                }
                bigNumber((valor >= 0 ? "+" : "-") + money(valor),
                          color: valor >= 0 ? FinPalette.income : FinPalette.expense)
                HStack {
                    Label(money(futuro ? stats.income : stats.incomeSoFar), systemImage: "plus")
                        .foregroundStyle(Palette.textFaint)
                    Spacer()
                    Label(money(futuro ? stats.expenses : stats.spent), systemImage: "minus")
                        .foregroundStyle(Palette.textFaint)
                }
                .font(.system(size: 11))
                .monospacedDigit()
                .labelStyle(TightLabel())
                if !futuro && (stats.planRemaining > 0 || stats.incomePending > 0) {
                    VStack(alignment: .leading, spacing: 3) {
                        if stats.incomePending > 0 {
                            Text("Por cobrar: \(money(stats.incomePending))")
                        }
                        Text("Al cierre del mes\(stats.incomePending > 0 ? ", si cobras" : ""): \(stats.net < 0 ? "-" : "+")\(money(stats.net))")
                    }
                    .font(.system(size: 10)).monospacedDigit()
                    .foregroundStyle(Palette.textFaint)
                }
            }
        }
    }

    private var paceCard: some View {
        let ratio = stats.income > 0 ? abs(stats.expenses) / stats.income : 0
        let color: Color = ratio > 0.9 ? Color(light: Color(hex: "#b45309"), dark: Color(hex: "#f59e0b")) : ratio > 0.7 ? Color(light: Color(hex: "#a16207"), dark: Color(hex: "#eab308")) : FinPalette.accent
        return FinCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    label("Ritmo de gasto vs ingresos")
                    Spacer()
                    Image(systemName: ratio > 0.9 ? "exclamationmark.circle" : "arrow.down.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(ratio > 0.9 ? Color(light: Color(hex: "#b45309"), dark: Color(hex: "#f59e0b")) : Palette.textFaint)
                }
                if stats.income == 0 && stats.expenses > 0 {
                    // Sin ingresos no hay ritmo que medir; decir "0 %, dentro
                    // del rango habitual" era falso.
                    bigNumber("Sin ingresos", color: Palette.textMuted)
                    ProgressLine(value: 0, color: color, height: 5)
                    Text("Registra tu sueldo para ver el ritmo")
                        .microLabelStyle(Palette.textFaint, size: 8)
                } else {
                    bigNumber("\(Int((ratio * 100).rounded()))%", color: Palette.text)
                    ProgressLine(value: ratio, color: color, height: 5)
                    Text(ratio > 0.9 ? "Gasto elevado respecto a ingresos" : "Dentro del rango habitual")
                        .microLabelStyle(Palette.textFaint, size: 8)
                }
            }
        }
    }

    private var goalCard: some View {
        let goal = doc.annualGoal
        let saved = currentSaved
        let progress = min(saved / goal, 1)
        // Se llega a la meta con lo que ahorras al mes (ingresos menos
        // gastos), no con lo que ganas: con 2.000 de sueldo y 1.900 de gasto
        // antes decía 10 meses cuando son muchos más.
        let ahorroMensual = stats.net
        let monthsToGoal: Int? = ahorroMensual > 0 && saved < goal
            ? Int(((goal - saved) / ahorroMensual).rounded(.up)) : nil
        return FinCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    label("Velocidad meta anual")
                    Spacer()
                    Image(systemName: "trophy").font(.system(size: 12, weight: .bold))
                        .foregroundStyle(FinPalette.goal)
                }
                if saved >= goal {
                    Text("¡Meta cumplida!").font(.system(size: 26, weight: .black))
                        .foregroundStyle(FinPalette.income)
                    Text("Alcanzaste \(money(goal)) este año")
                        .font(.system(size: 11)).foregroundStyle(FinPalette.income.opacity(0.6))
                } else if let monthsToGoal,
                          let target = FinanceEngine.calendar.date(byAdding: .month, value: monthsToGoal, to: Date()) {
                    bigNumber(DateFormatter.es("MMM yy").string(from: target).sentenceCased, color: Palette.text)
                    Text("en \(monthsToGoal) meses · ahorrando \(money(ahorroMensual))/mes")
                        .font(.system(size: 11)).foregroundStyle(Palette.textFaint)
                } else {
                    Text("—").font(.system(size: 26, weight: .black)).foregroundStyle(Palette.textFaint)
                    Text(stats.income > 0 ? "Este mes no queda ahorro para la meta"
                                          : "Registra ingresos para proyectar")
                        .font(.system(size: 11)).foregroundStyle(Palette.textFaint)
                }
                VStack(spacing: 6) {
                    HStack {
                        Text(money(saved)).foregroundStyle(Palette.textFaint)
                        Spacer()
                        Text("\(Int((progress * 100).rounded()))%").foregroundStyle(FinPalette.goal)
                    }
                    .font(.system(size: 9, weight: .bold))
                    .monospacedDigit()
                    ProgressLine(value: progress, color: FinPalette.goal)
                    HStack {
                        Text("Ver metas y aportes")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(FinPalette.goal.opacity(0.8))
                        Spacer()
                        Text("meta: \(money(goal))").font(.system(size: 9)).foregroundStyle(Palette.textFaint)
                    }
                }
            }
        }
        .hoverHighlight(Radius.card)
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpenGoals)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Ver metas y aportes", onOpenGoals)
        .help("Metas de ahorro y aportes")
    }
}

/// Lo que ya tienes frente a lo que falta cobrar, en una sola línea.
private struct HoldingsBar: View {
    let have: Double
    let pending: Double

    var body: some View {
        let total = max(have + pending, 1)
        GeometryReader { geo in
            HStack(spacing: 2) {
                Capsule().fill(Palette.text.opacity(0.75))
                    .frame(width: max(4, (geo.size.width - 2) * have / total))
                Capsule().fill(FinPalette.income.opacity(0.28))
            }
        }
        .frame(height: 5)
        .animation(.smooth(duration: 0.6), value: have)
        .animation(.smooth(duration: 0.6), value: pending)
        .accessibilityHidden(true)
    }
}

private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 8, weight: .bold))
            configuration.title
        }
    }
}

// MARK: - Categorías del mes (CategoryBreakdownWidget)

struct CategoryBreakdown: View {
    let stats: FinanceEngine.MonthStats
    let doc: FinancesDocument
    let title: String

    private static let colors = ["#6366f1", "#f59e0b", "#3b82f6", "#ef4444", "#f97316",
                                 "#a855f7", "#10b981", "#ec4899"].map(Color.tint)

    var body: some View {
        FinCard(padding: 24) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("En qué se va").font(.system(size: 17, weight: .bold)).foregroundStyle(Palette.text)
                    Text(title).microLabelStyle(Palette.textFaint, size: 9)
                    Spacer()
                    Text(Money.format(stats.spent, doc: doc))
                        .font(.system(size: 13, weight: .bold)).monospacedDigit()
                        .foregroundStyle(FinPalette.expense)
                }
                if stats.categories.isEmpty {
                    Text("Todavía no hay gastos este mes.").font(.system(size: 12)).foregroundStyle(Palette.textFaint)
                } else {
                    ForEach(Array(stats.categories.enumerated()), id: \.element.name) { i, cat in
                        let color = Self.colors[i % Self.colors.count]
                        VStack(spacing: 6) {
                            HStack {
                                Circle().fill(color).frame(width: 7, height: 7)
                                Text(cat.name).font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Palette.textMuted)
                                Spacer()
                                Text(Money.format(cat.value, doc: doc))
                                    .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                                    .foregroundStyle(Palette.text)
                                Text(stats.spent > 0 ? "\(Int((cat.value / stats.spent * 100).rounded()))%" : "")
                                    .font(.system(size: 10)).monospacedDigit()
                                    .foregroundStyle(Palette.textFaint)
                                    .frame(width: 34, alignment: .trailing)
                            }
                            ProgressLine(value: stats.spent > 0 ? cat.value / stats.spent : 0,
                                         color: color.opacity(0.8), height: 3)
                        }
                    }
                }
                if stats.unrecorded > 0 {
                    Text("\"Sin anotar\" son días que ya pasaron sin nada anotado: el saldo les cobra el diario entero. Ciérralos desde el aviso de arriba o anota lo que gastaste.")
                        .font(.system(size: 10)).foregroundStyle(Palette.textFaint)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if stats.planRemaining > 0 {
                    HStack {
                        Text("Plan para lo que queda del mes")
                        Spacer()
                        Text(Money.format(stats.planRemaining, doc: doc)).monospacedDigit()
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.textFaint)
                    .padding(.top, 4)
                }
            }
        }
    }
}
