#if os(macOS)
import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Un atajo de teclado de todo el sistema: funciona con Congruence detrás de
/// otra app. Es Carbon (`RegisterEventHotKey`) y no un monitor de eventos,
/// porque éste no pide permiso de Accesibilidad y además se queda con la
/// tecla en vez de sólo mirarla pasar.
final class GlobalHotKey {
    private var ref: EventHotKeyRef?
    private let action: () -> Void

    /// El callback de Carbon es C puro y no puede capturar nada, así que busca
    /// el atajo por su id en esta tabla.
    nonisolated(unsafe) private static var registered: [UInt32: GlobalHotKey] = [:]
    nonisolated(unsafe) private static var handlerInstalled = false

    init?(keyCode: UInt32, modifiers: UInt32, id: UInt32, action: @escaping () -> Void) {
        self.action = action
        Self.installHandlerOnce()
        let hotKeyID = EventHotKeyID(signature: OSType(0x434F_4E47), id: id)  // "CONG"
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID,
                                         GetApplicationEventTarget(), 0, &ref)
        // Si otra app ya tiene esa combinación, macOS la rechaza.
        guard status == noErr else { return nil }
        Self.registered[id] = self
    }

    private static func installHandlerOnce() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject),
                              EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            if let hotKey = GlobalHotKey.registered[id.id] {
                DispatchQueue.main.async { hotKey.action() }
            }
            return noErr
        }, 1, &spec, nil, nil)
    }
}

/// Un panel que acepta teclado sin traer al frente la ventana principal:
/// aparece encima de lo que estés usando, como Spotlight, y al cerrarse te
/// deja exactamente donde estabas.
private final class CapturePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// La captura rápida: ⌘⇧Espacio desde cualquier app, una línea, Enter.
///
/// Un pensamiento aparece cuando aparece, no cuando abres el Diario. Si
/// guardarlo exige cambiar de app y navegar, se pierde justo cuando la cabeza
/// está más cargada. Así que va desde donde estés, no pide título ni
/// categoría ni fecha, y queda como nota de hoy — ordenarla es otro momento.
@MainActor
final class QuickCapture {
    static let shared = QuickCapture()

    private var panel: CapturePanel?
    private var hotKey: GlobalHotKey?
    private weak var store: DiaryStore?
    private weak var finances: FinanceStore?
    /// Si el atajo quedó registrado. Falla si otra app ya usa la combinación.
    private(set) var isActive = false

    func install(store: DiaryStore, finances: FinanceStore) {
        self.store = store
        self.finances = finances
        guard hotKey == nil else { return }
        hotKey = GlobalHotKey(keyCode: UInt32(kVK_Space),
                              modifiers: UInt32(cmdKey | shiftKey), id: 1) { [weak self] in
            self?.toggle()
        }
        isActive = hotKey != nil
        #if DEBUG
        // Para revisar el panel sin el atajo:
        // open Congruence.app --args -debugOpenCapture YES
        if UserDefaults.standard.bool(forKey: "debugOpenCapture") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.show() }
        }
        #endif
    }

    func toggle() {
        if let panel, panel.isVisible { close() } else { show() }
    }

    /// Entiende el gasto con tus bancos y las categorías que ya usaste. Se
    /// arma una vez al abrir el panel, no letra por letra.
    private var parser: (String) -> QuickExpense.Parsed? = { QuickExpense.parse($0) }

    private func show() {
        if let doc = finances?.document {
            let cuentas = doc.config.accounts
            let aprendido = QuickExpense.learnedCategories(doc.realExpenses)
            parser = { QuickExpense.parse($0, accounts: cuentas, learned: aprendido) }
        }
        let vista = QuickCaptureView(symbol: Money.symbol(for: finances?.document.config.currency),
                                     parse: parser,
                                     onSave: { [weak self] texto, comoNota in
                                         self?.save(texto, asNote: comoNota)
                                     },
                                     onCancel: { [weak self] in self?.close() })
        let panel = self.panel ?? makePanel()
        panel.contentView = NSHostingView(rootView: vista)
        position(panel)
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
    }

    private func makePanel() -> CapturePanel {
        let panel = CapturePanel(contentRect: NSRect(x: 0, y: 0, width: 580, height: 132),
                                 styleMask: [.nonactivatingPanel, .borderless],
                                 backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        // Aparece en el escritorio en el que estés, también sobre apps a
        // pantalla completa.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }

    /// Arriba y al centro de la pantalla con el cursor, donde está la mirada.
    private func position(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2,
                                     y: frame.maxY - size.height - frame.height * 0.18))
    }

    private func save(_ texto: String, asNote: Bool) {
        let limpio = texto.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !limpio.isEmpty, let store else { close(); return }
        // Un monto con pocas palabras es un gasto de hoy, salvo que pidas nota.
        if !asNote, let gasto = parser(limpio), let finances {
            // Sale del banco que nombraste o, si no nombraste ninguno, del que
            // usaste la última vez: sin banco el saldo de ninguno se movería.
            let ultimo = UserDefaults.standard.string(forKey: "fin.lastAccount")
            let banco = gasto.account ?? finances.document.config.accounts.first { $0.id == ultimo }?.id
            finances.add(date: gasto.date ?? FinDate.todayKey(), type: .expense, amount: gasto.amount,
                         category: gasto.category, isRecurring: false, note: gasto.what, account: banco)
            SoundEffects.shared.play(.pop, enabled: store.document.soundEnabled)
            flyAway()
            return
        }
        store.addNote(title: Self.title(from: limpio), content: limpio)
        store.markSettled(store.document.notes.first?.id)
        SoundEffects.shared.play(.bell, enabled: store.document.soundEnabled)
        flyAway()
    }

    /// Guardar se ve: el panel se encoge hasta un punto y sube a la barra de
    /// menú, donde vive Congruence. Lo que escribiste se fue a un lugar.
    private func flyAway() {
        guard let panel, let pantalla = panel.screen ?? NSScreen.main,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        else { close(); return }
        let destino = NSRect(x: pantalla.visibleFrame.maxX - 120,
                             y: pantalla.frame.maxY - 14, width: 12, height: 12)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.38
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().setFrame(destino, display: true)
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                panel.orderOut(nil)
                panel.alphaValue = 1
                panel.setContentSize(NSSize(width: 580, height: 132))
            }
        })
    }

    private func close() {
        panel?.orderOut(nil)
    }

    /// Las primeras palabras, sin cortar a mitad de una.
    static func title(from texto: String) -> String {
        let primera = texto.split(separator: "\n").first.map(String.init) ?? texto
        let palabras = primera.split(separator: " ").prefix(7).joined(separator: " ")
        return palabras.count < primera.count ? palabras + "…" : palabras
    }
}

