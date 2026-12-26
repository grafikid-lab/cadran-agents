import Foundation

enum ProviderError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        if case .message(let m) = self { return m }
        return nil
    }
}

private let home = FileManager.default.homeDirectoryForCurrentUser

// MARK: - Codex

/// Lit le dernier bloc `rate_limits` écrit par la CLI Codex dans ses journaux de session.
enum CodexProvider {
    static let root = home.appendingPathComponent(".codex/sessions")

    static func fetch() throws -> Usage {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else {
            throw ProviderError.message(tr("Dossier ~/.codex/sessions introuvable. Codex est-il installé ?"))
        }
        var files: [(URL, Date)] = []
        if let en = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey]) {
            for case let url as URL in en where url.pathExtension == "jsonl" {
                let d = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                files.append((url, d))
            }
        }
        files.sort { $0.1 > $1.1 }
        for (url, _) in files.prefix(12) {
            if let u = lastRateLimits(in: url) { return u }
        }
        throw ProviderError.message(tr("Aucune limite trouvée dans les sessions récentes. Lance une requête Codex pour en produire."))
    }

    private static func lastRateLimits(in url: URL) -> Usage? {
        guard let text = tail(of: url, bytes: 3_000_000) else { return nil }
        for line in text.split(separator: "\n").reversed() where line.contains("\"rate_limits\":{") {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let payload = obj["payload"] as? [String: Any],
                  let rl = payload["rate_limits"] as? [String: Any] else { continue }
            // Seules les limites de Codex lui-même (pas celles d'un autre produit du compte).
            if let lid = rl["limit_id"] as? String, lid != "codex" { continue }
            let (short, long) = Usage.arranged(window(rl["primary"], fallbackLabel: tr("5 h")), minutesA: minutes(rl["primary"]),
                                               window(rl["secondary"], fallbackLabel: tr("7 j")), minutesB: minutes(rl["secondary"]))
            if short == nil && long == nil { continue }
            let plan = (rl["plan_type"] as? String).map { $0.prefix(1).uppercased() + $0.dropFirst() }
            let measured = (obj["timestamp"] as? String).flatMap(parseISO)
            return Usage(short: short, long: long, plan: plan, measuredAt: measured)
        }
        return nil
    }

    private static func minutes(_ any: Any?) -> Int? {
        ((any as? [String: Any])?["window_minutes"] as? NSNumber)?.intValue
    }

    private static func window(_ any: Any?, fallbackLabel: String) -> QuotaWindow? {
        guard let w = any as? [String: Any], let used = (w["used_percent"] as? NSNumber)?.doubleValue else { return nil }
        let minutes = (w["window_minutes"] as? NSNumber)?.intValue
        let reset = (w["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
        return QuotaWindow(label: minutes.map(windowLabel) ?? fallbackLabel, usedPercent: used, resetsAt: reset)
    }

    static func windowLabel(minutes: Int) -> String {
        if minutes % 1440 == 0 { return tr("\(minutes / 1440) j") }
        if minutes % 60 == 0 { return "\(minutes / 60) h" }
        return "\(minutes) min"
    }
}

// MARK: - Claude Code

/// Lit la dernière ligne de ~/.claude/quota.log (TSV écrit par ~/.claude/statusline.sh, et par `record`) :
/// timestamp, five_hour_pct, five_hour_resets_at, seven_day_pct, seven_day_resets_at
enum ClaudeProvider {
    /// `CADRAN_QUOTA_LOG` remplace le fichier (tests).
    static let log = ProcessInfo.processInfo.environment["CADRAN_QUOTA_LOG"].map { URL(fileURLWithPath: $0) }
        ?? home.appendingPathComponent(".claude/quota.log")

    static func fetch() throws -> Usage {
        guard let text = tail(of: log, bytes: 16_000) else {
            throw ProviderError.message(tr("~/.claude/quota.log introuvable. Il est écrit par ton statusline Claude Code."))
        }
        // Chaque fenêtre prend la dernière valeur valide : une ligne peut porter « null »
        // ou des colonnes décalées (champ vide avalé par `read`), on l'ignore alors.
        var short: QuotaWindow?, long: QuotaWindow?, measured: Date?
        for line in text.split(separator: "\n").reversed().prefix(400) {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 5, f[0] != "timestamp" else { continue }
            if short == nil, let w = window(pct: f[1], reset: f[2], label: tr("5 h")) {
                short = w; measured = measured ?? parseOffsetDate(f[0])
            }
            if long == nil, let w = window(pct: f[3], reset: f[4], label: tr("7 j")) {
                long = w; measured = measured ?? parseOffsetDate(f[0])
            }
            if short != nil && long != nil { break }
        }
        guard short != nil || long != nil else {
            throw ProviderError.message(tr("quota.log ne contient encore aucune mesure valide."))
        }
        return Usage(short: short, long: long, plan: nil, measuredAt: measured)
    }

    private static func window(pct: String, reset: String, label: String) -> QuotaWindow? {
        guard let p = Double(pct), (0...100).contains(p),
              let t = Double(reset), t > 1_600_000_000 else { return nil }
        let r = Date(timeIntervalSince1970: t)
        return QuotaWindow(label: label, usedPercent: p, resetsAt: r)
    }

    /// Ajoute un relevé à quota.log, pour les scripts qui y lisent le quota avant de lancer un travail :
    /// le statusline n'écrit que depuis une session de terminal, et seulement quand un chiffre change.
    /// À n'appeler qu'avec un relevé lu en direct : l'app se sert aussi de ce fichier comme secours et
    /// relirait ses propres vieilles valeurs. Ne crée jamais le fichier : son absence veut dire « non merci ».
    static func record(_ u: Usage) {
        guard let at = u.measuredAt.map({ Date(timeIntervalSince1970: $0.timeIntervalSince1970.rounded(.down)) }),
              let s = u.short, let l = u.long, let sr = s.resetsAt, let lr = l.resetsAt else { return }
        let text = tail(of: log, bytes: 4_000) ?? ""
        func percent(_ w: QuotaWindow) -> Int { w.usedPercent < 100 ? min(99, Int(w.usedPercent.rounded())) : 100 }
        // Remise à zéro à la minute ronde, comme l'écrit le statusline : les scripts regroupent les lignes par fenêtre.
        func minute(_ d: Date) -> Int { Int((d.timeIntervalSince1970 / 60).rounded()) * 60 }
        let row: [Int] = [percent(s), minute(sr), percent(l), minute(lr)]
        let last = text.split(separator: "\n").last?.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) ?? []
        if last.count >= 5, let when = parseOffsetDate(last[0]) {
            if when >= at { return }
            // Rien de neuf, à un point près (le statusline arrondit autrement) : une ligne par quart d'heure suffit.
            let old = last[1...4].compactMap { Int($0) }
            if old.count == 4, old[1] == row[1], old[3] == row[3], abs(old[0] - row[0]) <= 1, abs(old[2] - row[2]) <= 1,
               at.timeIntervalSince(when) < 900 { return }
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        let start = text.isEmpty ? "timestamp\tfive_hour_pct\tfive_hour_resets_at\tseven_day_pct\tseven_day_resets_at\n"
            : text.hasSuffix("\n") ? "" : "\n"
        let line = start + ([f.string(from: at)] + row.map(String.init)).joined(separator: "\t") + "\n"
        // Sans O_CREAT : un fichier absent le reste. En ajout et d'une seule écriture : une ligne écrite au même
        // moment par le statusline ne peut pas s'y mêler.
        let fd = open(log.path, O_WRONLY | O_APPEND)
        guard fd >= 0 else { return }
        defer { close(fd) }
        let bytes = Array(line.utf8)
        _ = write(fd, bytes, bytes.count)
    }
}

// MARK: - Utilitaires

func tail(of url: URL, bytes: Int) -> String? {
    guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? h.close() }
    guard let size = try? h.seekToEnd() else { return nil }
    let start = size > UInt64(bytes) ? size - UInt64(bytes) : 0
    try? h.seek(toOffset: start)
    guard let data = try? h.readToEnd() else { return nil }
    return String(decoding: data, as: UTF8.self)
}

func parseISO(_ s: String) -> Date? {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = f.date(from: s) { return d }
    f.formatOptions = [.withInternetDateTime]
    return f.date(from: s)
}

/// « 2026-12-17T13:05:13+0100 »
func parseOffsetDate(_ s: String) -> Date? {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
    return f.date(from: s)
}
