import Foundation

struct CostEstimate: Equatable {
    var dollars: Double
    var since: Date
    var unpriced: Set<String>
}

// MARK: - Journaux JSONL

/// Lit un journal par morceaux. Une semaine de journaux pèse plus d'un gigaoctet : rien n'est gardé d'une
/// ligne à l'autre, et les objets JSON temporaires sont libérés à chaque morceau.
enum JSONLines {
    struct Line {
        let bytes: UnsafeRawBufferPointer

        /// Recherche brute, avant tout décodage JSON.
        func contains(_ key: StaticString) -> Bool {
            memmem(bytes.baseAddress!, bytes.count, key.utf8Start, key.utf8CodeUnitCount) != nil
        }
        var object: [String: Any]? {
            (try? JSONSerialization.jsonObject(with: Data(bytes))) as? [String: Any]
        }
    }

    /// Appelle `body` pour chaque ligne non vide à partir de `offset`, et renvoie la position après la dernière
    /// ligne complète. `partial` : lit aussi une dernière ligne sans retour final.
    @discardableResult
    static func read(_ url: URL, from offset: UInt64 = 0, partial: Bool = false, _ body: (Line) -> Void) -> UInt64 {
        guard let h = try? FileHandle(forReadingFrom: url) else { return offset }
        defer { try? h.close() }
        do { try h.seek(toOffset: offset) } catch { return offset }
        var done = offset
        // Début d'une ligne qui continue dans le morceau suivant. Un seul tampon, réutilisé.
        var rest: [UInt8] = []
        rest.reserveCapacity(4 << 20)
        var more = true
        while more {
            autoreleasepool {
                guard let chunk = try? h.read(upToCount: 1 << 20), !chunk.isEmpty else { more = false; return }
                let scanned = rest.count
                rest.append(contentsOf: chunk)
                var start = 0
                rest.withUnsafeBytes { all in
                    var from = scanned
                    while let nl = memchr(all.baseAddress! + from, 0x0A, all.count - from) {
                        let end = all.baseAddress!.distance(to: UnsafeRawPointer(nl))
                        if end > start { body(Line(bytes: UnsafeRawBufferPointer(rebasing: all[start..<end]))) }
                        start = end + 1
                        from = start
                        if from == all.count { break }
                    }
                }
                done += UInt64(start)
                rest.removeFirst(start)
            }
        }
        if partial, !rest.isEmpty { autoreleasepool { rest.withUnsafeBytes { body(Line(bytes: $0)) } } }
        return done
    }
}

// MARK: - Claude Code

/// Additionne le coût des messages assistant de ~/.claude/projects depuis `since`.
/// Les messages sont dédoublonnés par identifiant (une session reprise recopie l'historique).
/// Lecture incrémentale : un fichier déjà lu n'est relu qu'à partir de son ancienne taille.
/// Les tokens sont gardés et chiffrés à chaque calcul : un tarif ajouté depuis s'applique aussi au passé.
final class ClaudeCostScanner {
    static let shared = ClaudeCostScanner()
    private let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
    private var offsets: [String: UInt64] = [:]
    struct Message {
        var date: Date; var model: String
        var session: String
        /// Écrit par un sous-agent (`<session>/subagents/`).
        var aside: Bool
        /// Création du journal où il a été lu.
        var made: Date
        var tokens: Tokens
    }
    private var messages: [String: Message] = [:]
    /// Ce que les journaux disent de chaque session.
    private struct Origin {
        /// Dossier de la première réponse ; `home` : celui sous lequel Claude Code a rangé la session, d'où elle se reprend.
        var first: String?, home: String?
        /// Titre donné par l'utilisateur, ou à défaut par Claude Code.
        var given: String?, made: String?
        var entry: String?
        /// Le journal de la session a été lu, pas seulement celui d'un de ses sous-agents.
        var own = false
    }
    private var origins: [String: Origin] = [:]
    private let lock = NSLock()

