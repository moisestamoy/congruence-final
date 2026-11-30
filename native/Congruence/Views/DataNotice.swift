import SwiftUI

/// Un aviso arriba de la sección cuando hay algo de tus datos que atender:
/// un archivo local que no se pudo leer, o la nube que lleva rato sin
/// responder. No aparece por un tropiezo de red suelto.
struct DataNotice: View {
    var onLogin: () -> Void = {}

    @Environment(HabitStore.self) private var habits
    @Environment(FinanceStore.self) private var finances
    @Environment(TaskStore.self) private var tasks
    @Environment(PillarStore.self) private var pillars
    @Environment(AuthService.self) private var auth
    @Environment(SyncService.self) private var sync

    /// Lo que no se pudo leer de este equipo, con su artículo.
    private var unreadable: [String] {
        var partes: [String] = []
        if habits.isUntrusted { partes.append("tus hábitos") }
        if tasks.isUntrusted { partes.append("tus tareas y notas") }
        if finances.isUntrusted { partes.append("tus finanzas") }
        if pillars.isUntrusted { partes.append("tus pilares") }
        return partes
    }

    var body: some View {
        if !unreadable.isEmpty {
            banner(
                title: "No se pudieron leer \(lista(unreadable)) en este equipo.",
                detail: auth.isSignedIn
                    ? "El archivo original quedó en la carpeta de respaldos. Se recuperan de la nube al sincronizar; mientras tanto no se sube nada."
                    : "El archivo original quedó en la carpeta de respaldos. Entra con tu cuenta para recuperarlos de la nube.",
                actionTitle: auth.isSignedIn ? "Sincronizar ahora" : "Entrar",
                action: { if auth.isSignedIn { Task { await sync.refresh() } } else { onLogin() } }
            )
        } else if sync.needsAttention {
            banner(
                title: "Tus cambios no están llegando a la nube.",
                detail: "\(sync.statusLine). Lo que hagas queda guardado en este equipo y se sube cuando vuelva.",
                actionTitle: "Reintentar",
                action: { Task { await sync.refresh() } }
            )
        }
    }

    private func lista(_ partes: [String]) -> String {
        guard partes.count > 1 else { return partes.first ?? "" }
        return partes.dropLast().joined(separator: ", ") + " y " + (partes.last ?? "")
    }

    private func banner(title: String, detail: String, actionTitle: String,
                        action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Palette.warning)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.text)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(actionTitle, action: action)
                .buttonStyle(.pressable)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Palette.warning)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.row).fill(Palette.warning.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: Radius.row)
            .stroke(Palette.warning.opacity(0.25), lineWidth: 1))
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .transition(.opacity)
    }
}
