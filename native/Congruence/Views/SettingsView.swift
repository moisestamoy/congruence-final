import SwiftUI
#if os(macOS)
import AppKit
import UniformTypeIdentifiers
#else
import UIKit
#endif

/// Configuración: lo que antes eran tres botones sueltos al pie de la barra
/// (apariencia, fondo y cuenta), más empezar de cero. Cada cosa con su nombre
/// y todas las opciones a la vista, en vez de un icono que rota al tocarlo.
struct SettingsView: View {
    var onLogin: () -> Void = {}

    @AppStorage("translucency") private var translucencyRaw = Translucency.medium.rawValue
    @Environment(AuthService.self) private var auth
    @Environment(SyncService.self) private var sync
    @Environment(FinanceStore.self) private var finances
    @Environment(DiaryStore.self) private var tasks
    @Environment(HabitStore.self) private var habits
    @Environment(PillarStore.self) private var pillars
    @Environment(\.isCompact) private var isCompact

    @State private var startingOver = false
    @State private var editingHabitReminder = false
    @State private var editingFinanceReminder = false
    @AppStorage(HabitReminder.enabledKey) private var habitReminderOn = false
    @AppStorage(FinanceReminder.enabledKey) private var financeReminderOn = false
    @AppStorage(FinanceReminder.budgetKey) private var budgetAlertsOn = true
    @AppStorage(FinanceLayout.classicKey) private var financeClassic = false
    @State private var confirmingSignOut = false
    @State private var deletingHabit: Habit?
    @State private var backups: [DataVault.Backup] = []
    @State private var showAllBackups = false
    @State private var restoring: DataVault.Backup?
    /// Lo último que pasó con exportar o restaurar, dicho en una línea.
    @State private var vaultNote: String?
    #if !os(macOS)
    @State private var sharing: SharedFile?
    #endif

    private var sideMargin: CGFloat { isCompact ? 18 : 28 }

