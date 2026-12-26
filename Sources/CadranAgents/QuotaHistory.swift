import Foundation

/// Ce qu'une limite couvre : tout le forfait d'un service, ou seulement une partie de ses modèles.
struct QuotaTrack: Hashable, Sendable {
    let service: ProviderID
    /// Nom que lui donne le service : « Gemini Models » (Antigravity), « Fable » (Claude). Nil : tout le forfait.
    var scope: String? = nil

    /// Ce modèle consomme-t-il ce quota ?
    func covers(_ model: String) -> Bool {
        guard let scope else { return true }
        let m = model.lowercased()
        switch scope {
        case "Gemini Models": return m.hasPrefix("gemini")
        case "Claude and GPT models": return !m.hasPrefix("gemini")
        default: return m.contains(scope.lowercased())
        }
    }

    /// « Antigravity · Gemini »
    var name: String { scope.map { service.name + " · " + AntigravityProvider.shortName($0) } ?? service.name }
    /// Pour une liste étroite, où la pastille dit déjà le service.
    var shortName: String { scope.map(AntigravityProvider.shortName) ?? service.name }
}

struct QuotaReading: Equatable, Sendable {
    var track: QuotaTrack
    var start: Date
    var reset: Date
    var date: Date
    var percent: Double
}

/// Une fenêtre de quota, passée ou en cours, telle que les relevés l'ont vue se remplir.
struct QuotaSpan: Equatable, Identifiable, Sendable {
    struct Point: Equatable, Sendable { var date: Date; var percent: Double }
    let track: QuotaTrack
    let start: Date
    /// Remise à zéro annoncée.
    let reset: Date
    /// Remise à zéro réelle : plus tôt si la fenêtre suivante a commencé avant (crédit de remise à zéro de Codex).
    fileprivate(set) var end: Date
    /// Un point par hausse, du plus ancien au plus récent.
    fileprivate(set) var points: [Point]

    var id: Date { start }
    var peak: Double { points.last?.percent ?? 0 }
    /// Premier relevé qui la dit épuisée.
    var fullAt: Date? { points.first { $0.percent >= 100 }?.date }
    /// Temps passé épuisée, avant la remise à zéro.
    func blocked(until now: Date) -> TimeInterval { fullAt.map { max(0, min(end, now).timeIntervalSince($0)) } ?? 0 }
    func contains(_ d: Date) -> Bool { d >= start && d < end }

    /// Part consommée à cet instant, d'après le dernier relevé fait avant.
    func level(at d: Date) -> Double { points.last { $0.date <= d }?.percent ?? 0 }

    /// Faux si ce relevé n'apprend rien : même niveau, ou moins d'un point de plus.
    fileprivate mutating func add(_ d: Date, _ percent: Double) -> Bool {
        let i = points.lastIndex { $0.date <= d }.map { $0 + 1 } ?? 0
        let before = i > 0 ? points[i - 1].percent : 0
        guard percent >= before + 1 || (percent >= 100 && before < 100) || points.isEmpty else { return false }
        points.insert(Point(date: d, percent: percent), at: i)
        // Relevé arrivé en retard : les points suivants qu'il dépasse n'apprennent plus rien.
        var tail = Array(points[(i + 1)...])
        tail.removeAll { $0.percent <= percent }
        points.replaceSubrange((i + 1)..., with: tail)
        return true
    }
}

/// Les fenêtres de quota des dernières semaines, reconstruites à partir de relevés venus dans n'importe quel ordre.
struct QuotaHistory: Equatable, Sendable {
    enum Kind: String, Sendable { case short, long }

    private(set) var short: [QuotaTrack: [QuotaSpan]] = [:]
    private(set) var long: [QuotaTrack: [QuotaSpan]] = [:]
    /// Premier relevé de chaque quota : avant, on ne sait rien, ce qui n'est pas « rien consommé ».
    private(set) var since: [QuotaTrack: Date] = [:]

    /// Durée gardée, en jours.
    static let kept = 100.0

    func spans(_ k: Kind, _ t: QuotaTrack) -> [QuotaSpan] { (k == .short ? short[t] : long[t]) ?? [] }
    func span(_ k: Kind, _ t: QuotaTrack, at d: Date) -> QuotaSpan? { spans(k, t).last { $0.contains(d) } }

