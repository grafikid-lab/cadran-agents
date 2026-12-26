import Foundation
import SwiftUI
import Combine
import Network
import AppKit

/// Réglages persistés dans UserDefaults.
@MainActor
final class Prefs: ObservableObject {
    static let shared = Prefs()
    private let d = UserDefaults.standard

    @Published var edge: DockEdge { didSet { d.set(edge.rawValue, forKey: "edge") } }
    @Published var verticalPosition: Double { didSet { d.set(verticalPosition, forKey: "verticalPosition") } }
    /// Position le long du bord haut : 0 = gauche, 1 = droite.
    @Published var horizontalPosition: Double { didSet { d.set(horizontalPosition, forKey: "horizontalPosition") } }
    /// Taille réglée : 1 = 100 %, soit `EdgeLayout.base` à l'écran.
    @Published var scale: Double { didSet { d.set(scale, forKey: "size") } }
    static let scaleRange = 0.8...1.45
    /// Place qu'offre l'écran au panneau, tenue par EdgePanelController ; nil hors écran (captures).
    @Published var panelRoom: CGSize?
    /// Géométrie réellement affichée : `scale`, réduite si l'écran est trop petit.
    var panelLayout: EdgeLayout {
        var L = EdgeLayout.fitted(s: scale * EdgeLayout.base, n: activeProviders.count, edge: edge, sessions: showSessions, room: panelRoom)
        L.narrow = restNarrow
        return L
    }
    /// Écran du panneau (`NSScreen.uuid`) ; vide ou débranché : l'écran principal.
    @Published var screenID: String { didSet { d.set(screenID, forKey: "screenID") } }
    @Published var autoRetract: Bool { didSet { d.set(autoRetract, forKey: "autoRetract") } }
    /// Au repos, garder une colonne étroite (petits anneaux et chiffres) au lieu de simples repères.
    @Published var restNarrow: Bool { didSet { d.set(restNarrow, forKey: "restNarrow") } }
    /// Les deux réglages ci-dessus, en un choix.
    var rest: RestStyle {
        get { !autoRetract ? .full : restNarrow ? .narrow : .hidden }
        set { if newValue != .full { restNarrow = newValue == .narrow }; autoRetract = newValue != .full }
    }
    @Published var ringMetric: RingMetric { didSet { d.set(ringMetric.rawValue, forKey: "ringMetric") } }
    /// Rythme « Économe » : tous les quotas au plus toutes les dix minutes, au lieu du rythme propre à chaque service.
    @Published var economy: Bool { didSet { d.set(economy, forKey: "economy") } }
    /// Panneau absent des bureaux en plein écran (vidéo, présentation). Le raccourci clavier l'y affiche quand même.
    @Published var hideInFullScreen: Bool { didSet { d.set(hideInFullScreen, forKey: "hideInFullScreen") } }
    /// Masqué à la demande (menu de l'icône, clic droit), jamais enregistré : ouvrir l'app montre toujours le panneau.
    @Published var panelVisible = true
    @Published var enabled: [ProviderID: Bool] { didSet { save(enabled.mapValues { $0 as Any }, "enabled") } }
    @Published var colors: [ProviderID: String] { didSet { save(colors.mapValues { $0 as Any }, "colors") } }
    @Published var plans: [ProviderID: String] { didSet { save(plans.mapValues { $0 as Any }, "plans") } }
    @Published var openTargets: [ProviderID: String] { didSet { save(openTargets.mapValues { $0 as Any }, "openTargets") } }
    /// Groupe Antigravity suivi ; vide = le plus consommé.
    @Published var antigravityModel: String { didSet { d.set(antigravityModel, forKey: "antigravityModel") } }
    /// Anneau Antigravity en dégradé (couleurs du logo) ; faux dès qu'une couleur unie est choisie.
    @Published var antigravityGradient: Bool { didSet { d.set(antigravityGradient, forKey: "antigravityGradient") } }
    /// Pastille des sessions actives sous les anneaux.
    @Published var showSessions: Bool { didSet { d.set(showSessions, forKey: "showSessions") } }
    /// Liste des sessions sans noms ni dossiers (partage d'écran).
    @Published var hideSessionNames: Bool { didSet { d.set(hideSessionNames, forKey: "hideSessionNames") } }
    /// Ne lister que les sessions en travail ou en attente (et les épinglées).
    @Published var sessionsActiveOnly: Bool { didSet { d.set(sessionsActiveOnly, forKey: "sessionsActiveOnly") } }
    /// Sessions inactives gardées si leur dernière activité date de moins de N heures.
    @Published var sessionWindowHours: Int { didSet { d.set(sessionWindowHours, forKey: "sessionWindowHours") } }
    /// Sessions montrées au plus dans la liste dépliée.
    @Published var sessionMax: Int { didSet { d.set(sessionMax, forKey: "sessionMax") } }
    /// Groupes de la liste repliés sous leur titre.
    @Published var foldedGroups: Set<SessionGroup> { didSet { d.set(foldedGroups.map(\.key).sorted(), forKey: "foldedGroups") } }
    /// Logiciels masqués par le filtre en tête de liste (identifiants de `SessionHost`).
    @Published var hiddenHosts: Set<String> { didSet { d.set(Array(hiddenHosts), forKey: "hiddenHosts") } }
    /// Sessions épinglées en tête de liste (identifiants de session).
    @Published var pinnedSessions: Set<String> { didSet { d.set(Array(pinnedSessions), forKey: "pinnedSessions") } }
    /// Accueil à montrer : premier lancement, tant que sa fenêtre n'a pas été fermée.
    var welcomePending: Bool { didSet { d.set(welcomePending, forKey: "welcomePending") } }

    /// Aucun réglage enregistré : l'app n'a jamais tourné sur ce compte. Un choix existant n'est jamais modifié.
    private static func neverRan(_ d: UserDefaults) -> Bool {
        let mine = d.persistentDomain(forName: Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName) ?? [:]
        return !mine.keys.contains { !$0.hasPrefix("NS") && !$0.hasPrefix("Apple") && !$0.hasPrefix("com.apple.") }
    }

    private init() {
        let first = Self.neverRan(d)
        welcomePending = first || d.bool(forKey: "welcomePending")
        edge = DockEdge(rawValue: d.string(forKey: "edge") ?? "") ?? .right
        verticalPosition = d.object(forKey: "verticalPosition") as? Double ?? 0.5
        horizontalPosition = d.object(forKey: "horizontalPosition") as? Double ?? 0.5
        // L'ancien réglage « scale » valait 0,9 pour la taille devenue 100 % : converti, le panneau garde sa taille.
        let before = (d.object(forKey: "scale") as? Double).map { ($0 / 0.9 * 20).rounded() / 20 }
        let size = d.object(forKey: "size") as? Double ?? before ?? 1
        scale = min(max(size, Self.scaleRange.lowerBound), Self.scaleRange.upperBound)
        // Ancien réglage : un rang, qui changeait d'écran au premier branchement.
        let rank = d.integer(forKey: "screenIndex"), screens = NSScreen.screens
        screenID = d.string(forKey: "screenID") ?? (rank > 0 && screens.indices.contains(rank) ? screens[rank].uuid : "")
        autoRetract = d.object(forKey: "autoRetract") as? Bool ?? false
        restNarrow = d.object(forKey: "restNarrow") as? Bool ?? false
        ringMetric = RingMetric(rawValue: d.string(forKey: "ringMetric") ?? "") ?? .short
        // Ancien réglage en secondes : seul « toutes les 5 min » espaçait vraiment les lectures.
        economy = d.object(forKey: "economy") as? Bool ?? ((d.object(forKey: "refreshSeconds") as? Double ?? 60) >= 300)
        hideInFullScreen = d.object(forKey: "hideInFullScreen") as? Bool ?? false
        antigravityModel = d.string(forKey: "antigravityModel") ?? ""
        antigravityGradient = d.object(forKey: "antigravityGradient") as? Bool ?? true
        showSessions = d.object(forKey: "showSessions") as? Bool ?? true
        hideSessionNames = d.object(forKey: "hideSessionNames") as? Bool ?? false
        sessionsActiveOnly = d.object(forKey: "sessionsActiveOnly") as? Bool ?? false
        sessionWindowHours = d.object(forKey: "sessionWindowHours") as? Int ?? 12
        sessionMax = min(max(d.object(forKey: "sessionMax") as? Int ?? 20, 1), 999)
        let folded = d.stringArray(forKey: "foldedGroups") ?? []
        foldedGroups = Set(SessionGroup.allCases.filter { folded.contains($0.key) })
        hiddenHosts = Set(d.stringArray(forKey: "hiddenHosts") ?? [])
        pinnedSessions = Set(d.stringArray(forKey: "pinnedSessions") ?? [])
        let e = d.dictionary(forKey: "enabled") ?? [:]
        let c = d.dictionary(forKey: "colors") ?? [:]
        let p = d.dictionary(forKey: "plans") ?? [:]
        let o = d.dictionary(forKey: "openTargets") ?? [:]
        var en: [ProviderID: Bool] = [:], co: [ProviderID: String] = [:], pl: [ProviderID: String] = [:], op: [ProviderID: String] = [:]
        for id in ProviderID.allCases {
            en[id] = e[id.rawValue] as? Bool ?? true
            let stored = c[id.rawValue] as? String
            co[id] = stored == nil || stored == id.legacyColorHex ? id.defaultColorHex : stored!
            pl[id] = p[id.rawValue] as? String ?? id.defaultPlan
            op[id] = o[id.rawValue] as? String ?? id.defaultOpenTarget
        }
        if first {
            // Seulement les services trouvés ; aucun : les deux plus courants, pour que le panneau ait un contenu.
            let found = ProviderID.allCases.filter(ServiceFinder.found)
            for id in ProviderID.allCases { en[id] = (found.isEmpty ? [.codex, .claude] : found).contains(id) }
            d.set(Dictionary(uniqueKeysWithValues: en.map { ($0.key.rawValue, $0.value) }), forKey: "enabled")
            d.set(true, forKey: "welcomePending")
        }
        enabled = en; colors = co; plans = pl; openTargets = op
    }

    func togglePin(_ session: String) {
        if pinnedSessions.contains(session) { pinnedSessions.remove(session); return }
        // Borne : les épingles de sessions disparues ne s'accumulent pas sans fin.
        if pinnedSessions.count >= 40 {
            let here = Set(SessionStore.shared.all.map(\.id))
            if let old = pinnedSessions.first(where: { !here.contains($0) }) ?? pinnedSessions.first { pinnedSessions.remove(old) }
        }
        pinnedSessions.insert(session)
    }