    /// Coût depuis `since`. `activity` reçoit en plus le détail de ses jours.
    func estimate(since: Date, activity: inout Activity) -> CostEstimate {
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        let horizon = min(since, activity.start)
        var fresh: [(url: URL, start: UInt64, made: Date)] = []
        if let en = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) {
            for case let url as URL in en where url.pathExtension == "jsonl" {
                let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                guard let mod = v?.contentModificationDate, mod >= horizon,
                      let size = v?.fileSize.map(UInt64.init) else { continue }
                let start = offsets[url.path] ?? 0
                if size == start { continue }
                fresh.append((url, size < start ? 0 : start, (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? mod))
            }
        }
        // Le plus ancien d'abord : une réponse recopiée par une session reprise reste à celle qui l'a écrite.
        for f in fresh.sorted(by: { ($0.made, $0.url.path) < ($1.made, $1.url.path) }) { offsets[f.url.path] = read(f.url, from: f.start, made: f.made) }
        var total = 0.0
        var unpriced = Set<String>()
        var price = PriceLookup()
        for m in messages.values {
            let p = price(m.model)
            activity.add(.claude, session: "claude:" + m.session, date: m.date, model: m.model, price: p, aside: m.aside, m.tokens)
            guard m.date >= since else { continue }
            if let p { total += m.tokens.dollars(p) } else { unpriced.insert(m.model) }
        }
        for (id, o) in origins { activity.describe("claude:" + id, folder: o.home ?? o.first, title: o.given ?? o.made, origin: o.entry) }
        // Un mois, même si la page n'en montre qu'une semaine : passer à 30 jours ne relit que les journaux plus anciens.
        messages = messages.filter { $0.value.date >= Activity.deep }
        return CostEstimate(dollars: total, since: since, unpriced: unpriced)
    }

    /// Lit les lignes complètes à partir de `offset` ; renvoie la position après la dernière ligne complète.
    private func read(_ url: URL, from offset: UInt64, made: Date) -> UInt64 {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let aside = url.path.contains("/subagents/")
        let shelf = aside ? "" : url.deletingLastPathComponent().lastPathComponent
        var folder: String?
        return JSONLines.read(url, from: offset) { line in
            // Titre de la session : une ligne courte, à part.
            if !aside, line.bytes.count < 2000, line.contains("-title\""), let obj = line.object, let id = obj["sessionId"] as? String {
                if obj["type"] as? String == "custom-title", let t = Self.title(obj["customTitle"]) { origins[id, default: Origin()].given = t }
                if obj["type"] as? String == "ai-title", let t = Self.title(obj["aiTitle"]) { origins[id, default: Origin()].made = t }
                return
            }
            // filtre rapide avant le décodage JSON
            guard line.bytes.count > 200, line.contains("\"usage\""), line.contains("\"assistant\""),
                  let obj = line.object,
                  (obj["type"] as? String) == "assistant",
                  let msg = obj["message"] as? [String: Any],
                  let usage = msg["usage"] as? [String: Any],
                  let model = msg["model"] as? String, !model.hasPrefix("<"),   // messages synthétiques
                  let ts = (obj["timestamp"] as? String).flatMap({ iso.date(from: $0) }) else { return }
            let id = (msg["id"] as? String) ?? "\(url.lastPathComponent)#\(ts.timeIntervalSince1970)"
            let session = (obj["sessionId"] as? String) ?? url.deletingPathExtension().lastPathComponent
            var o = origins[session] ?? Origin()
            if !aside, !o.own { o.own = true; o.first = nil }
            if let cwd = obj["cwd"] as? String, cwd != folder {
                folder = cwd
                if o.first == nil { o.first = cwd }
                if o.home == nil, !aside, Self.shelf(cwd) == shelf { o.home = cwd }
            }
            if o.entry == nil { o.entry = obj["entrypoint"] as? String }
            origins[session] = o
            // Recopiée par une session reprise : elle reste à la première.
            let old = messages[id].flatMap { $0.made <= made ? $0 : nil }
            messages[id] = Message(date: ts, model: model, session: old?.session ?? session, aside: old?.aside ?? aside, made: old?.made ?? made, tokens: Self.tokens(usage))
        }
    }