private struct QuickCaptureView: View {
    let symbol: String
    let parse: (String) -> QuickExpense.Parsed?
    let onSave: (String, Bool) -> Void
    let onCancel: () -> Void

    private var expense: QuickExpense.Parsed? { parse(text) }

    /// "de hoy", "de ayer" o "del 3 de diciembre".
    private func when(_ dia: String?) -> String {
        guard let dia else { return "de hoy" }
        let ayer = HabitDay.key(Calendar.current.date(byAdding: .day, value: -1, to: Date())!)
        if dia == ayer { return "de ayer" }
        return "del " + DateFormatter.es("d 'de' MMMM").string(from: FinDate.date(dia))
    }

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                ZStack(alignment: .leading) {
                    if text.isEmpty {
                        Text("¿Qué no quieres seguir sosteniendo?")
                            .font(.system(size: 19, design: .serif))
                            .foregroundStyle(Palette.textFaint.opacity(0.8))
                            .allowsHitTesting(false)
                    }
                    TextField("", text: $text)
                        .textFieldStyle(.plain)
                        .font(.system(size: 19, design: .serif))
                        .foregroundStyle(Palette.text)
                        .focused($focused)
                        .onSubmit { onSave(text, false) }
                }
            }

            if let gasto = expense {
                // Se ve antes de guardarlo: si no era un gasto, ⌘Enter.
                HStack(spacing: 6) {
                    Image(systemName: "dollarsign.circle.fill")
                        .foregroundStyle(Palette.positive)
                    Text("Gasto \(when(gasto.date)): \(QuickExpense.format(gasto.amount, symbol: symbol)) · \(gasto.category)")
                        .foregroundStyle(Palette.text)
                    Text("· ⌘Enter lo guarda como nota")
                        .foregroundStyle(Palette.textFaint)
                }
                .font(.system(size: 11, weight: .medium))
                .padding(.leading, 26)
                .transition(.opacity)
            } else {
                Text("Enter lo guarda en el diario · \"café 12 ayer\" anota un gasto · Esc cierra")
                    .font(.system(size: 10))
                    .foregroundStyle(Palette.textFaint)
                    .padding(.leading, 26)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 20)
        .frame(width: 580, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(Palette.hairline, lineWidth: 1))
        .onExitCommand(perform: onCancel)
        .animation(.smooth(duration: 0.2), value: expense)
        .background {
            Button("") { onSave(text, true) }
                .keyboardShortcut(.return, modifiers: .command)
                .opacity(0)
        }
        .onAppear {
            // El panel tarda un instante en volverse la ventana activa; sin esta
            // espera el foco llega antes y se pierde.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { focused = true }
        }
    }
}
#endif