    func toggleFold(_ g: SessionGroup) {
        if foldedGroups.contains(g) { foldedGroups.remove(g) } else { foldedGroups.insert(g) }
    }

    func setHost(_ id: String, visible: Bool) {
        if visible { hiddenHosts.remove(id) } else { hiddenHosts.insert(id) }
    }

    private func save(_ dict: [ProviderID: Any], _ key: String) {
        d.set(Dictionary(uniqueKeysWithValues: dict.map { ($0.key.rawValue, $0.value) }), forKey: key)
    }

    var activeProviders: [ProviderID] { ProviderID.allCases.filter { enabled[$0] ?? true } }
    func color(_ id: ProviderID) -> Color { Color(hex: colors[id] ?? id.defaultColorHex) }

    /// Couleurs du logo Antigravity, du sommet aux pieds.
    static let antigravityStops: [Color] = [Color(hex: "#EA4335"), Color(hex: "#FBBC04"),
                                            Color(hex: "#34A853"), Color(hex: "#4285F4")]

    /// Dégradé du logo Mistral, du jaune au rouge.
    static let mistralStops: [Color] = ["#FFD800", "#FFAF00", "#FF8205", "#FA500F", "#E10500"].map { Color(hex: $0) }

    /// Dégradé du logo Copilot 2026 : bleu, vert, jaune du pavé du haut, puis orange, rose, violet de celui du bas.
    static let copilotStops: [Color] = ["#109DF2", "#AAD445", "#FFD400", "#FFB152", "#F2598A", "#8C48FF"].map { Color(hex: $0) }

    /// Remplissage de l'arc : dégradé étalé sur la longueur utilisée, sinon la couleur unie.
    /// Vibe et Copilot prennent le dégradé de leur logo tant que leur couleur n'a pas été changée.
    func ringStyle(_ id: ProviderID, fraction: Double) -> AnyShapeStyle {
        let brand: [Color]? = id == .vibe ? Self.mistralStops : id == .copilot ? Self.copilotStops : nil
        if let brand, (colors[id] ?? id.defaultColorHex).uppercased() == id.defaultColorHex {
            return AnyShapeStyle(AngularGradient(colors: brand, center: .center,
                                                 startAngle: .degrees(0), endAngle: .degrees(360 * max(fraction, 0.05))))
        }
        guard id == .antigravity, antigravityGradient else { return AnyShapeStyle(color(id)) }
        return AnyShapeStyle(AngularGradient(colors: Self.antigravityStops, center: .center,
                                             startAngle: .degrees(0), endAngle: .degrees(360 * max(fraction, 0.05))))
    }

    /// Ouvre l'app ou l'URL associée au service.
    func open(_ id: ProviderID) { Task { _ = await openTarget(id) } }

    /// App absente : propose tout de suite d'en choisir une autre, au lieu de ne rien faire.
    func openTarget(_ id: ProviderID) async -> OpenOutcome {
        let t = openTargetPath(id)
        if t.hasPrefix("http://") || t.hasPrefix("https://"), let u = URL(string: t) { return await SessionOpener.link(u) }
        var app = URL(fileURLWithPath: t)
        let personal = Tools.home.appendingPathComponent("Applications").appendingPathComponent(app.lastPathComponent)
        if !FileManager.default.fileExists(atPath: app.path), FileManager.default.fileExists(atPath: personal.path) { app = personal }
        let r = await SessionOpener.app(app)
        guard r != .opened, chooseApp(for: id, missing: openTargetName(id)), let chosen = openTargets[id] else { return r }
        return await SessionOpener.app(URL(fileURLWithPath: chosen))
    }

    /// App ou adresse à ouvrir. Renommée par son éditeur, l'app prévue se retrouve par son identifiant.
    func openTargetPath(_ id: ProviderID) -> String {
        let t = openTargets[id] ?? id.defaultOpenTarget
        guard let bundle = id.renamedAppID, t == id.defaultOpenTarget, !FileManager.default.fileExists(atPath: t),
              let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return t }
        return app.path
    }

    func openTargetName(_ id: ProviderID) -> String {
        let t = openTargetPath(id)
        if t.hasPrefix("http") { return URL(string: t)?.host ?? t }
        // Mise à jour sur place, une app renommée garde son ancien nom de fichier : prendre celui que montre macOS.
        let name = id.renamedAppID == nil ? (t as NSString).lastPathComponent : FileManager.default.displayName(atPath: t)
        return name.replacingOccurrences(of: ".app", with: "")
    }

    func resetAppearance() {
        edge = .right; verticalPosition = 0.5; horizontalPosition = 0.5; scale = 1; rest = .full
        for id in ProviderID.allCases { colors[id] = id.defaultColorHex }
        antigravityGradient = true
    }
}

/// État des fournisseurs, rafraîchi périodiquement.
@MainActor
final class UsageStore: ObservableObject {
    static let shared = UsageStore()