    private static func title(_ v: Any?) -> String? {
        guard let t = (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return String(t.prefix(80))
    }

    /// Nom du dossier où Claude Code range les sessions d'un dossier de travail.
    static func shelf(_ folder: String) -> String {
        String(decoding: folder.utf16.map { u in
            (48...57).contains(u) || (65...90).contains(u) || (97...122).contains(u) ? UInt8(u) : 45
        }, as: UTF8.self)
    }

    private static func tokens(_ u: [String: Any]) -> Tokens {
        func n(_ k: String) -> Double { (u[k] as? NSNumber)?.doubleValue ?? 0 }
        let creation = n("cache_creation_input_tokens")
        var w1h = 0.0, w5m = creation
        if let cc = u["cache_creation"] as? [String: Any] {
            w1h = (cc["ephemeral_1h_input_tokens"] as? NSNumber)?.doubleValue ?? 0
            w5m = (cc["ephemeral_5m_input_tokens"] as? NSNumber)?.doubleValue ?? max(0, creation - w1h)
        }
        return Tokens(input: n("input_tokens"), cacheRead: n("cache_read_input_tokens"), write5m: w5m, write1h: w1h, output: n("output_tokens"))
    }
}

// MARK: - Formatage

extension Fmt {
    static func dollars(_ v: Double) -> String {
        let f = NumberFormatter()
        f.locale = Fmt.locale
        f.numberStyle = .decimal
        f.minimumFractionDigits = v < 100 ? 2 : 0
        f.maximumFractionDigits = v < 100 ? 2 : 0
        let n = f.string(from: NSNumber(value: v)) ?? "0"
        return french ? "\(n)\(nbsp)$" : "$\(n)"
    }

    /// Montant à l'échelle d'une comparaison : les centimes seulement sous 10 $.
    static func roughDollars(_ v: Double) -> String { v >= 10 && v < 100 ? compactDollars(v) : dollars(v) }

    /// Montant court, sous un anneau : « 12 $ », « 1,2 k$ ».
    static func compactDollars(_ v: Double) -> String {
        if v >= 1000 { return french ? short(v / 1000) + "\(nbsp)k$" : "$\(short(v / 1000))k" }
        return french ? "\(Int(v.rounded()))\(nbsp)$" : "$\(Int(v.rounded()))"
    }

    /// Nombre de tokens court : « 850 », « 199 k », « 1,2 M ».
    static func tokens(_ n: Int) -> String {
        let v = Double(n)
        if v >= 1_000_000 { return short(v / 1_000_000) + "\(nbsp)M" }
        if v >= 1000 { return "\(Int((v / 1000).rounded()))\(nbsp)k" }
        return "\(n)"
    }

    private static func short(_ v: Double) -> String {
        let f = NumberFormatter()
        f.locale = Fmt.locale
        f.maximumFractionDigits = v < 10 ? 1 : 0
        return f.string(from: NSNumber(value: v)) ?? "0"
    }
}

// MARK: - Codex

/// Additionne le coût des tokens Codex depuis `since`, à partir des événements `token_count`
/// (compteurs cumulés par session : on prend l'écart entre deux événements, au tarif du modèle en cours).
final class CodexCostScanner {
    static let shared = CodexCostScanner()
    private let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions")

    struct Delta {
        var date: Date; var model: String
        var tokens: Tokens
        /// Taille de la conversation après cette réponse, et sa limite, notées par Codex.
        var context: Double?, limit: Double?
        /// Compteurs cumulés à cet instant : deux fils qui les partagent portent la même réponse.
        var total: Total
    }
    struct Total: Hashable { var input, cached, written, output: Double }
    /// Un fil lu jusqu'à `offset` : la suite se lit seule.
    private struct Thread {
        var offset: UInt64 = 0
        var model = "inconnu"
        var folder: String?
        var id: String?
        /// Fil principal d'un sous-agent : sa consommation compte là.
        var root: String?
        var origin: String?
        var last: Total?
        /// Né d'un autre fil (reprise, sous-agent, relecture) : son journal peut recopier celui du parent.
        var child = false
        var deltas: [Delta] = []
    }
    private var cache: [String: Thread] = [:]
    private var recent = Set<String>()
    /// Quotas notés dans les journaux, pas encore remis à l'historique.
    private var limits: [QuotaReading] = []
    private let lock = NSLock()