    private var financeDetail: String {
        switch (financeReminderOn, budgetAlertsOn) {
        case (true, true):   return "Cierre del día por la noche y presupuesto al 80 % y 100 %."
        case (true, false):  return "Cierre del día por la noche."
        case (false, true):  return "Presupuesto al 80 % y 100 %."
        case (false, false): return "Apagados."
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Text("Configuración")
                    .font(.system(size: isCompact ? 30 : 34, weight: .black))
                    .tracking(-0.8)
                    .foregroundStyle(Palette.text)

                section("Apariencia") {
                    // El tema es siempre el del sistema; no hay nada que elegir.
                    #if os(macOS)
                    row("Fondo de la ventana", detail: "Cuánto deja ver lo que hay detrás.") {
                        options(Translucency.allCases, selected: Translucency(rawValue: translucencyRaw) ?? .medium,
                                label: \.label) { translucencyRaw = $0.rawValue }
                    }
                    divider
                    #endif
                    row("Sonidos", detail: "Al guardar una nota o anotar un movimiento.") {
                        Toggle("", isOn: Binding(get: { tasks.document.soundEnabled },
                                                 set: { _ in tasks.toggleSound() }))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .tint(Palette.accent)
                    }
                }

                section("Finanzas") {
                    row("Diseño anterior", detail: financeClassic
                        ? "Finanzas se ve como antes: sólo la planilla y sus tarjetas."
                        : "Apágalo para la línea de anotar y la planilla con el día de hoy marcado y desplegable.") {
                        Toggle("", isOn: $financeClassic)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .tint(Palette.accent)
                    }
                }

                section("Avisos") {
                    row("Hábitos", detail: habitReminderOn
                        ? "Un recordatorio si a esa hora no marcaste nada."
                        : "Apagado.") {
                        action("Cambiar…") { editingHabitReminder = true }
                    }
                    divider
                    row("Finanzas", detail: financeDetail) {
                        action("Cambiar…") { editingFinanceReminder = true }
                    }
                }

                section("Cuenta") {
                    if let session = auth.session {
                        row(session.email, detail: sync.statusLine) {
                            action("Sincronizar ahora") { Task { await sync.refresh() } }
                        }
                        divider
                        row("Cerrar sesión", detail: "Tus datos quedan en la nube y en este equipo.") {
                            action("Cerrar sesión", tint: Palette.negative) { confirmingSignOut = true }
                        }
                    } else {
                        row("Sin cuenta", detail: "Entra para sincronizar con tus otros equipos.") {
                            action("Entrar", action: onLogin)
                        }
                    }
                }

                if !habits.archivedHabits.isEmpty {
                    section("Hábitos archivados") {
                        ForEach(Array(habits.archivedHabits.enumerated()), id: \.element.id) { i, habit in
                            if i > 0 { divider }
                            row(habit.title.unshouted, detail: archivedDetail(habit)) {
                                HStack(spacing: 8) {
                                    action("Restaurar") {
                                        withAnimation(.smooth(duration: 0.25)) {
                                            habits.setArchived(false, for: habit.id)
                                        }
                                    }
                                    action("Borrar", tint: Palette.negative) { deletingHabit = habit }
                                }
                            }
                        }
                    }
                }

                section("Datos") {
                    row("Exportar todo", detail: vaultNote ?? "Hábitos, diario, finanzas y pilares en un solo archivo.") {
                        action("Exportar…", action: export)
                    }
                    divider
                    row("Empezar de cero", detail: "Elige desde qué mes cuenta la app y qué se borra para llegar limpio.") {
                        action("Empezar de cero…", tint: Palette.negative) { startingOver = true }
                    }
                }

                if !backups.isEmpty {
                    section("Copias de seguridad") {
                        let visibles = showAllBackups ? backups : Array(backups.prefix(6))
                        ForEach(Array(visibles.enumerated()), id: \.element.id) { i, copia in
                            if i > 0 { divider }
                            row(copia.title, detail: Self.backupDate.string(from: copia.date).sentenceCased) {
                                action("Restaurar…") { restoring = copia }
                            }
                        }
                        if backups.count > 6 {
                            divider
                            row(showAllBackups ? "Mostrando las \(backups.count)" : "Hay \(backups.count) copias",
                                detail: "Se guardan solas: cada versión que baja de la nube y antes de cada cambio grande.") {
                                action(showAllBackups ? "Ver menos" : "Ver todas") {
                                    withAnimation(.smooth(duration: 0.25)) { showAllBackups.toggle() }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.top, isCompact ? 16 : 28)
            .padding(.bottom, 40)
            .frame(maxWidth: 672, alignment: .leading)
            .padding(.horizontal, sideMargin)
            .frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $editingHabitReminder) { HabitReminderSheet() }
        .sheet(isPresented: $editingFinanceReminder) { FinanceReminderSheet() }
        .sheet(isPresented: $startingOver) {
            FreshStartSheet(budget: finances.document.config.monthlyFixedBudget)
        }
        .confirmationDialog("¿Cerrar sesión?", isPresented: $confirmingSignOut) {
            Button("Cerrar sesión", role: .destructive) { sync.signOut() }
            Button("Cancelar", role: .cancel) {}
        }
        .confirmationDialog(
            "¿Borrar \(deletingHabit?.title.unshouted ?? "este hábito")?",
            isPresented: Binding(get: { deletingHabit != nil },
                                 set: { if !$0 { deletingHabit = nil } })
        ) {
            Button("Borrar hábito y su historial", role: .destructive) {
                if let h = deletingHabit { habits.remove(h.id) }
                deletingHabit = nil
            }
            Button("Cancelar", role: .cancel) { deletingHabit = nil }
        } message: {
            Text("Se pierden todos los días registrados.")
        }
        .confirmationDialog(
            "¿Restaurar esta copia?",
            isPresented: Binding(get: { restoring != nil },
                                 set: { if !$0 { restoring = nil } }),
            presenting: restoring
        ) { copia in
            Button("Restaurar", role: .destructive) { restore(copia) }
            Button("Cancelar", role: .cancel) { restoring = nil }
        } message: { copia in
            Text("\(restoreScope(copia)) vuelve a como estaba el \(Self.backupDate.string(from: copia.date)). Antes se guarda una copia de cómo está todo ahora.")
        }
        .onAppear { backups = DataVault.list() }
        #if !os(macOS)
        .sheet(item: $sharing) { ShareSheet(url: $0.url) }
        #endif
        #if DEBUG
        // open Congruence.app --args -debugStartOver YES
        .onAppear {
            if UserDefaults.standard.bool(forKey: "debugStartOver") { startingOver = true }
        }
        #endif
    }

    // MARK: - Datos

    private static let backupDate = DateFormatter.es("EEEE d 'de' MMMM, HH:mm")

    private func archivedDetail(_ habit: Habit) -> String {
        let dias = habit.logs.values.filter(\.completed).count
        return dias == 1 ? "1 día cumplido. Su historial está intacto."
                         : "\(dias) días cumplidos. Su historial está intacto."
    }

    private func restoreScope(_ copia: DataVault.Backup) -> String {
        switch copia.kind {
        case .habits:   return "Tus hábitos y sus marcas"
        case .tasks:    return "Tu diario"
        case .finances: return "Tus finanzas"
        case .pillars:  return "Tus pilares"
        case .all:      return "Todo"
        }
    }

    private func restore(_ copia: DataVault.Backup) {
        restoring = nil
        do {
            try DataVault.restore(copia, habits: habits, tasks: tasks, finances: finances, pillars: pillars)
            vaultNote = "Copia restaurada. La de antes quedó guardada en la lista."
        } catch {
            vaultNote = (error as? LocalizedError)?.errorDescription ?? "No se pudo restaurar."
        }
        backups = DataVault.list()
    }

    private func export() {
        guard let data = DataVault.export(habits: habits.document, tasks: tasks.document,
                                          finances: finances.document, pillars: pillars.document) else {
            vaultNote = "No se pudo armar el archivo."
            return
        }
        #if os(macOS)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = DataVault.exportFileName()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
            vaultNote = "Exportado en \(url.lastPathComponent)."
        } catch {
            vaultNote = "No se pudo guardar el archivo."
        }
        #else
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(DataVault.exportFileName())
        do {
            try data.write(to: url, options: .atomic)
            sharing = SharedFile(url: url)
        } catch {
            vaultNote = "No se pudo armar el archivo."
        }
        #endif
    }

    // MARK: - Piezas

    private var divider: some View {
        Divider().overlay(Palette.hairlineFaint)
    }

    private func section<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).microLabelStyle(Palette.textMuted, size: 10)
            VStack(alignment: .leading, spacing: 0) { content() }
                .background(RoundedRectangle(cornerRadius: Radius.card).fill(Palette.panel))
                .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(Palette.hairlineFaint, lineWidth: 1))
        }
    }

    private func row<C: View>(_ title: String, detail: String, @ViewBuilder control: () -> C) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 16) {
                rowText(title, detail)
                Spacer(minLength: 12)
                control()
            }
            VStack(alignment: .leading, spacing: 10) {
                rowText(title, detail)
                control()
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private func rowText(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.text)
                .lineLimit(1)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(Palette.textFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func options<T: Hashable>(_ all: [T], selected: T, label: KeyPath<T, String>,
                                      pick: @escaping (T) -> Void) -> some View {
        HStack(spacing: 6) {
            ForEach(all, id: \.self) { o in
                Chip(label: o[keyPath: label], isSelected: o == selected) {
                    withAnimation(.smooth(duration: 0.25)) { pick(o) }
                }
            }
        }
        .fixedSize()
    }

    private func action(_ title: String, tint: Color = Palette.accent, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(tint)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(Capsule().fill(tint.opacity(0.10)))
                .overlay(Capsule().stroke(tint.opacity(0.25), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .fixedSize()
    }
}

#if !os(macOS)
/// Un archivo listo para compartir.
private struct SharedFile: Identifiable {
    let url: URL
    var id: String { url.path }
}

/// La hoja de compartir del sistema.
private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif
