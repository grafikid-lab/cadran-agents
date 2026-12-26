import AppKit
import SwiftUI

/// Ce que l'utilisateur a choisi sur la page. Gardé d'une zone des réglages à l'autre.
final class ActivityPick: ObservableObject {
    static let sessionStep = 8, lineStep = 6, moreStep = 20
    @Published var filter = ActivityFilter() {
        // Une autre sélection repart de listes courtes.
        didSet { if filter != oldValue { sessionsShown = Self.sessionStep } }
    }
    /// Sessions ouvertes seulement, ou toutes celles de la période. Nil : les ouvertes, s'il y en a.
    @Published var openOnly: Bool?
    /// Nil : ce qui t'attend d'abord parmi les ouvertes, ce qui a coûté d'abord parmi toutes.
    @Published var sort: SessionSort?
    /// Modèle dont on applique le tarif au total.
    @Published var compare: String?
    @Published var sessionsShown = sessionStep
    @Published var projectsShown = lineStep
    /// Session dont la commande de reprise vient d'être copiée.
    @Published var copied: String?
    /// Quota détaillé sous les pistes ; nil : le plus entamé.
    @Published var track: QuotaTrack? { didSet { if track != oldValue { sessionsShown = Self.sessionStep } } }
    /// Début de la fenêtre détaillée ; nil : celle en cours.
    @Published var window: Date? { didSet { if window != oldValue { sessionsShown = Self.sessionStep } } }
    /// Quota de 7 jours : une barre par semaine, au lieu d'une par jour.
    @Published var weekly = false
    /// Pages en arrière : une semaine chacune, ou huit quand une barre est une semaine.
    @Published var back = 0

    /// Un clic choisit, un second revient en arrière.
    func toggle<T: Equatable>(_ part: WritableKeyPath<ActivityFilter, T?>, _ value: T) {
        filter[keyPath: part] = filter[keyPath: part] == value ? nil : value
    }
    /// Une autre période : le jour ou l'heure choisis n'y sont plus.
    func period(_ p: ActivityFilter.Period) {
        guard p != filter.period else { return }
        var f = filter
        // Un service déjà choisi reste celui dont on regarde le quota.
        if p.isQuota, let s = f.service { if track?.service != s { track = QuotaTrack(service: s) }; f.service = nil }
        f.period = p
        f.slot = nil
        filter = f
        window = nil
        back = 0
    }
    /// Le quota en cours d'un service.
    func quota(_ t: QuotaTrack, _ p: ActivityFilter.Period) {
        filter = ActivityFilter(period: p)
        track = t
        window = nil
        weekly = false
        back = 0
    }
}

/// Détail de la semaine, à part de `UsageStore` : l'actualiser ne redessine que la page qui l'affiche.
@MainActor
final class ActivityStore: ObservableObject {
    static let shared = ActivityStore()
    /// Absent tant que les journaux n'ont pas été lus une première fois. Sept jours, ou trente quand la page les demande.
    @Published private(set) var week: Activity?
    @Published private(set) var past = QuotaHistory()
    @Published private(set) var book = SessionBook()
    let pick = ActivityPick()
    /// Ouvre la page Activité (branché par l'app).
    var open: () -> Void = {}
    /// Ouvre une session, et copie un texte : remplacés par les essais, qui n'ouvrent rien.
    var launch: (AgentSession) -> Void = { SessionStore.shared.open($0) }
    var copy: (String) -> Void = { NSPasteboard.general.clearContents(); NSPasteboard.general.setString($0, forType: .string) }
    /// Les essais imposent leurs données : la page ne relit rien.
    var frozen = false

    private var timer: Timer?
    private var ticks = 0
    private var reading = false
    /// Jours de journaux à lire. Trente seulement tant que la page est visible et les montre.
    var reach: Int { deep && timer != nil ? 30 : 7 }
    private var deep = false

    func set(_ a: Activity, _ p: QuotaHistory) {
        if a != week { week = a }
        if p != past { past = p }
        if timer != nil { readBook() }
    }
    func overrideForSnapshot(_ a: Activity?, book: SessionBook = SessionBook(), past: QuotaHistory = QuotaHistory()) { week = a; self.book = book; self.past = past }

    /// La page montre plus que les sept derniers jours, ou n'en a plus besoin.
    func need(month: Bool) {
        deep = month
        readDeep()
    }
    private func readDeep() {
        if !frozen, reach == 30, let week, week.today < 30 { UsageStore.shared.refreshCosts() }
    }

    /// Depuis la bulle d'un service : sa semaine de quota. Le total est celui de la bulle.
    func show(_ id: ProviderID) {
        pick.quota(UsageStore.shared.ringTrack(id), .long)
        open()
    }

