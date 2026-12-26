import AppKit
import SwiftUI

// MARK: - Services présents sur ce Mac

enum ServiceFinder {
    /// Le service a laissé une trace sur ce Mac : sa CLI, ses fichiers ou son app. Lecture de noms de fichiers seulement.
    static func found(_ id: ProviderID) -> Bool {
        let fm = FileManager.default, h = Tools.home.path
        func any(_ paths: [String]) -> Bool { paths.contains { fm.fileExists(atPath: $0) } }
        switch id {
        case .codex: return Tools.find("codex") != nil || any(["\(h)/.codex"])
        case .claude: return Tools.find("claude") != nil || any(["\(h)/.claude"])
        case .antigravity: return Tools.find("agy") != nil || any(["/Applications/Antigravity.app", "\(h)/Applications/Antigravity.app"])
        // gh seul ne dit rien : beaucoup l'ont sans abonnement Copilot.
        case .copilot: return any(["\(h)/.copilot", "\(h)/.config/github-copilot"])
        case .cursor: return any([CursorProvider.database])
        case .vibe: return any([Vibe.root.path])
        }
    }
}

// MARK: - Une action par problème

/// Ce que la personne peut faire quand un quota n'est pas lisible.
enum ServiceFix: Equatable {
    /// CLI absente : la page d'installation officielle.
    case install(tool: String, page: URL)
    /// Commande à coller dans le Terminal. L'app ne la lance jamais elle-même.
    case command(String, signIn: Bool)

    var label: String {
        switch self {
        case .install(let tool, _): return tr("Installer \(tool)")
        case .command(let c, _): return tr("Copier « \(c) »")
        }
    }

    /// Bouton de la bulle, étroite : la commande elle-même est dans la phrase (`advice`).
    var shortLabel: String {
        if case .command = self { return tr("Copier la commande") }
        return label
    }

    var advice: String {
        if case .command(let c, _) = self { return tr(" Lance « \(c) » dans le Terminal.") }
        return ""
    }

    /// Mot sous l'anneau, à la place d'un tiret.
    var word: String? {
        switch self {
        case .install: return tr("Installer")
        case .command(_, let signIn): return signIn ? tr("Connecter") : nil
        }
    }

    static func install(_ id: ProviderID) -> ServiceFix? {
        let (tool, page): (String, String)
        switch id {
        case .codex: (tool, page) = ("codex", "https://developers.openai.com/codex/cli")
        case .claude: (tool, page) = ("claude", "https://code.claude.com/docs/en/setup")
        case .antigravity: (tool, page) = ("agy", "https://antigravity.google/docs/cli")
        case .copilot: (tool, page) = ("gh", "https://cli.github.com")
        case .cursor, .vibe: return nil
        }
        return URL(string: page).map { .install(tool: tool, page: $0) }
    }

    /// Codex et Claude Code : l'échec de lecture dit quoi faire.
    static func of(_ f: LiveLimits.Failure?, _ id: ProviderID) -> ServiceFix? {
        let tool = id == .codex ? "codex" : "claude"
        switch f {
        case .missing: return install(id)
        case .signIn: return .command(id == .codex ? "codex login" : "claude auth login", signIn: true)
        case .outdated: return .command("\(tool) update", signIn: false)
        default: return nil
        }
    }

    @MainActor func perform() {
        switch self {
        case .install(_, let page): NSWorkspace.shared.open(page)
        case .command(let c, _):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(c, forType: .string)
            UsageStore.shared.noteCopied(c)
        }
    }
}

/// Indique à l'app où se trouve une CLI qu'elle ne trouve pas.
@MainActor
func chooseTool(_ name: String) {
    let panel = NSOpenPanel()
    panel.message = tr("Choisis le programme « \(name) ».")
    panel.showsHiddenFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    NSApp.activate(ignoringOtherApps: true)
    guard panel.runModal() == .OK, let url = panel.url, FileManager.default.isExecutableFile(atPath: url.path) else { return }
    Tools.setPath(url.path, for: name)
    UsageStore.shared.refresh(force: true)
}

// MARK: - Accueil

/// Fenêtre du premier lancement : les services trouvés, une action par problème, le bord et l'ouverture
/// à la connexion. Une seule page, rouvrable depuis Général.
@MainActor
final class WelcomeWindow: NSObject, NSWindowDelegate {
    static let shared = WelcomeWindow()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let hc = NSHostingController(rootView: WelcomeView(prefs: .shared, store: .shared, onDone: { [weak self] in self?.window?.close() }))
            hc.sizingOptions = [.preferredContentSize]
            let w = NSWindow(contentViewController: hc)
            w.title = tr("Bienvenue dans Cadran Agents")
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            // La vue n'a pas encore sa taille : centrée trop tôt, la fenêtre descendait sous l'écran.
            hc.view.layoutSubtreeIfNeeded()
            w.setContentSize(hc.view.fittingSize)
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        Prefs.shared.welcomePending = false
        window = nil
    }
}

