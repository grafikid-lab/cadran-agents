import AppKit
import Combine
import UserNotifications

/// Une alerte à montrer. `id` stable : la même situation n'alerte qu'une fois, et se retire quand elle est réglée.
struct Alert: Equatable {
    let id: String
    let title: String
    let body: String
}

/// Décide quoi annoncer, sans rien afficher : trois situations seulement, jamais un simple tour fini.
struct AlertRules {
    /// Une session bloquée depuis moins longtemps n'est pas annoncée : tu es sans doute en train d'y répondre.
    static let grace: TimeInterval = 10

    /// Sessions bloquées déjà annoncées, ou déjà là au lancement.
    private(set) var blocked: Set<String> = []
    /// Services dont un quota bloquant est épuisé.
    private(set) var exhausted: Set<String>
    /// Seuils déjà annoncés, par service, fenêtre et remise à zéro.
    private(set) var crossed: Set<String>
    private var sessionsRead = false

    init(exhausted: Set<String> = [], crossed: Set<String> = []) {
        self.exhausted = exhausted
        self.crossed = crossed
    }

    /// Alertes nouvelles, et celles à retirer (la session n'attend plus).
    mutating func sessions(_ list: [AgentSession], hideNames: Bool, now: Date = Date()) -> (show: [Alert], drop: [String]) {
        let stuck = list.filter { $0.blocked }
        let ids = Set(stuck.map { "session " + $0.seenKey })
        let drop = blocked.subtracting(ids)
        blocked.formIntersection(ids)
        // Au lancement, ce qui attend déjà se voit dans le panneau : pas d'avalanche.
        if !sessionsRead { sessionsRead = true; blocked = ids; return ([], Array(drop)) }
        let new = stuck.filter { !blocked.contains("session " + $0.seenKey) && now.timeIntervalSince($0.since) >= Self.grace }
        blocked.formUnion(new.map { "session " + $0.seenKey })
        return (new.map { x in
            Alert(id: "session " + x.seenKey, title: hideNames ? tr("Une session t'attend") : x.name,
                  body: tr("Bloquée (\(x.asks ?? tr("réponse"))) · \(x.host.label)"))
        }, Array(drop))
    }

    mutating func forget(_ id: ProviderID) { exhausted.remove(id.rawValue) }

    /// `threshold` : 80 ou 95, 0 pour aucun. Un relevé ancien n'annonce rien.
    mutating func quota(_ id: ProviderID, _ state: ProviderState, stale: Bool, threshold: Int, now: Date = Date()) -> (show: [Alert], drop: [String]) {
        guard let u = state.usage, !stale else { return ([], []) }
        var show: [Alert] = [], drop: [String] = []
        let windows = [u.short, u.long].compactMap { $0 }
        let out = windows.contains { $0.effectivePercent >= 100 }
        let back = "quota " + id.rawValue
        if out {
            if exhausted.insert(id.rawValue).inserted { drop.append(back) }
        } else if exhausted.remove(id.rawValue) != nil {
            show.append(Alert(id: back, title: tr("\(id.name) est de nouveau disponible"), body: windows.map { tr("\($0.label) : \(Fmt.used($0.effectivePercent)) utilisés") }.joined(separator: " · ")))
        }
        // Une fenêtre remise à zéro est oubliée ; l'heure est arrondie, elle varie de quelques secondes d'un relevé à l'autre.
        crossed = crossed.filter { k in k.split(separator: "@").last.flatMap { Double($0) }.map { $0 * 600 > now.timeIntervalSince1970 - 600 } ?? false }
        for w in windows + [u.scoped].compactMap({ $0 }) where threshold > 0 && w.effectivePercent >= Double(threshold) {
            guard let r = w.resetsAt else { continue }
            let key = "\(id.rawValue) \(w.label) \(threshold)@\(Int((r.timeIntervalSince1970 / 600).rounded()))"
            guard crossed.insert(key).inserted else { continue }
            let p = w.effectivePercent
            show.append(Alert(id: "seuil \(id.rawValue) \(w.label)",
                              title: p >= 100 ? tr("\(id.name) : quota épuisé (\(w.label))") : tr("\(id.name) : \(Fmt.used(p)) utilisés (\(w.label))"),
                              body: tr("Retour dans \(Fmt.countdown(to: r, from: now))")))
        }
        return (show, drop)
    }
}

