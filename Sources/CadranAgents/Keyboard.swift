import AppKit
import Carbon.HIToolbox
import SwiftUI

// MARK: - Raccourci global

/// Combinaison choisie par la personne. Aucune par défaut : un raccourci imposé en casserait un autre.
struct Shortcut: Equatable {
    let keyCode: UInt32
    /// Modificateurs au format Carbon (cmdKey, optionKey…).
    let modifiers: UInt32
    /// Nom de la touche au moment du choix, selon le clavier (« K », « Espace », « F5 »).
    let key: String

    var label: String {
        let m: [(Int, String)] = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        return m.filter { modifiers & UInt32($0.0) != 0 }.map(\.1).joined() + key
    }

    /// nil si la touche ne peut pas servir : sans ⌘, ⌥ ou ⌃, elle ne taperait plus rien ailleurs (sauf F1 à F20).
    init?(keyCode: UInt16, flags: NSEvent.ModifierFlags, characters: String?) {
        var m = 0
        if flags.contains(.command) { m |= cmdKey }
        if flags.contains(.option) { m |= optionKey }
        if flags.contains(.control) { m |= controlKey }
        let function = Self.functionKeys[Int(keyCode)]
        guard m != 0 || function != nil else { return nil }
        if flags.contains(.shift) { m |= shiftKey }
        let name = function ?? Self.named[Int(keyCode)] ?? characters?.uppercased().trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty else { return nil }
        self.keyCode = UInt32(keyCode); modifiers = UInt32(m); key = name
    }

    init?(_ d: [String: Any]?) {
        guard let c = d?["code"] as? Int, let m = d?["modifiers"] as? Int, let k = d?["key"] as? String else { return nil }
        keyCode = UInt32(c); modifiers = UInt32(m); key = k
    }
    var stored: [String: Any] { ["code": Int(keyCode), "modifiers": Int(modifiers), "key": key] }

    private static let named: [Int: String] = [
        kVK_Space: tr("Espace"), kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟"]
    private static let functionKeys: [Int: String] = Dictionary(uniqueKeysWithValues: [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20
    ].enumerated().map { ($0.element, "F\($0.offset + 1)") })

    /// Déjà pris par un raccourci actif de macOS (Spotlight, captures…).
    var takenBySystem: Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let all = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        return all.contains {
            $0[kHISymbolicHotKeyEnabled] as? Bool == true
                && $0[kHISymbolicHotKeyCode] as? Int == Int(keyCode)
                && $0[kHISymbolicHotKeyModifiers] as? Int == Int(modifiers)
        }
    }
}

/// Enregistre le raccourci auprès de macOS (`RegisterEventHotKey` : aucune autorisation à donner,
/// l'app ne voit que cette combinaison) et gère sa saisie dans les réglages.
@MainActor
final class HotKeyCenter: ObservableObject {
    static let shared = HotKeyCenter()
    @Published private(set) var shortcut: Shortcut?
    @Published private(set) var recording = false
    @Published private(set) var error: String?
    var onFire: () -> Void = {}

    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var keyMonitor: Any?
    private var focusObserver: NSObjectProtocol?

    func start() {
        shortcut = Shortcut(UserDefaults.standard.dictionary(forKey: "shortcut"))
        register()
    }

    @discardableResult private func register() -> Bool {
        unregister()
        guard let s = shortcut else { return true }
        if handler == nil {
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                MainActor.assumeIsolated { HotKeyCenter.shared.onFire() }
                return noErr
            }, 1, &type, nil, &handler)
        }
        let id = EventHotKeyID(signature: 0x41514544 /* « AQED » */, id: 1)
        return RegisterEventHotKey(s.keyCode, s.modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr
    }

    private func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }

    /// Garde la combinaison si macOS l'accepte, sinon dit pourquoi et remet l'ancienne.
    func set(_ s: Shortcut?) {
        let old = shortcut
        error = nil
        if let s, s.takenBySystem {
            error = tr("\(s.label) est déjà utilisé par macOS.")
        } else {
            shortcut = s
            if !register() {
                error = tr("\(s?.label ?? "") est déjà utilisé par une autre app.")
                shortcut = old
            }
        }
        register()
        UserDefaults.standard.set(shortcut?.stored, forKey: "shortcut")
    }

    func record() {
        guard !recording else { return stopRecording() }
        error = nil
        recording = true
        unregister()   // sinon l'ancienne combinaison ouvrirait la liste au lieu d'être saisie
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            let code = e.keyCode, flags = e.modifierFlags, chars = e.charactersIgnoringModifiers
            MainActor.assumeIsolated { self?.capture(code, flags, chars) }
            return nil
        })
        // Fenêtre quittée pendant la saisie : on abandonne.
        focusObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopRecording() }
        }
    }

    private func capture(_ code: UInt16, _ flags: NSEvent.ModifierFlags, _ chars: String?) {
        let bare = flags.intersection([.command, .option, .control, .shift]).isEmpty
        if bare, Int(code) == kVK_Escape { return stopRecording() }
        guard let s = Shortcut(keyCode: code, flags: flags, characters: chars) else {
            error = tr("Ajoute ⌘, ⌥ ou ⌃ à la touche.")
            return
        }
        stopRecording()
        set(s)
    }

    private func stopRecording() {
        guard recording else { return }
        recording = false
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let focusObserver { NotificationCenter.default.removeObserver(focusObserver) }
        keyMonitor = nil; focusObserver = nil
        register()
    }
}