    /// Page visible : l'état des sessions toutes les 5 s, la suite des journaux toutes les minutes.
    /// Page fermée ou recouverte : rien de plus que le rythme habituel de l'app.
    func watch(_ on: Bool) {
        guard !frozen, on != (timer != nil) else { return }
        guard on else {
            timer?.invalidate()
            timer = nil
            // Sessions coupées dans les réglages : la liste n'existait que pour cette page.
            if !Prefs.shared.showSessions { SessionStore.shared.stop() }
            return
        }
        ticks = 0
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            MainActor.assumeIsolated { ActivityStore.shared.tick() }
        }
        tick()
        readDeep()
        readBook()
    }

    private func tick() {
        // Le panneau relit déjà au même rythme, sauf masqué ou sans sessions.
        SessionStore.shared.refresh(after: 4)
        if ticks % 12 == 0 { UsageStore.shared.refreshCosts(after: 30) }
        ticks += 1
    }

    private func readBook() {
        guard let week, !reading else { return }
        reading = true
        Task.detached(priority: .utility) {
            let b = SessionBook.read(week)
            await MainActor.run {
                let s = ActivityStore.shared
                s.reading = false
                if b != s.book { s.book = b }
            }
        }
    }

    /// Ouvre, rouvre, ou copie la commande qui reprend la session.
    func perform(_ way: SessionWay, id: String) {
        switch way {
        case .open(let x), .reopen(let x, _), .app(let x, _): launch(x)
        case .command(let c):
            copy(c)
            pick.copied = id
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                if self?.pick.copied == id { self?.pick.copied = nil }
            }
        case .none: break
        }
    }
}

/// Ce qu'on ne lit que page ouverte : les titres que les journaux de la semaine n'ont pas, et les sessions que
/// l'app Claude sait rouvrir.
struct SessionBook: Equatable, Sendable {
    /// Par identifiant complet (« codex:<id> »).
    var titles: [String: String] = [:]
    /// Session Claude Code (identifiant de son journal) vers celui de l'app Claude. Archivées exclues.
    var claudeApp: [String: String] = [:]

    static func read(_ a: Activity) -> SessionBook {
        var b = SessionBook()
        for (id, t) in SessionScanner.codexTitles(a.sessions.values.filter { $0.service == .codex }.map { bare($0.id) }) { b.titles["codex:" + id] = t }
        for s in a.sessions.values where s.service == .antigravity { b.titles[s.id] = SessionScanner.antigravityTitle(bare(s.id)) }
        let claude = Set(a.sessions.values.lazy.filter { $0.service == .claude }.map { bare($0.id) })
        if !claude.isEmpty { b.claudeApp = appIndex(since: a.start).filter { claude.contains($0.key) } }
        return b
    }
    static func bare(_ id: String) -> String { String(id.split(separator: ":", maxSplits: 1).last ?? "") }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var seen: [String: (mod: Date, cli: String?, local: String?)] = [:]

    /// `claude-code-sessions/*/*/local_<id>.json` : l'app Claude y tient une fiche par session. Seuls ses identifiants et
    /// l'archivage sont gardés. Format interne : absent ou changé, la session se reprend par sa commande.
    private static func appIndex(since: Date) -> [String: String] {
        let fm = FileManager.default
        let root = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")
        guard let en = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { return [:] }
        let oldest = since.addingTimeInterval(-86400)
        var out: [String: String] = [:]
        for case let url as URL in en where url.lastPathComponent.hasPrefix("local_") && url.pathExtension == "json" {
            guard let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, mod > oldest else { continue }
            var e = lock.withLock { seen[url.path] }
            if e?.mod != mod {
                e = (mod, nil, nil)
                autoreleasepool {
                    guard let d = try? Data(contentsOf: url), d.count < 8_000_000,
                          let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], o["isArchived"] as? Bool != true,
                          let cli = o["cliSessionId"] as? String, let local = o["sessionId"] as? String,
                          local.range(of: #"^local_[A-Za-z0-9-]{1,64}$"#, options: .regularExpression) != nil else { return }
                    e = (mod, cli, local)
                }
                lock.withLock { seen[url.path] = e }
            }
            if let cli = e?.cli, let local = e?.local { out[cli] = local }
        }
        return out
    }
}

/// Le chemin vers une session : la seule action de sa ligne.
enum SessionWay: Equatable {
    /// En cours : là où elle tourne.
    case open(AgentSession)
    /// Fermée : son app sait la rouvrir.
    case reopen(AgentSession, app: String)
    /// Fermée, sans lien vers elle : son app, où la retrouver.
    case app(AgentSession, String)
    /// Fermée : la commande à coller dans un terminal.
    case command(String)
    case none(String)