    /// Quotas que Codex a notés depuis le dernier appel, dans les journaux touchés depuis `since`.
    func newLimits(since: Date) -> [QuotaReading] {
        lock.lock(); defer { lock.unlock() }
        load(since)
        defer { limits = [] }
        return limits
    }

    /// Les mêmes, dans tous les journaux des derniers mois : lu une seule fois, pour commencer l'historique.
    static func pastLimits(days: Double) -> [QuotaReading] {
        let root = shared.root, oldest = Date().addingTimeInterval(-days * 86400), iso = isoDates()
        var out: [QuotaReading] = []
        guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { return [] }
        for case let url as URL in en where url.pathExtension == "jsonl" {
            guard let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, mod >= oldest else { continue }
            JSONLines.read(url) { line in
                guard line.contains("\"token_count\""), line.contains("\"rate_limits\":{"), let obj = line.object, let p = obj["payload"] as? [String: Any],
                      let ts = (obj["timestamp"] as? String).flatMap({ iso.date(from: $0) }) else { return }
                out += quota(p, ts)
            }
        }
        return out
    }

    private static func isoDates() -> ISO8601DateFormatter {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return iso
    }

    /// Seules les limites de Codex lui-même, pas celles d'un autre produit du compte.
    private static func quota(_ payload: [String: Any], _ date: Date) -> [QuotaReading] {
        guard let r = payload["rate_limits"] as? [String: Any], (r["limit_id"] as? String ?? "codex") == "codex" else { return [] }
        return [r["primary"], r["secondary"]].compactMap { w in
            guard let w = w as? [String: Any], let p = (w["used_percent"] as? NSNumber)?.doubleValue, let m = (w["window_minutes"] as? NSNumber)?.doubleValue,
                  let end = (w["resets_at"] as? NSNumber)?.doubleValue, m > 0 else { return nil }
            let reset = Date(timeIntervalSince1970: end)
            return QuotaReading(track: QuotaTrack(service: .codex), start: reset.addingTimeInterval(-m * 60), reset: reset, date: date, percent: p)
        }
    }

    /// Lit ce que les journaux ont de neuf.
    private func load(_ horizon: Date) {
        let fm = FileManager.default
        var seen = Set<String>(), kept = Set<String>()
        if let en = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) {
            for case let url as URL in en where url.pathExtension == "jsonl" {
                let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                guard let mod = v?.contentModificationDate, let size = v?.fileSize else { continue }
                if mod >= Activity.deep { kept.insert(url.path) }
                guard mod >= horizon else { continue }
                seen.insert(url.path)
                var t = cache[url.path] ?? Thread()
                if t.offset == UInt64(size) { continue }
                if t.offset > UInt64(size) { t = Thread() }
                parse(url, &t)
                cache[url.path] = t
            }
        }
        cache = cache.filter { seen.contains($0.key) || kept.contains($0.key) }
        recent = seen
    }

    func estimate(since: Date, activity: inout Activity) -> CostEstimate {
        lock.lock(); defer { lock.unlock() }
        load(min(since, activity.start))
        var total = 0.0
        var unpriced = Set<String>()
        var price = PriceLookup()
        // Les fils d'origine d'abord, puis leurs enfants par âge (le nom du fichier commence par sa date) :
        // une réponse recopiée ne compte que dans le premier.
        var counted = Set<Total>()
        for (path, entry) in cache.filter({ recent.contains($0.key) }).sorted(by: { ($0.value.child ? 1 : 0, $0.key) < ($1.value.child ? 1 : 0, $1.key) }) {
            defer { for d in entry.deltas { counted.insert(d.total) } }
            let own = entry.id ?? (path as NSString).lastPathComponent, session = "codex:" + (entry.root ?? own)
            for d in entry.deltas where !(entry.child && counted.contains(d.total)) {
                let p = price(d.model)
                activity.add(.codex, session: session, date: d.date, model: d.model, price: p, aside: entry.root != nil,
                             context: d.context, limit: d.limit, d.tokens)
                guard d.date >= since else { continue }
                if let p { total += d.tokens.dollars(p) } else { unpriced.insert(d.model) }
            }
            // Un sous-agent ne nomme sa session que si le journal de celle-ci n'a pas été lu.
            if entry.root == nil || activity.sessions[session]?.folder == nil {
                activity.describe(session, folder: entry.folder, title: nil, origin: entry.root == nil ? entry.origin : nil)
            }
        }
        return CostEstimate(dollars: total, since: since, unpriced: unpriced)
    }

    private func parse(_ url: URL, _ t: inout Thread) {
        let iso = Self.isoDates()
        t.offset = JSONLines.read(url, from: t.offset) { line in
            let isCount = line.contains("\"token_count\"")
            let isTurn = !isCount && line.contains("\"turn_context\"")
            let isMeta = !isCount && !isTurn && t.last == nil && line.contains("\"session_meta\"")
            guard isTurn || isCount || isMeta, let obj = line.object,
                  let payload = obj["payload"] as? [String: Any] else { return }
            if isMeta {
                if ["forked_from_id", "parent_thread_id"].contains(where: { payload[$0] is String }) { t.child = true }
                if t.id == nil {
                    t.id = payload["id"] as? String
                    t.origin = payload["source"] as? String
                    if payload["parent_thread_id"] is String {
                        // `session_id` est le fil principal, `parent_thread_id` celui qui l'a lancé, parfois lui-même un sous-agent.
                        t.root = [payload["session_id"], payload["parent_thread_id"]].lazy.compactMap { $0 as? String }.first { $0 != t.id }
                    }
                }
                return
            }
            if isTurn {
                if let m = payload["model"] as? String { t.model = m }
                if t.folder == nil { t.folder = payload["cwd"] as? String }
                return
            }
            guard let ts = (obj["timestamp"] as? String).flatMap({ iso.date(from: $0) }) else { return }
            limits += Self.quota(payload, ts)
            guard let info = payload["info"] as? [String: Any],
                  let sum = info["total_token_usage"] as? [String: Any] else { return }
            // cached et written sont inclus dans input ; reasoning est inclus dans output
            func read(_ d: [String: Any]) -> Total {
                func n(_ k: String) -> Double { (d[k] as? NSNumber)?.doubleValue ?? 0 }
                return Total(input: n("input_tokens"), cached: n("cached_input_tokens"), written: n("cache_write_input_tokens"), output: n("output_tokens"))
            }
            let cur = read(sum)
            var d = cur
            if let p = t.last, cur.input >= p.input, cur.output >= p.output {
                d = Total(input: cur.input - p.input, cached: max(0, cur.cached - p.cached), written: max(0, cur.written - p.written), output: cur.output - p.output)
            } else if t.last == nil, let one = info["last_token_usage"] as? [String: Any] {
                // Premier compteur d'un fil repris : il part du total de son parent, seule la dernière réponse est à lui.
                d = read(one)
            }
            t.last = cur
            if d.input + d.output > 0 {
                let tokens = Tokens(input: max(0, d.input - d.cached - d.written), cacheRead: d.cached, write5m: d.written, output: d.output)
                let last = (info["last_token_usage"] as? [String: Any])?["total_tokens"] as? NSNumber
                t.deltas.append(Delta(date: ts, model: t.model, tokens: tokens, context: last?.doubleValue,
                                      limit: (info["model_context_window"] as? NSNumber)?.doubleValue, total: cur))
            }
        }
    }
}

// MARK: - Cursor

/// Additionne le coût des réponses Cursor qui notent leurs tokens dans les transcriptions de
/// ~/.cursor/projects/*/agent-transcripts. Toutes ne le font pas : une réponse sans compteur
/// ni date n'est pas comptée. Une réponse diffusée en plusieurs blocs est regroupée par identifiant.
final class CursorCostScanner {
    static let shared = CursorCostScanner()
    /// `CADRAN_CURSOR_PROJECTS` remplace le dossier (tests).
    private let root = ProcessInfo.processInfo.environment["CADRAN_CURSOR_PROJECTS"].map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cursor/projects")