/// Ligne des réglages : la combinaison, sa saisie, et les touches une fois le panneau ouvert.
struct ShortcutSettings: View {
    @ObservedObject var keys = HotKeyCenter.shared

    var body: some View {
        SettingRow(title: Text("Raccourci clavier"), detail: keys.error.map { Text($0).foregroundColor(.red) },
                   help: Text("Ouvre les sessions depuis n'importe quelle app, sur la première qui t'attend ; une nouvelle pression passe à la suivante. Flèches pour choisir, Entrée pour ouvrir, Espace pour marquer vue ou réessayer, P pour épingler, Tab pour passer aux quotas, Échap pour fermer.")) {
            HStack(spacing: 8) {
                Button(keys.recording ? tr("Tape la combinaison…") : keys.shortcut?.label ?? tr("Choisir…")) { keys.record() }
                    .accessibilityLabel(keys.recording ? "Tape la combinaison, ou Échap pour annuler" : "Raccourci : \(keys.shortcut?.label ?? tr("aucun"))")
                if keys.shortcut != nil, !keys.recording {
                    Button { keys.set(nil) } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Retirer le raccourci")
                        .accessibilityLabel("Retirer le raccourci")
                }
            }
        }
    }
}

// MARK: - Parcours du panneau

/// Ce que le clavier peut viser, dans l'ordre du panneau : les sessions, puis les services.
enum PanelStop: Equatable { case session(String), service(ProviderID) }

enum KeyNav {
    static func stops(sessions: [String], services: [ProviderID]) -> [PanelStop] {
        sessions.map { .session($0) } + services.map { .service($0) }
    }

    /// Voisin de `from`, sans boucler ; disparu entre-temps (session fermée) : le début.
    static func move(_ from: PanelStop?, by d: Int, in stops: [PanelStop]) -> PanelStop? {
        guard let from, let i = stops.firstIndex(of: from) else { return stops.first }
        return stops[min(max(i + d, 0), stops.count - 1)]
    }

    /// Tab : de la liste aux services, et retour.
    static func otherGroup(_ from: PanelStop?, in stops: [PanelStop]) -> PanelStop? {
        if case .session = from { return stops.first { if case .service = $0 { return true }; return false } ?? from }
        return stops.first
    }

    /// Session en attente suivante : les bloquées d'abord, puis celles à lire, en boucle.
    static func nextWaiting(_ list: [AgentSession], after id: String?) -> String? {
        let w = (list.filter(\.blocked) + list.filter(\.unread)).map(\.id)
        guard let id, let i = w.firstIndex(of: id) else { return w.first }
        return w[(i + 1) % w.count]
    }
}

// MARK: - Affichage adapté

/// Réglages d'accessibilité de macOS lus au dessin ; le panneau se redessine quand ils changent.
enum Access {
    /// Imposé par les essais.
    static var forced: (contrast: Bool, shapes: Bool)?
    static var highContrast: Bool { forced?.contrast ?? NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
    static var shapes: Bool { forced?.shapes ?? NSWorkspace.shared.accessibilityDisplayShouldDifferentiateWithoutColor }
    /// Piste vide d'un anneau ou d'une barre.
    static var track: Double { highContrast ? 0.4 : 0.2 }
    /// Aucun texte sous 9 pt.
    static func pt(_ size: CGFloat) -> CGFloat { max(9, size) }
}