struct WelcomeView: View {
    @ObservedObject var prefs: Prefs
    @ObservedObject var store: UsageStore
    @ObservedObject var login = LoginItem.shared
    let onDone: () -> Void

    var body: some View {
        let found = ProviderID.allCases.filter(ServiceFinder.found)
        let others = ProviderID.allCases.filter { !found.contains($0) }
        VStack(spacing: 0) {
            Form {
                Section {
                    ForEach(found) { row($0) }
                    if found.isEmpty {
                        Text("Aucun service trouvé. Ajoute celui que tu utilises : l'app te dira comment le brancher.")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text(found.isEmpty ? "Services" : found.count == 1 ? "1 service trouvé sur ce Mac" : "\(found.count) services trouvés sur ce Mac")
                }
                if !others.isEmpty {
                    Section("Non trouvés") { ForEach(others) { row($0) } }
                }
                Section("Panneau") {
                    Picker("Bord de l'écran", selection: $prefs.edge) {
                        ForEach([DockEdge.left, .top, .right]) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    RestPicker(prefs: prefs)
                    Toggle("Ouvrir à l'ouverture de session", isOn: Binding(get: { login.enabled }, set: { login.set($0) }))
                    if let e = login.error { Text(e).font(.callout).foregroundStyle(.red) }
                }
                Section {
                    Text("Survole un anneau pour voir le détail, clique dessus pour ouvrir l'app, glisse le noir pour déplacer le panneau.")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("Terminé", action: onDone).keyboardShortcut(.defaultAction).controlSize(.large)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        // Tout visible d'un coup si l'écran le permet ; sinon le formulaire défile.
        .frame(width: 480, height: min(760, (NSScreen.main?.visibleFrame.height ?? 800) - 60))
    }

    private func row(_ id: ProviderID) -> some View {
        HStack(spacing: 12) {
            ProviderMark(id: id).padding(8).frame(width: 30, height: 30).background(Circle().fill(panelInk))
            VStack(alignment: .leading, spacing: 2) {
                Text(id.name).fontWeight(.medium)
                ServiceStatus(id: id, prefs: prefs, store: store)
            }
            Spacer()
            Toggle("Afficher \(id.name)", isOn: Binding(get: { prefs.enabled[id] ?? true }, set: { store.show(id, $0) }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
        .padding(.vertical, 2)
    }
}

/// État d'un service en clair, avec l'action qui règle son problème (accueil et réglages).
struct ServiceStatus: View {
    let id: ProviderID
    @ObservedObject var prefs: Prefs
    @ObservedObject var store: UsageStore
    /// Les pourcentages, sauf s'ils sont déjà sur la ligne (réglages).
    var figures = true

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            text.lineLimit(2).foregroundStyle(.secondary).help(id.sourceDescription)
            if prefs.enabled[id] ?? true, let fix = store.fix(id) {
                HStack(spacing: 10) {
                    Button(store.copied != nil && fix == store.copied ? tr("Copié, colle-la dans le Terminal") : fix.label) { fix.perform() }
                    if case .install(let tool, _) = fix { Button("Indiquer où il est…") { chooseTool(tool) } }
                }
                .buttonStyle(.link)
            }
        }
        .font(.caption)
    }

    @ViewBuilder private var text: some View {
        if !(prefs.enabled[id] ?? true) {
            Text(ServiceFinder.found(id) ? "Trouvé sur ce Mac, non affiché" : "Non trouvé sur ce Mac")
        } else {
            switch store.state(id) {
            case .loading:
                Text("Lecture…")
            case .unavailable(let why):
                Label(why, systemImage: "exclamationmark.triangle").labelStyle(.titleAndIcon)
            case .noLimits(let why):
                Label(why, systemImage: "infinity").labelStyle(.titleAndIcon)
            case .ok(let u):
                let parts = figures ? [u.short, u.long].compactMap { $0 }.map { "\($0.label) \(Fmt.used($0.effectivePercent))" } : []
                let suffix = u.measuredAt.map { tr(" · mesuré \(Fmt.age(of: $0))") } ?? ""
                let age = figures ? suffix : suffix.dropFirst(3).prefix(1).uppercased() + suffix.dropFirst(4)
                if store.isStale(id) {
                    Label(parts.joined(separator: " · ") + age + (store.issues[id].map { ". " + $0.why } ?? ""), systemImage: "clock")
                } else {
                    Text(parts.joined(separator: " · ") + age)
                }
            }
        }
    }
}