    struct Reply {
        var date: Date; var model: String; var input, output, cacheRead, cacheWrite: Double
        var tokens: Tokens { Tokens(input: input, cacheRead: cacheRead, write5m: cacheWrite, output: output) }
    }
    private var cache: [String: (size: Int, replies: [String: Reply])] = [:]
    private let lock = NSLock()

    func estimate(since: Date, activity: inout Activity) -> CostEstimate {
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        let horizon = min(since, activity.start)
        var seen = Set<String>(), kept = Set<String>()
        let projects = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for project in projects {
            let transcripts = project.appendingPathComponent("agent-transcripts")
            guard let en = fm.enumerator(at: transcripts, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isSymbolicLinkKey],
                                         options: [.skipsHiddenFiles]) else { continue }
            for case let url as URL in en where url.pathExtension == "jsonl" {
                let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isSymbolicLinkKey])
                guard v?.isSymbolicLink != true, let mod = v?.contentModificationDate,
                      let size = v?.fileSize, size < 200_000_000 else { continue }
                if mod >= Activity.deep { kept.insert(url.path) }
                guard mod >= horizon else { continue }
                seen.insert(url.path)
                if cache[url.path]?.size == size { continue }
                cache[url.path] = (size, parse(url))
            }
        }
        cache = cache.filter { seen.contains($0.key) || kept.contains($0.key) }
        var total = 0.0
        var unpriced = Set<String>()
        var price = PriceLookup()
        for (path, entry) in cache where seen.contains(path) {
            let session = "cursor:" + ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            for (_, r) in entry.replies {
                let p = price(r.model)
                activity.add(.cursor, session: session, date: r.date, model: r.model, price: p, r.tokens)
                guard r.date >= since else { continue }
                if let p { total += r.tokens.dollars(p) } else { unpriced.insert(r.model.isEmpty ? tr("modèle inconnu") : r.model) }
            }
        }
        return CostEstimate(dollars: total, since: since, unpriced: unpriced)
    }

    private func parse(_ url: URL) -> [String: Reply] {
        var out: [String: Reply] = [:]
        var index = 0
        JSONLines.read(url, partial: true) { line in
            index += 1
            guard line.contains("\"usage\""), let obj = line.object,
                  obj["role"] as? String == "assistant",
                  let msg = obj["message"] as? [String: Any],
                  let usage = msg["usage"] as? [String: Any],
                  let date = Self.date(obj["timestamp"]) else { return }
            func n(_ k: String) -> Double { min((usage[k] as? NSNumber)?.doubleValue ?? 0, 1e12) }
            let model = (msg["model"] as? String) ?? ((msg["modelInfo"] as? [String: Any])?["modelId"] as? String) ?? ""
            let id = (usage["message_id"] as? String) ?? (msg["id"] as? String) ?? "\(url.lastPathComponent)#\(index)"
            let r = Reply(date: date, model: model, input: n("input_tokens"), output: n("output_tokens"),
                          cacheRead: n("cache_read_input_tokens"), cacheWrite: n("cache_creation_input_tokens"))
            guard r.input + r.output + r.cacheRead + r.cacheWrite > 0 else { return }
            if var old = out[id] {
                old.input = max(old.input, r.input); old.output = max(old.output, r.output)
                old.cacheRead = max(old.cacheRead, r.cacheRead); old.cacheWrite = max(old.cacheWrite, r.cacheWrite)
                if old.model.isEmpty { old.model = r.model }
                out[id] = old
            } else {
                out[id] = r
            }
        }
        return out
    }

    /// Date ISO (avec ou sans fuseau) ou horodatage en secondes ou millisecondes.
    private static func date(_ any: Any?) -> Date? {
        if let s = any as? String { return parseISO(s) ?? parseOffsetDate(s) }
        guard let n = (any as? NSNumber)?.doubleValue, n > 0 else { return nil }
        return Date(timeIntervalSince1970: n > 1e11 ? n / 1000 : n)
    }
}