/// Notifications de macOS, coupées d'office. L'autorisation se demande quand la personne les active, jamais avant.
@MainActor
final class Notifier: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    private let d = UserDefaults.standard

    @Published private(set) var on: Bool { didSet { d.set(on, forKey: "notify") } }
    @Published var sessions: Bool { didSet { d.set(sessions, forKey: "notifySessions") } }
    @Published var quotaBack: Bool { didSet { d.set(quotaBack, forKey: "notifyQuotaBack") } }
    /// 0, 80 ou 95.
    @Published var threshold: Int { didSet { d.set(threshold, forKey: "notifyThreshold") } }
    /// Refusées dans les réglages de macOS.
    @Published private(set) var denied = false
    @Published private(set) var error: String?

    /// Ouvre le détail d'un service (branché par l'app).
    var showService: (ProviderID) -> Void = { _ in }
    private var rules: AlertRules
    private var bag = Set<AnyCancellable>()
    /// Sans paquet d'app, le centre de notifications de macOS interrompt le programme.
    private var center: UNUserNotificationCenter? { Bundle.main.bundleIdentifier == nil || Bundle.main.bundleURL.pathExtension != "app" ? nil : .current() }

    private override init() {
        on = d.bool(forKey: "notify")
        sessions = d.object(forKey: "notifySessions") as? Bool ?? true
        quotaBack = d.object(forKey: "notifyQuotaBack") as? Bool ?? true
        threshold = d.object(forKey: "notifyThreshold") as? Int ?? 0
        rules = AlertRules(exhausted: Set(d.stringArray(forKey: "notifyExhausted") ?? []), crossed: Set(d.stringArray(forKey: "notifyCrossed") ?? []))
        super.init()
    }

    func start() {
        center?.delegate = self
        // À chaque lecture, même sans changement : une session bloquée ne s'annonce qu'après un délai.
        SessionStore.shared.scanned.sink { [weak self] in self?.checkSessions() }.store(in: &bag)
        // `objectWillChange` précède le changement : lire au tour suivant.
        UsageStore.shared.objectWillChange.throttle(for: 1, scheduler: RunLoop.main, latest: true).sink { [weak self] in self?.checkQuotas() }.store(in: &bag)
        // Un autre groupe de modèles suivi : son quota libre n'est pas un « retour » de celui d'avant.
        Prefs.shared.$antigravityModel.dropFirst().sink { [weak self] _ in self?.rules.forget(.antigravity) }.store(in: &bag)
        if on { check() }
    }

    /// Active les notifications : macOS demande l'accord la première fois.
    func set(_ v: Bool) {
        error = nil
        guard v else { on = false; denied = false; return }
        guard let center else { error = tr("Lance Cadran Agents depuis /Applications."); return }
        on = true
        center.requestAuthorization(options: [.alert, .sound]) { ok, e in
            let text = (e as NSError?).flatMap { $0.domain == UNErrorDomain && $0.code == UNError.Code.notificationsNotAllowed.rawValue ? nil : $0.localizedDescription }
            Task { @MainActor in
                Notifier.shared.denied = !ok
                Notifier.shared.error = text
            }
        }
    }

    /// Relit l'accord : il se change dans les réglages de macOS.
    func check() {
        center?.getNotificationSettings { s in
            let no = s.authorizationStatus == .denied
            Task { @MainActor in Notifier.shared.denied = no }
        }
    }

    static let systemSettings = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=" + (Bundle.main.bundleIdentifier ?? ""))!

    // Les règles tournent même notifications coupées : les activer n'annonce pas le passé.
    private func checkSessions() {
        guard Prefs.shared.showSessions else { return }
        // Un logiciel masqué garde ses sessions bloquées dans la liste, mais n'envoie pas de notification.
        let heard = SessionStore.shared.sessions.filter { !Prefs.shared.hiddenHosts.contains($0.host.id) }
        let r = rules.sessions(heard, hideNames: Prefs.shared.hideSessionNames)
        send(sessions ? r.show : [], r.drop)
    }

    private func checkQuotas() {
        let s = UsageStore.shared
        let before = (rules.exhausted, rules.crossed)
        for id in Prefs.shared.activeProviders {
            let r = rules.quota(id, s.state(id), stale: s.isStale(id), threshold: threshold)
            send(r.show.filter { !$0.id.hasPrefix("quota ") || quotaBack }, r.drop)
        }
        if before.0 != rules.exhausted { d.set(rules.exhausted.sorted(), forKey: "notifyExhausted") }
        if before.1 != rules.crossed { d.set(rules.crossed.sorted(), forKey: "notifyCrossed") }
    }

    private func send(_ show: [Alert], _ drop: [String]) {
        guard on, let center else { return }
        if !drop.isEmpty { center.removeDeliveredNotifications(withIdentifiers: drop) }
        for a in show {
            let c = UNMutableNotificationContent()
            c.title = a.title
            c.body = a.body
            c.threadIdentifier = String(a.id.prefix { $0 != " " })
            center.add(UNNotificationRequest(identifier: a.id, content: c, trigger: nil))
        }
    }

    /// Clic : la session s'ouvre, ou le détail du service.
    func open(_ id: String) {
        let parts = id.split(separator: " ", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        if parts[0] == "session" {
            if let x = SessionStore.shared.sessions.first(where: { $0.seenKey == parts[1] }), x.canOpen { SessionStore.shared.open(x) }
        } else if let p = ProviderID(rawValue: String(parts[1].prefix { $0 != " " })) {
            showService(p)
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let id = response.notification.request.identifier
        Task { @MainActor in Notifier.shared.open(id) }
        done()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list])
    }
}