    @Published private(set) var states: [ProviderID: ProviderState] = [:]
    /// Groupes Antigravity vus lors de la dernière lecture (pour le sélecteur des réglages).
    @Published private(set) var antigravityGroups: [AntigravityGroup] = []
    /// Coût équivalent API depuis le début de la fenêtre hebdomadaire.
    @Published private(set) var costs: [ProviderID: CostEstimate] = [:]
    /// Tokens de la semaine quand aucun tarif ne donne de coût (Vibe).
    @Published private(set) var tokens: [ProviderID: TokenCount] = [:]
    /// Forfait lu sur la machine quand l'usage ne l'est pas (Copilot, Cursor, Vibe).
    @Published private(set) var detectedPlans: [ProviderID: String] = [:]
    /// Dernière lecture en échec, par service : sa cause et l'heure du prochain essai.
    @Published private(set) var issues: [ProviderID: ReadIssue] = [:]
    /// Services relus à la demande (« Réessayer »).
    @Published private(set) var retrying: Set<ProviderID> = []
    /// Action qui règle le problème d'un service, quand on la connaît.
    @Published private(set) var fixes: [ProviderID: ServiceFix] = [:]
    /// Commande qui vient d'être copiée : le bouton le confirme quelques secondes.
    @Published private(set) var copied: ServiceFix?
    private var costRunning = false
    private var costAgain = false
    private var costLast = Date.distantPast
    private var extraRunning = false
    private var extraLast: Date?

    private var timer: Timer?
    private var clock: Timer?
    private let network = NWPathMonitor()
    private var online: Bool?
    private var catching: Task<Void, Never>?
    private var bag = Set<AnyCancellable>()
    private let prefs = Prefs.shared

