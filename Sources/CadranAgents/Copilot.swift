import Foundation

/// Copilot : quota du mois, lu par la CLI GitHub (`gh api`).
/// Il se compte en crédits IA depuis juin 2026, encore en requêtes premium sur un forfait annuel plus ancien ;
/// GitHub garde le même champ pour les deux.
/// Pas de jeton manipulé ici : `gh` s'authentifie lui-même.
enum CopilotProvider {
    struct Reading {
        let state: ProviderState
        let plan: String?
        /// Réponse sûre (pas d'abonnement) : un ancien relevé ne vaut plus.
        var final = false
        var fix: ServiceFix? = nil
    }

    private static let signIn = ServiceFix.command("gh auth login", signIn: true)

    static func fetch() async -> Reading {
        guard let gh = Tools.find("gh")?.path else {
            return Reading(state: .unavailable(tr("Commande gh introuvable : c'est elle qui donne le quota Copilot.")), plan: nil, fix: .install(.copilot))
        }
        do {
            let (data, status) = try await AntigravityProvider.runStatus(gh, ["api", "/copilot_internal/user"], timeout: 30, label: "gh api")
            return parse(data, status: status)
        } catch {
            return Reading(state: .unavailable(error.localizedDescription), plan: nil)
        }
    }

    /// Champs lus : `access_type_sku`, `copilot_plan`, `quota_reset_date(_utc)`,
    /// `quota_snapshots.premium_interactions` (`percent_remaining` ou `remaining` / `entitlement`, `unlimited`, `overage_count`, `credits_used`).
    /// `status` : code de sortie de `gh`, 4 quand il lui faut une connexion.
    static func parse(_ data: Data, status: Int32 = 0) -> Reading {
        let text = String(data: data, encoding: .utf8) ?? ""
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, status != 0, status != 4 {
            return Reading(state: .unavailable(tr("gh n'a pas pu joindre GitHub.")), plan: nil)
        }
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            let signedOut = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text.contains("401") || text.lowercased().contains("auth")
            let why = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? tr("gh n'a rien renvoyé : il n'est sans doute pas connecté à GitHub.")
                : text.contains("401") || text.lowercased().contains("auth")
                ? tr("gh n'est pas connecté à GitHub.")
                : tr("Réponse de GitHub illisible.")
            return Reading(state: .unavailable(why), plan: nil, fix: signedOut ? signIn : nil)
        }
        // Erreur de l'API GitHub, renvoyée en JSON (« Bad credentials », « Not Found »…).
        if let message = o["message"] as? String, o["copilot_plan"] == nil, o["quota_snapshots"] == nil {
            let m = message.lowercased()
            let signedOut = m.contains("credential") || m.contains("auth") || (o["status"] as? String) == "401"
            let why = signedOut
                ? tr("gh n'est pas connecté à GitHub.")
                : m.contains("not found")
                ? tr("Pas d'abonnement Copilot actif sur le compte GitHub connecté à gh.")
                : tr("GitHub a répondu : \(message.prefix(120))")
            return Reading(state: .unavailable(why), plan: nil, final: m.contains("not found"), fix: signedOut ? signIn : nil)
        }
        let plan = (o["copilot_plan"] as? String).map { $0.prefix(1).uppercased() + $0.dropFirst() }
        let snapshots = o["quota_snapshots"] as? [String: Any] ?? [:]
        let sku = o["access_type_sku"] as? String ?? ""
        guard let premium = snapshots["premium_interactions"] as? [String: Any] else {
            let why = sku == "no_access" || snapshots.isEmpty
                ? tr("Pas d'abonnement Copilot actif sur le compte GitHub connecté à gh.")
                : tr("GitHub ne renvoie pas de quota mensuel pour ce compte.")
            return Reading(state: .unavailable(why), plan: sku == "no_access" ? nil : plan, final: true)
        }
        if premium["unlimited"] as? Bool == true {
            return Reading(state: .noLimits(tr("Pas de limite mensuelle sur ce forfait.")), plan: plan)
        }
        var used: Double?
        let percent = number(premium["percent_remaining"]).map { 100 - $0 }
        var counted: Double?
        if let rem = number(premium["remaining"]), let ent = number(premium["entitlement"]), ent > 0 {
            counted = min(100, (ent - rem) / ent * 100)   // au-delà : du dépassement payant
        }
        // GitHub envoie parfois « 100 % restants » à côté de compteurs qui disent le contraire : ne rien
        // affirmer plutôt que d'afficher un faux 0 %. Deux points d'écart restent de l'arrondi.
        let clash = percent.map { p in counted.map { abs($0 - min(100, p)) > 2 } ?? false } ?? false
        let overage = (number(premium["overage_count"]) ?? 0) > 0
        let untouched = (percent ?? counted).map { $0 <= 0 } ?? false
        if clash || (overage && untouched && number(premium["credits_used"]) == 0) {
            return Reading(state: .unavailable(tr("GitHub renvoie des chiffres qui se contredisent. Ta consommation est sur github.com/settings/copilot.")), plan: plan)
        }
        used = percent ?? counted
        guard let used else {
            return Reading(state: .unavailable(tr("Quota Copilot présent mais sans pourcentage lisible.")), plan: plan)
        }
        let reset = (o["quota_reset_date_utc"] as? String).flatMap(parseISO)
            ?? (o["quota_reset_date"] as? String).flatMap(parseDay)
        let month = QuotaWindow(label: tr("mois"), usedPercent: used, resetsAt: reset)
        return Reading(state: .ok(Usage(short: nil, long: month, plan: plan, measuredAt: Date())), plan: plan)
    }

    private static func number(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let s = v as? String { return Double(s) }
        return nil
    }

    private static func parseDay(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: String(s.prefix(10)))
    }
}

/// Cursor : seul le forfait est lisible localement (clé non secrète de state.vscdb).
/// La consommation n'est pas enregistrée sur la machine.
enum CursorProvider {
    static let database = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb").path

    static func fetch() async -> CopilotProvider.Reading {
        guard FileManager.default.fileExists(atPath: database) else {
            return .init(state: .unavailable(tr("Cursor n'est pas installé ou n'a jamais été ouvert sur ce Mac.")), plan: nil)
        }
        var plan: String?
        if let data = try? await AntigravityProvider.run(
            "/usr/bin/sqlite3",
            ["-readonly", database, "select value from ItemTable where key = 'cursorAuth/stripeMembershipType';"],
            timeout: 10, label: "sqlite3"),
           let v = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
            plan = v.prefix(1).uppercased() + v.dropFirst()
        }
        return .init(state: .noLimits(tr("Limites non lisibles : Cursor ne les enregistre pas sur ce Mac.")), plan: plan)
    }
}