    /// Vrai si le relevé apprend quelque chose.
    @discardableResult mutating func add(_ r: QuotaReading) -> Bool {
        // À la minute : d'une lecture à l'autre, une même remise à zéro bouge de quelques secondes.
        func minute(_ d: Date) -> Date { Date(timeIntervalSince1970: ((d.timeIntervalSince1970 + 1) / 60).rounded(.down) * 60) }
        let start = minute(r.start), reset = minute(r.reset)
        guard reset > start, r.percent.isFinite, r.date >= start.addingTimeInterval(-120), r.date <= reset.addingTimeInterval(120) else { return false }
        let first = since[r.track]
        if first.map({ r.date < $0 }) ?? true { since[r.track] = r.date }
        // À zéro, certaines fenêtres n'ont pas commencé et leur fin recule à chaque lecture : rien à dessiner.
        guard r.percent > 0 else { return first == nil }
        let kind: Kind = reset.timeIntervalSince(start) < 2 * 86400 ? .short : .long
        var list = spans(kind, r.track)
        let slack: TimeInterval = kind == .short ? 600 : 3600
        if let i = list.lastIndex(where: { abs($0.reset.timeIntervalSince(reset)) <= slack }) {
            guard list[i].add(r.date, min(100, r.percent)) else { return first == nil }
        } else {
            let i = list.firstIndex { $0.reset > reset } ?? list.count
            list.insert(QuotaSpan(track: r.track, start: start, reset: reset, end: reset, points: [.init(date: r.date, percent: min(100, r.percent))]), at: i)
            for j in list.indices {
                let next = j + 1 < list.count ? list[j + 1].start : .distantFuture
                list[j].end = max(list[j].start.addingTimeInterval(60), min(list[j].reset, next))
            }
        }
        if kind == .short { short[r.track] = list } else { long[r.track] = list }
        return true
    }

    /// Débuts et fins des fenêtres de chaque service : de quoi ranger une réponse dans la bonne.
    func cuts(after: Date) -> [ProviderID: [Date]] {
        var out: [ProviderID: Set<Date>] = [:]
        for list in Array(short.values) + Array(long.values) {
            for s in list where s.end > after { out[s.track.service, default: []].formUnion([s.start, s.end]) }
        }
        return out.mapValues { $0.sorted() }
    }
}