    @MainActor static func of(_ id: String, _ s: Activity.Session?, live: AgentSession?, book: SessionBook) -> SessionWay {
        if let live {
            return live.canOpen ? .open(live) : .none(tr("Ouverte dans \(live.host.label) : pas de lien direct vers cette session."))
        }
        let sid = SessionBook.bare(id)
        guard let s, sid.range(of: #"^[A-Za-z0-9_-]{1,64}$"#, options: .regularExpression) != nil else { return .none(tr("Session fermée.")) }
        func closed(_ action: SessionAction, _ tool: SessionAgent, _ host: SessionHost) -> AgentSession {
            AgentSession(id: id, tool: tool, name: s.title ?? "", folder: s.folder, phase: .idle, since: s.last, host: host, action: action)
        }
        func command(_ c: String) -> SessionWay {
            guard let f = s.folder, FileManager.default.fileExists(atPath: f) else { return .none(tr("Son dossier n'existe plus : elle ne peut pas être reprise.")) }
            return .command("cd " + quoted(f) + " && " + c)
        }
        switch s.service {
        case .claude:
            if let local = book.claudeApp[sid], let u = URL(string: "claude://code/continue?session=\(local)") { return .reopen(closed(.url(u), .claude, .claudeApp), app: SessionHost.claudeApp.label) }
            return command("claude --resume \(sid)")
        case .codex:
            // L'app montre aussi les fils d'un terminal, pas ceux d'un script (`codex exec`).
            if s.origin != "exec", codexApp, let u = URL(string: "codex://threads/\(sid)") { return .reopen(closed(.url(u), .codex, .chatGPTApp), app: SessionHost.chatGPTApp.label) }
            return command("codex resume \(sid)")
        case .antigravity:
            if s.origin == "editor" { return .app(closed(.service(.antigravity), .antigravity, .antigravityEditor), SessionHost.antigravityEditor.label) }
            return command("agy --conversation \(sid)")
        case .cursor: return .none(tr("Cursor ne donne pas de lien vers une conversation."))
        case .copilot, .vibe: return .none(tr("Session fermée."))
        }
    }

    @MainActor private static let codexApp = URL(string: "codex://threads/x").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) } != nil
    static func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}

// MARK: - Lignes de sessions

enum SessionSort: String {
    case state, context, cost
    static func usual(_ openOnly: Bool) -> SessionSort { openOnly ? .state : .cost }
}

/// Une session de la page : ce qu'en disent les journaux, et son état si elle est ouverte.
struct SessionLine: Identifiable, Equatable {
    let id: String
    let name: String
    /// Nom du service ou de l'agent.
    let agent: String
    let project: String?
    let info: Activity.Session?
    let live: AgentSession?
    /// Consommation dans la sélection ; nil : aucune, ou illisible.
    let use: ActivityBoard.Use?

    var since: Date { live?.since ?? info?.last ?? .distantPast }

    /// `open` : sessions que montre aussi le panneau. `all` : toutes celles trouvées, pour l'état.
    @MainActor static func list(_ a: Activity?, _ b: ActivityBoard?, _ f: ActivityFilter, open: [AgentSession], all: [AgentSession],
                                openOnly: Bool, sort: SessionSort, book: SessionBook, projects: [String: String], hide: Bool) -> [SessionLine] {
        let found = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
        // Une session ouverte se montre même sans rien avoir consommé, sauf si l'on cherche qui a consommé quoi.
        var ids = Set(open.filter { x in
            if b?.sessions[x.id] != nil { return true }
            guard f.slot == nil, f.model == nil, !f.period.isQuota else { return false }
            let folder = a?.sessions[x.id]?.project ?? x.folder.map(Activity.root) ?? ""
            return (f.service == nil || f.service?.rawValue == x.tool.rawValue) && (f.project == nil || f.project == folder)
        }.map(\.id))
        if !openOnly, let b { ids.formUnion(b.sessions.keys) }
        return ids.map { id in
            let s = a?.sessions[id], x = found[id]
            let folder = s?.project ?? x?.folder.map(Activity.root)
            return SessionLine(id: id, name: name(id, s, x, book, hide: hide), agent: x?.tool.name ?? s?.service.name ?? "", project: folder.flatMap { projects[$0] }, info: s, live: x, use: b?.sessions[id])
        }.sorted { rank($0, $1, sort) }
    }

    /// Le nom qu'a la session dans la liste du panneau, sinon celui de son journal. Masqué : son agent seulement.
    static func name(_ id: String, _ s: Activity.Session?, _ x: AgentSession?, _ book: SessionBook, hide: Bool) -> String {
        if hide { return x?.tool.name ?? s?.service.name ?? tr("1 session") }
        return x?.name ?? s?.title ?? book.titles[id] ?? (s?.service == .cursor ? tr("Conversation Cursor") : tr("Session sans titre"))
    }

    private static func rank(_ a: SessionLine, _ b: SessionLine, _ sort: SessionSort) -> Bool {
        func value(_ l: SessionLine) -> Double {
            switch sort {
            case .cost: return l.use.map(\.weight) ?? -1
            case .context: return l.info?.context ?? -1
            // Bloquée, à lire, en travail, inactive, puis fermée.
            case .state: return -Double(l.live.map { $0.blocked ? 0 : $0.phase.rawValue + 1 } ?? 9)
            }
        }
        let x = value(a), y = value(b)
        return x != y ? x > y : a.since != b.since ? a.since > b.since : a.id < b.id
    }
}