    private init() {
        for id in ProviderID.allCases { states[id] = .loading }
        // Une minute : ce qui est dû est lu, le reste attend son heure (`rhythm`).
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in UsageStore.shared.refresh() }
        }
        prefs.$antigravityModel.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.rebuildAntigravity() }
        }.store(in: &bag)
        // Au réveil et au retour du réseau, les quotas affichés datent : relire tout de suite.
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .sink { _ in Task { @MainActor in UsageStore.shared.catchUp(after: 5) } }.store(in: &bag)
        network.pathUpdateHandler = { path in
            let on = path.status == .satisfied
            Task { @MainActor in
                let s = UsageStore.shared
                if on, s.online == false { s.catchUp(after: 2) }
                s.online = on
            }
        }
        network.start(queue: .global(qos: .utility))
        // Âges et comptes à rebours affichés avancent même quand la lecture est réglée plus lente.
        clock = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in UsageStore.shared.objectWillChange.send() }
        }
    }

    /// Relit après un réveil ou une coupure, le temps que la connexion se rétablisse. Les deux arrivent souvent ensemble : une fois suffit.
    private func catchUp(after seconds: Double) {
        catching?.cancel()
        catching = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            LiveLimits.shared.forgive()
            extraLast = nil; agyLast = nil
            refresh()
        }
    }

    func state(_ id: ProviderID) -> ProviderState { states[id] ?? .loading }

    /// Mode snapshot uniquement : force un état pour rendre les cas limites.
    func overrideForSnapshot(_ id: ProviderID, _ s: ProviderState, issue: ReadIssue? = nil, fix: ServiceFix? = nil) { states[id] = s; issues[id] = issue; fixes[id] = fix }
    func overrideForSnapshot(groups: [AntigravityGroup]) { antigravityGroups = groups }

    /// Range une lecture. Même règle pour tous : un échec garde le dernier relevé (marqué quand il
    /// vieillit), et un relevé ancien perd ses fenêtres remises à zéro depuis.
    /// `final` : la réponse est sûre (pas d'abonnement), l'ancien relevé ne vaut plus.
    func settle(_ id: ProviderID, _ read: ProviderState, issue: String? = nil, next: Date? = nil, final: Bool = false, fix: ServiceFix? = nil) {
        var state = read, issue = issue
        if case .unavailable(let why) = read, !final, let old = self.state(id).usage {
            state = .ok(old)
            issue = issue ?? why
        }
        if case .ok(let u) = state, isOld(id, u) {
            state = u.droppingExpired.map(ProviderState.ok)
                ?? .unavailable((issue.map { $0 + " " } ?? "") + tr("Le quota s'est remis à zéro depuis le dernier relevé."))
        }
        states[id] = state
        issues[id] = issue.map { ReadIssue(why: $0, next: next) }
        fixes[id] = fix
    }

    /// Action à proposer : seulement quand le quota manque ou date.
    func fix(_ id: ProviderID) -> ServiceFix? {
        if case .unavailable = state(id) { return fixes[id] }
        return isStale(id) ? fixes[id] : nil
    }

    func noteCopied(_ command: String) {
        let fix = fixes.values.first { $0 == .command(command, signIn: true) || $0 == .command(command, signIn: false) }
        copied = fix
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in if self?.copied == fix { self?.copied = nil } }
    }

    /// Peut-on masquer cet anneau ? Le panneau garde au moins un service, ou les sessions.
    func canHide(_ id: ProviderID) -> Bool { prefs.showSessions || prefs.activeProviders != [id] }

    /// Affiche ou masque l'anneau d'un service. Affiché, il est lu tout de suite ;
    /// ses sessions sont listées dans les deux cas.
    func show(_ id: ProviderID, _ on: Bool) {
        if !on && !canHide(id) { return }
        prefs.enabled[id] = on
        if on {
            refresh(force: true)
        }
    }

    /// Rythme de lecture du service, en secondes.
    func rhythm(_ id: ProviderID) -> Double {
        if prefs.economy { return 600 }
        switch id {
        case .codex, .claude: return LiveLimits.freshness
        case .antigravity: return 120
        case .copilot, .cursor, .vibe: return 300
        }
    }

    /// Le minuteur passe chaque minute, et une lecture dure quelques secondes : sans cette marge,
    /// celle de deux minutes attendrait le passage suivant, donc trois.
    nonisolated static let slack: Double = 20

    /// Relevé ancien : plus de trois lectures manquées, et jamais avant 10 minutes.
    private func isOld(_ id: ProviderID, _ u: Usage) -> Bool {
        guard let m = u.measuredAt else { return false }
        return Date().timeIntervalSince(m) > max(600, 3 * rhythm(id))
    }

    func isStale(_ id: ProviderID) -> Bool { state(id).usage.map { isOld(id, $0) } ?? false }

    /// « Réessayer » dans la bulle : relit tout de suite, sans attendre l'heure prévue.
    func retry(_ id: ProviderID) {
        retrying.insert(id)
        refresh(force: true)
    }
    func overrideExtrasForSnapshot(costs: [ProviderID: CostEstimate], tokens: [ProviderID: TokenCount],
                                   plans: [ProviderID: String]) {
        self.costs = costs; self.tokens = tokens; detectedPlans = plans
    }

    private var agyRunning = false
    private var agyLast: Date?
    /// Heure du dernier relevé Antigravity réussi.
    private var agyRead = Date.distantPast

    /// `force` : clic « Actualiser » ; sinon chaque service attend son rythme.
    func refresh(force: Bool = false) {
        let codexRhythm = rhythm(.codex), claudeRhythm = rhythm(.claude)
        let wantCodex = prefs.enabled[.codex] ?? true, wantClaude = prefs.enabled[.claude] ?? true
        Task.detached(priority: .utility) {
            // En direct auprès de l'outil officiel d'abord, puis les fichiers qu'il laisse sur ce Mac.
            let codex: ProviderState
            let (codexLive, codexFail) = wantCodex ? LiveLimits.shared.codex(force: force, every: codexRhythm) : (nil, nil)
            if codexFail == .noPlan {
                // Clé API : d'anciens relevés de forfait ne décrivent pas la facturation actuelle.
                codex = .noLimits(UsageStore.codexNoPlan)
            } else if let u = codexLive {
                codex = .ok(u)
                if codexFail == nil { QuotaKeeper.shared.record(.codex, u) }
            } else {
                do { codex = .ok(try CodexProvider.fetch()) } catch {
                    codex = .unavailable((codexFail.map { $0.message("Codex") + " " } ?? "") + error.localizedDescription)
                }
            }
            let claude: ProviderState
            let (claudeLive, claudeFail) = wantClaude ? LiveLimits.shared.claude(force: force, every: claudeRhythm) : (nil, nil)
            if claudeFail == .noPlan {
                claude = .noLimits(UsageStore.payAsYouGo)
            } else if let u = claudeLive {
                claude = .ok(u)
                if claudeFail == nil { ClaudeProvider.record(u); QuotaKeeper.shared.record(.claude, u) }
            } else {
                // Deux secours : le plus récent des deux.
                let app = ClaudeAppHistory.recent()
                do {
                    let log = try ClaudeProvider.fetch()
                    claude = .ok(app.flatMap { ($0.measuredAt ?? .distantPast) > (log.measuredAt ?? .distantPast) ? $0 : nil } ?? log)
                } catch {
                    claude = app.map(ProviderState.ok)
                        ?? .unavailable(claudeFail.map { $0.message("Claude Code") } ?? error.localizedDescription)
                }
            }
            let codexNext = LiveLimits.shared.codexNext(every: codexRhythm), claudeNext = LiveLimits.shared.claudeNext(every: claudeRhythm)
            await MainActor.run {
                let s = UsageStore.shared
                s.settle(.codex, codex, issue: codexFail.flatMap { $0 == .noPlan ? nil : $0.message("Codex") }, next: codexNext, fix: .of(codexFail, .codex))
                s.settle(.claude, claude, issue: claudeFail.flatMap { $0 == .noPlan ? nil : $0.message("Claude Code") }, next: claudeNext, fix: .of(claudeFail, .claude))
                s.retrying.subtract([.codex, .claude])
                s.refreshCosts()
            }
        }
        refreshExtras(force: force)
        guard prefs.enabled[.antigravity] ?? true, !agyRunning else { return }
        if !force, let last = agyLast, Date().timeIntervalSince(last) < rhythm(.antigravity) - Self.slack { return }
        agyRunning = true
        Task {
            defer { self.agyRunning = false; self.agyLast = Date(); self.retrying.remove(.antigravity) }
            do {
                let groups = try await AntigravityProvider.fetchGroups()
                self.antigravityGroups = groups
                self.agyRead = Date()
                QuotaKeeper.shared.record(groups, at: self.agyRead)
                self.issues[.antigravity] = nil
                if groups.isEmpty { self.settle(.antigravity, .unavailable(tr("agy ne renvoie aucun quota pour ce compte.")), final: true) }
                self.rebuildAntigravity()
            } catch {
                self.settle(.antigravity, .unavailable(error.localizedDescription),
                            next: Date().addingTimeInterval(self.rhythm(.antigravity)),
                            fix: Tools.find("agy") == nil ? .install(.antigravity) : Self.agySignIn(error.localizedDescription))
            }
        }
    }

    /// agy dit lui-même qu'il n'est pas connecté : proposer sa commande, sinon rien.
    nonisolated static func agySignIn(_ message: String) -> ServiceFix? {
        let m = message.lowercased()
        return ["log in", "login", "sign in", "authenticat", "logged"].contains { m.contains($0) } ? .command("agy login", signIn: true) : nil
    }

    nonisolated static let payAsYouGo = tr("Paiement à l'usage (clé API) : pas de limite de forfait. Le coût de la semaine est ce que tu paies.")
    nonisolated static let codexNoPlan = tr("Pas de limite de forfait : Codex est connecté par clé API (paiement à l'usage), ou à aucun compte ChatGPT.")

    /// Copilot (réseau, via gh), Cursor et Vibe : au rythme de `rhythm`, sauf « Actualiser ».
    private func refreshExtras(force: Bool) {
        guard !extraRunning else { return }
        if !force, let last = extraLast, Date().timeIntervalSince(last) < rhythm(.copilot) - Self.slack { return }
        extraRunning = true
        let wantCopilot = prefs.enabled[.copilot] ?? true, wantCursor = prefs.enabled[.cursor] ?? true
        let wantVibe = prefs.enabled[.vibe] ?? true
        Task {
            defer { self.extraRunning = false; self.extraLast = Date(); self.retrying.subtract([.copilot, .cursor, .vibe]) }
            if wantCopilot {
                let r = await CopilotProvider.fetch()
                self.settle(.copilot, r.state, next: Date().addingTimeInterval(self.rhythm(.copilot)), final: r.final, fix: r.fix)
                if let u = r.state.usage { QuotaKeeper.shared.record(.copilot, u) }
                self.detectedPlans[.copilot] = r.plan
            }
            if wantCursor {
                let r = await CursorProvider.fetch()
                self.settle(.cursor, r.state)
                if let u = r.state.usage { QuotaKeeper.shared.record(.cursor, u) }
                self.detectedPlans[.cursor] = r.plan
            }
            if wantVibe {
                let since = Date().addingTimeInterval(-7 * 86400)
                let r = await Task.detached(priority: .utility) { Vibe.fetch(since: since) }.value
                self.settle(.vibe, r.state)
                self.detectedPlans[.vibe] = r.plan
                self.tokens[.vibe] = r.tokens
            }
        }
    }

    /// Forfait à afficher : seulement s'il est lu sur la machine (jamais un forfait supposé).
    func plan(_ id: ProviderID) -> String {
        if id != .antigravity, let p = state(id).usage?.plan { return p }
        return detectedPlans[id] ?? ""
    }

    /// Début de la fenêtre hebdomadaire : remise à zéro moins 7 jours, sinon les 7 derniers jours.
    func weekStart(_ id: ProviderID) -> Date {
        // Un mois n'est pas une semaine : son début est trop loin, et sa fin moins sept jours souvent à venir.
        if let w = state(id).usage?.long, let r = w.resetsAt, !w.isExpired, (w.duration ?? 0) <= 7 * 86400 {
            return min(r.addingTimeInterval(-7 * 86400), Date())
        }
        return Date().addingTimeInterval(-7 * 86400)
    }

    /// Un quota suivi par la page Activité, et sa mesure du moment.
    struct Quota: Identifiable, Equatable {
        let track: QuotaTrack
        var short: QuotaWindow?
        var long: QuotaWindow?
        var stale = false
        var id: QuotaTrack { track }
        func window(_ k: QuotaHistory.Kind) -> QuotaWindow? { k == .short ? short : long }
    }

    /// Les quotas des services affichés, dans l'ordre du panneau. Deux pour Antigravity, dont chaque groupe de modèles a le sien.
    func quotas(_ past: QuotaHistory) -> [Quota] {
        prefs.activeProviders.flatMap { id -> [Quota] in
            let u = state(id).usage, stale = isStale(id)
            if id == .antigravity, !antigravityGroups.isEmpty {
                return antigravityGroups.map { Quota(track: QuotaTrack(service: id, scope: $0.name), short: $0.short, long: $0.long, stale: stale) }
            }
            let main = QuotaTrack(service: id)
            guard u?.short != nil || u?.long != nil || past.short[main] != nil || past.long[main] != nil else { return [] }
            var out = [Quota(track: main, short: u?.short, long: u?.long, stale: stale)]
            // Le quota d'un modèle est pris sur celui du forfait : à zéro, il n'apprend rien.
            if let s = u?.scoped, s.effectivePercent > 0 { out.append(Quota(track: QuotaTrack(service: id, scope: s.label), long: s, stale: stale)) }
            return out
        }
    }

    /// Le quota que montre l'anneau d'un service.
    func ringTrack(_ id: ProviderID) -> QuotaTrack {
        guard id == .antigravity, let plan = state(id).usage?.plan else { return QuotaTrack(service: id) }
        return QuotaTrack(service: id, scope: antigravityGroups.first { AntigravityProvider.shortName($0.name) == plan }?.name)
    }

    /// `after` : ne relit que si la dernière lecture date d'au moins tant de secondes.
    func refreshCosts(after: TimeInterval = 0) {
        // Une demande pendant une lecture n'est pas perdue : la page attend peut-être 30 jours au lieu de 7.
        if costRunning, after == 0 { costAgain = true }
        guard !costRunning, Date().timeIntervalSince(costLast) >= after else { return }
        costRunning = true
        costLast = Date()
        let claudeSince = weekStart(.claude), codexSince = weekStart(.codex), cursorSince = weekStart(.cursor)
        let wantClaude = prefs.enabled[.claude] ?? true, wantCodex = prefs.enabled[.codex] ?? true
        let wantCursor = prefs.enabled[.cursor] ?? true, wantAgy = prefs.enabled[.antigravity] ?? true
        let agySince = weekStart(.antigravity)
        let days = ActivityStore.shared.reach
        Task.detached(priority: .utility) {
            // Les fenêtres d'abord : chaque réponse est rangée dans la sienne.
            QuotaKeeper.shared.catchUp(codex: wantCodex ? CodexCostScanner.shared.newLimits(since: codexSince) : nil, claude: wantClaude)
            let past = QuotaKeeper.shared.current
            var week = Activity(days: days, cuts: past.cuts(after: Activity.deep))
            let claude = wantClaude ? ClaudeCostScanner.shared.estimate(since: claudeSince, activity: &week) : nil
            let codex = wantCodex ? CodexCostScanner.shared.estimate(since: codexSince, activity: &week) : nil
            let cursor = wantCursor ? CursorCostScanner.shared.estimate(since: cursorSince, activity: &week) : nil
            let agy = wantAgy ? AntigravityCostScanner.shared.estimate(since: agySince, activity: &week) : nil
            let done = week
            await MainActor.run {
                ActivityStore.shared.set(done, past)
                UsageStore.shared.costs[.claude] = claude
                UsageStore.shared.costs[.codex] = codex
                UsageStore.shared.costs[.cursor] = cursor
                UsageStore.shared.costs[.antigravity] = agy
                UsageStore.shared.costRunning = false
                if UsageStore.shared.costAgain { UsageStore.shared.costAgain = false; UsageStore.shared.refreshCosts() }
            }
        }
    }

    private func rebuildAntigravity() {
        guard !antigravityGroups.isEmpty else { return }
        let u = AntigravityProvider.usage(from: antigravityGroups, selected: prefs.antigravityModel, measuredAt: agyRead)
        settle(.antigravity, .ok(u), issue: issues[.antigravity]?.why, next: issues[.antigravity]?.next)
    }

    /// Fenêtre que montre l'anneau selon le réglage. Réglage 5 h : une semaine épuisée
    /// l'emporte (service bloqué pour des jours). Réglage 7 j : l'anneau reste sur la semaine.
    func ringWindow(_ id: ProviderID) -> QuotaWindow? {
        guard let u = state(id).usage else { return nil }
        switch prefs.ringMetric {
        case .short:
            // Semaine épuisée : le service est bloqué pour des jours, elle l'emporte.
            if let l = u.long, l.effectivePercent >= 100 { return l }
            return u.short ?? u.long
        case .long:
            // 5 h épuisées : l'anneau garde la semaine, le point à côté du chiffre le signale.
            return u.long ?? u.short
        case .highest:
            // À égalité (les deux épuisées), la semaine : c'est elle qui bloque le plus longtemps.
            guard let s = u.short, let l = u.long else { return u.long ?? u.short }
            return s.effectivePercent > l.effectivePercent ? s : l
        }
    }

    func ringPercent(_ id: ProviderID) -> Double? { ringWindow(id)?.effectivePercent }

    /// Dessin, chiffre et précision de l'anneau d'un service.
    func ringFace(_ id: ProviderID) -> RingFace {
        switch state(id) {
        case .loading: return RingFace(look: .off, text: "…", spoken: tr("lecture en cours"))
        case .unavailable(let why): return RingFace(look: .off, text: fixes[id]?.word ?? "—", spoken: tr("quota non lu. \(why)"))
        case .noLimits:
            // Sous l'anneau : la consommation de la semaine, coût sinon tokens.
            var text = "—"
            if let c = costs[id], c.dollars > 0 { text = "≈" + Fmt.compactDollars(c.dollars) }
            else if let t = tokens[id] { text = Fmt.tokens(t.tokens) }
            return RingFace(look: .noLimits, text: text, spoken: tr("\(text) sur la semaine, sans limite lisible"))
        case .ok(let u):
            guard let w = ringWindow(id) else { return RingFace(look: .off, text: "—", spoken: tr("quota non lu")) }
            let p = w.effectivePercent, value = Fmt.used(p)
            if p >= 100, w.resetsAt != nil || !isStale(id) {
                // Un quota atteint le reste jusqu'à sa remise à zéro, même si le relevé date. Heure inconnue : on n'en sait rien.
                let back = w.resetsAt.map { Fmt.countdown(to: $0) }
                return RingFace(look: .exhausted, percent: 100, text: back ?? value,
                                spoken: tr("\(w.label), quota épuisé") + (back.map { tr(", retour dans \($0)") } ?? ""))
            }
            // Pas la fenêtre attendue (service qui ne l'a pas, ou « la plus consommée ») : dire laquelle on voit.
            // Copilot n'a qu'un quota au mois : en vue 7 j aussi, sa note reste.
            let expected = prefs.ringMetric == .long ? u.long : u.short
            let usual = w == expected && (prefs.ringMetric != .long || w.label == RingMetric.long.chip)
            if isStale(id), let m = u.measuredAt {
                // Une seule note tient sous l'anneau : la fenêtre passe devant l'âge, que l'horloge et la bulle disent déjà.
                return RingFace(look: .stale, percent: p, text: value, note: usual ? SessionList.short(m) : w.label,
                                spoken: tr("\(w.label), \(value) utilisés, relevé ancien, \(Fmt.age(of: m))"))
            }
            let warning = w == u.long ? u.paceWarning.map { ". \($0)" } ?? "" : ""
            return RingFace(look: .normal, percent: p, pace: w.elapsed(), text: value, note: usual ? nil : w.label,
                            spoken: tr("\(w.label), \(value) utilisés") + Self.back(w) + warning)
        }
    }

    private static func back(_ w: QuotaWindow) -> String {
        w.isExpired ? tr(", remis à zéro") : w.resetsAt.map { tr(", retour dans \(Fmt.countdown(to: $0))") } ?? ""
    }

    /// Tout le contenu de la bulle, en une phrase par ligne : pour qui l'écoute au lieu de la voir.
    func spokenDetail(_ id: ProviderID) -> String {
        guard let u = state(id).usage else { return Fmt.aloud("\(id.name) : \(ringFace(id).spoken)") }
        let plan = plan(id)
        var parts = [plan.isEmpty ? id.name : tr("\(id.name), forfait \(plan)")]
        let stale = isStale(id)
        for w in [u.short, u.long, u.scoped].compactMap({ $0 }) {
            let p = w.effectivePercent
            var t = w.label + (Fmt.french ? " : " : ": ") + (p >= 100 ? tr("épuisé") : tr("\(Fmt.used(p)) utilisés")) + Self.back(w)
            if !stale, p < 100, let e = w.elapsed() { t += p <= e * 100 ? tr(", il te reste de la marge") : tr(", plus vite que le temps ne passe") }
            if !stale, w == u.long, let warning = u.paceWarning { t += ". " + warning }
            parts.append(t)
        }
        if let r = u.reserve { parts.append(tr("\(r.label), autre quota du forfait : \(Fmt.used(r.effectivePercent)) utilisés")) }
        if let c = costs[id], c.dollars > 0 { parts.append(tr("Environ \(Fmt.dollars(c.dollars)) cette semaine")) }
        if let m = u.measuredAt { parts.append((stale ? tr("Relevé ancien, ") : tr("Mesuré ")) + Fmt.age(of: m)) }
        if stale, let i = issues[id] { parts.append(i.why) }
        return Fmt.aloud(parts.joined(separator: ". "))
    }

    /// Une ligne de menu : « 5 h 64 % · 7 j 37 % », sinon ce que dit l'anneau.
    func menuLine(_ id: ProviderID) -> String {
        guard let u = state(id).usage else {
            let f = ringFace(id)
            return [f.text, f.note].compactMap { $0 }.joined(separator: " ")
        }
        let w = [u.short, u.long].compactMap { $0 }.map { w in
            w.effectivePercent >= 100 ? "\(w.label) " + tr("épuisé") + Self.back(w) : "\(w.label) \(Fmt.used(w.effectivePercent))"
        }
        return w.joined(separator: " · ") + (isStale(id) ? u.measuredAt.map { " (" + Fmt.age(of: $0) + ")" } ?? "" : "")
    }

    /// Service épuisé : celui des anneaux affichés qui a le plus de marge, s'il en reste assez pour travailler.
    func elsewhere(_ id: ProviderID) -> String? {
        func used(_ u: Usage) -> Double { [u.short, u.long].compactMap { $0?.effectivePercent }.max() ?? 100 }
        guard let mine = state(id).usage, !isStale(id), used(mine) >= 100 else { return nil }
        let best = prefs.activeProviders.filter { $0 != id && !isStale($0) }
            .compactMap { o in state(o).usage.map { (o, 100 - used($0)) } }.max { $0.1 < $1.1 }
        guard let best, best.1 >= 20 else { return nil }
        return tr("Encore libre : \(best.0.name) \(Fmt.percent(best.1.rounded(.down)))")
    }

    /// Clic sur l'anneau, ou Entrée : ouvre l'app, ou règle le problème qu'annonce le mot sous l'anneau.
    /// Vrai si une app s'ouvre.
    @discardableResult func activate(_ id: ProviderID) -> Bool {
        if ringFace(id).look == .off, let fix = fix(id), fix.word != nil {
            fix.perform()
            if case .command = fix { return false }
            return true
        }
        prefs.open(id)
        return true
    }

    /// Point à côté du chiffre, un seul sens : regarde l'autre limite. Une limite que l'anneau ne montre pas est
    /// épuisée (les 5 h quand il montre la semaine, ou le quota d'un modèle comme Fable), ou la semaine ne tiendra
    /// pas jusqu'à sa remise à zéro. Rend la raison, pour VoiceOver ; nil : pas de point.
    func otherLimit(_ id: ProviderID) -> String? {
        guard let u = state(id).usage, let w = ringWindow(id), w.effectivePercent < 100 else { return nil }
        if [u.short, u.long, u.scoped].contains(where: { ($0?.effectivePercent ?? 0) >= 100 }) { return tr("Une autre limite est épuisée") }
        guard let l = u.long, w != l, !isStale(id), let warning = u.paceWarning else { return nil }
        return l.label + (Fmt.french ? " : " : ": ") + warning
    }
}