/// Garde l'historique d'un lancement à l'autre, dans `~/Library/Application Support/CadranAgents/quotas.tsv` : une date,
/// un quota, un pourcentage, rien d'autre. Ne quitte jamais ce Mac.
/// Aucun service ne donne son passé : il vient de ce que l'app relève, et de ce que Codex (ses journaux) et
/// Claude Code (`~/.claude/quota.log`, quand il existe) ont noté pendant qu'elle était fermée.
final class QuotaKeeper: @unchecked Sendable {
    static let shared = QuotaKeeper(QuotaKeeper.home)
    private static var home: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("CadranAgents/quotas.tsv")
    }
    private static let title = "date\tservice\tquota\tdebut\tfin\tpourcent\n"

    private let file: URL
    private let lock = NSLock()
    private var history = QuotaHistory()
    private var loaded = false
    /// Aucun fichier au démarrage : le passé de Codex reste à relire, une seule fois.
    private var fresh = false
    private var logRead: UInt64 = 0

    init(_ file: URL) { self.file = file }

    var current: QuotaHistory { lock.withLock { load(); return history } }

    /// Un relevé lu en direct auprès du service.
    func record(_ id: ProviderID, _ u: Usage) {
        guard let at = u.measuredAt else { return }
        var r = [reading(QuotaTrack(service: id), u.short, at), reading(QuotaTrack(service: id), u.long, at)]
        // Le quota d'un modèle ne dit pas sa durée : c'est une semaine.
        if let s = u.scoped { r.append(reading(QuotaTrack(service: id, scope: s.label), s, at, length: 7 * 86400)) }
        absorb(r.compactMap { $0 })
    }
    func record(_ groups: [AntigravityGroup], at: Date) {
        absorb(groups.flatMap { g -> [QuotaReading?] in
            let t = QuotaTrack(service: .antigravity, scope: g.name)
            return [reading(t, g.short, at), reading(t, g.long, at)]
        }.compactMap { $0 })
    }
    private func reading(_ t: QuotaTrack, _ w: QuotaWindow?, _ at: Date, length: TimeInterval? = nil) -> QuotaReading? {
        // Jamais entamé, un quota peut n'avoir aucune remise à zéro (Antigravity) : il est suivi quand même.
        guard let w, let d = length ?? w.duration, let reset = w.resetsAt ?? (w.usedPercent <= 0 ? at.addingTimeInterval(d) : nil) else { return nil }
        return QuotaReading(track: t, start: reset.addingTimeInterval(-d), reset: reset, date: at, percent: w.usedPercent)
    }

    /// Relevés notés par les outils. `codex` : ceux de ses journaux récents.
    func catchUp(codex: [QuotaReading]?, claude: Bool) {
        let first = lock.withLock { () -> Bool in load(); defer { fresh = false }; return fresh }
        if let codex { absorb(first ? CodexCostScanner.pastLimits(days: QuotaHistory.kept) + codex : codex) }
        // Ce fichier-là reste sur le Mac : inutile d'en garder une copie.
        if claude { absorb(claudeLog(), save: false) }
    }

    private func absorb(_ list: [QuotaReading], save: Bool = true) {
        guard !list.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        load()
        let oldest = Date().addingTimeInterval(-QuotaHistory.kept * 86400)
        let new = list.filter { $0.date > oldest }.sorted { $0.date < $1.date }.filter { history.add($0) }
        if save, !new.isEmpty { append(new) }
    }

    // MARK: Fichier

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { fresh = true; return }
        let oldest = Date().addingTimeInterval(-QuotaHistory.kept * 86400)
        var all: [QuotaReading] = [], old = 0
        for line in text.split(separator: "\n").dropFirst() {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard f.count == 6, let at = Double(f[0]), let id = ProviderID(rawValue: String(f[1])), let a = Double(f[3]), let b = Double(f[4]), let p = Double(f[5]) else { continue }
            let r = QuotaReading(track: QuotaTrack(service: id, scope: f[2].isEmpty ? nil : String(f[2])), start: Date(timeIntervalSince1970: a),
                                 reset: Date(timeIntervalSince1970: b), date: Date(timeIntervalSince1970: at), percent: p)
            if r.date > oldest { all.append(r) } else { old += 1 }
        }
        all.sort { $0.date < $1.date }
        for r in all { history.add(r) }
        // Le trop vieux part par paquets, pas à chaque lancement.
        if old > 500 { try? (Self.title + all.map(Self.row).joined()).write(to: file, atomically: true, encoding: .utf8) }
    }

    private static func row(_ r: QuotaReading) -> String {
        func n(_ d: Date) -> String { String(Int(d.timeIntervalSince1970.rounded(.down))) }
        let scope = (r.track.scope ?? "").replacingOccurrences(of: "[\\t\\n\\r]", with: " ", options: .regularExpression)
        return [n(r.date), r.track.service.rawValue, scope, n(r.start), n(r.reset), String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), r.percent)].joined(separator: "\t") + "\n"
    }

    private func append(_ list: [QuotaReading]) {
        let text = list.map(Self.row).joined()
        guard let h = try? FileHandle(forWritingTo: file) else {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? (Self.title + text).write(to: file, atomically: true, encoding: .utf8)
            return
        }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: Data(text.utf8))
    }

    // MARK: quota.log de Claude Code

    /// Les lignes ajoutées depuis la dernière lecture.
    private func claudeLog() -> [QuotaReading] {
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        let t = QuotaTrack(service: .claude), oldest = Date().addingTimeInterval(-QuotaHistory.kept * 86400)
        var out: [QuotaReading] = []
        let from = lock.withLock { logRead }
        let size = (try? FileManager.default.attributesOfItem(atPath: ClaudeProvider.log.path)[.size] as? UInt64) ?? 0
        guard size != from else { return [] }
        let end = JSONLines.read(ClaudeProvider.log, from: size < from ? 0 : from) { line in
            let f = String(decoding: line.bytes, as: UTF8.self).split(separator: "\t", omittingEmptySubsequences: false)
            guard f.count >= 5, let at = date.date(from: String(f[0])), at > oldest else { return }
            for (p, r, length) in [(f[1], f[2], 5 * 3600.0), (f[3], f[4], 7 * 86400.0)] {
                // Une colonne vide décale les suivantes : la date de fin doit tomber dans la fenêtre.
                guard let p = Double(p), (0...100).contains(p), let end = Double(r) else { continue }
                let reset = Date(timeIntervalSince1970: end)
                out.append(QuotaReading(track: t, start: reset.addingTimeInterval(-length), reset: reset, date: at, percent: p))
            }
        }
        lock.withLock { logRead = end }
        return out
    }
}
