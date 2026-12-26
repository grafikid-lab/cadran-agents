import Foundation
import SQLite3

/// Additionne le coût des générations Antigravity (CLI `agy` et éditeur) depuis `since`.
///
/// Chaque conversation est une base SQLite de `~/.gemini/antigravity*/conversations`. Le format
/// est interne à Google (protobuf sans schéma publié) ; les champs lus ont été vérifiés contre
/// `agy -p --output-format json` :
/// - `gen_metadata.data` › 1 › 4 : 2 entrée hors cache, 3 sortie (réflexion comprise), 5 lu en cache ;
///   › 1 › 19 : nom du modèle ; › 4 : identifiant de l'exécution (le tour).
/// - `steps.metadata` › 1 › 1 : date (secondes) ; › 12 : identifiant de l'exécution.
/// Une génération est datée par la dernière étape de son exécution. Une génération interrompue
/// garde le bloc 1 › 4 sans compteur : elle ne coûte rien. Si plus de la moitié des générations
/// n'ont même plus ce bloc, le format a changé : pas d'estimation plutôt qu'un chiffre faux.
final class AntigravityCostScanner {
    static let shared = AntigravityCostScanner()

    struct Generation { var date: Date; var model: String; var tokens: Tokens }
    private var cache: [String: (size: Int, mod: Date, folder: String?, gens: [Generation], total: Int, unknown: Int)] = [:]
    private let lock = NSLock()

    private var roots: [URL] {
        let gemini = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini")
        return ["antigravity-cli/conversations", "antigravity/conversations"].map { gemini.appendingPathComponent($0) }
    }

    /// Format non reconnu : 0 $ avec un motif dans `unpriced`, que la bulle affiche comme tarif inconnu.
    func estimate(since: Date, activity: inout Activity) -> CostEstimate {
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        let horizon = min(since, activity.start)
        var seen = Set<String>(), kept = Set<String>()
        for root in roots {
            let files = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
            for url in files where url.pathExtension == "db" {
                let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                // La base écrit dans son journal WAL : sa date est la plus récente des deux.
                let wal = URL(fileURLWithPath: url.path + "-wal")
                let walMod = (try? wal.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                guard let mod = [v?.contentModificationDate, walMod].compactMap({ $0 }).max(),
                      let size = v?.fileSize else { continue }
                if mod >= Activity.deep { kept.insert(url.path) }
                guard mod >= horizon else { continue }
                seen.insert(url.path)
                if let c = cache[url.path], c.size == size, c.mod == mod { continue }
                let r = Self.read(url, fallback: mod)
                cache[url.path] = (size, mod, r.folder, r.gens, r.total, r.unknown)
            }
        }
        cache = cache.filter { seen.contains($0.key) || kept.contains($0.key) }
        let read = cache.filter { seen.contains($0.key) }
        let total = read.values.reduce(0) { $0 + $1.total }
        let unknown = read.values.reduce(0) { $0 + $1.unknown }
        if total > 0, unknown * 2 > total {
            return CostEstimate(dollars: 0, since: since, unpriced: [tr("format Antigravity non reconnu")])
        }
        var dollars = 0.0
        var unpriced = Set<String>()
        var price = PriceLookup()
        for (path, entry) in read {
            let session = "agy:" + ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            for g in entry.gens {
                let p = price(g.model)
                activity.add(.antigravity, session: session, date: g.date, model: g.model, price: p, g.tokens)
                guard g.date >= since else { continue }
                if let p { dollars += g.tokens.dollars(p) } else { unpriced.insert(g.model.isEmpty ? tr("modèle inconnu") : g.model) }
            }
            activity.describe(session, folder: entry.folder, title: nil, origin: path.contains("/antigravity-cli/") ? "cli" : "editor")
        }
        return CostEstimate(dollars: dollars, since: since, unpriced: unpriced)
    }

    /// Lecture seule. Le journal d'une conversation en cours n'est lu que par `mode=ro` ; sans journal, `immutable`
    /// évite que SQLite n'en crée un à côté de la base de l'outil.
    private static func read(_ url: URL, fallback: Date) -> (folder: String?, gens: [Generation], total: Int, unknown: Int) {
        var db: OpaquePointer?
        let wal = (try? FileManager.default.attributesOfItem(atPath: url.path + "-wal")[.size] as? Int) ?? 0
        let uri = "file:\(url.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? url.path)?" + (wal > 0 ? "mode=ro" : "immutable=1")
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            sqlite3_close(db); return (nil, [], 0, 0)
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 300)

        // Date de chaque exécution : sa dernière étape.
        var lastStep: [String: Date] = [:]
        rows(db, "select metadata from steps") { blob in
            let m = Proto(blob)
            guard let exec = m.string(12), let secs = m.message(1)?.varint(1), secs > 1_600_000_000 else { return }
            let d = Date(timeIntervalSince1970: Double(secs))
            if d > lastStep[exec] ?? .distantPast { lastStep[exec] = d }
        }

        // Dossier de la conversation, comme dans la liste des sessions.
        var project: String?
        rows(db, "select data from trajectory_metadata_blob limit 1") { blob in
            if let s = Proto(blob).message(1)?.string(1) ?? Proto(blob).string(7), let u = URL(string: s), u.isFileURL { project = u.path }
        }

        var out: [Generation] = []
        var total = 0, unknown = 0
        rows(db, "select data from gen_metadata") { blob in
            total += 1
            let m = Proto(blob)
            guard let inner = m.message(1), let usage = inner.message(4) else { unknown += 1; return }
            guard let input = usage.varint(2), let output = usage.varint(3) else { return }
            let cached = usage.varint(5) ?? 0
            guard input < 1_000_000_000, output < 1_000_000_000, cached < 1_000_000_000 else { return }
            let date = m.string(4).flatMap { lastStep[$0] } ?? fallback
            out.append(Generation(date: date, model: inner.string(19) ?? "",
                                  tokens: Tokens(input: Double(input), cacheRead: Double(cached), output: Double(output))))
        }
        return (project, out, total, unknown)
    }

    /// Une ligne à la fois : certaines bases pèsent des dizaines de mégaoctets.
    private static func rows(_ db: OpaquePointer?, _ sql: String, _ body: (Data) -> Void) {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            let n = Int(sqlite3_column_bytes(stmt, 0))
            if n > 0, let p = sqlite3_column_blob(stmt, 0) { body(Data(bytes: p, count: n)) }
        }
    }
}

/// Lecteur protobuf minimal : premier champ d'un numéro donné, sans schéma.
struct Proto {
    let data: Data
    init(_ d: Data) { data = d }

    private enum Value { case varint(UInt64), bytes(Data) }

    private func first(_ field: Int) -> Value? {
        var i = data.startIndex
        func varint() -> UInt64? {
            var r: UInt64 = 0, shift: UInt64 = 0
            while i < data.endIndex, shift < 64 {
                let b = data[i]; i += 1
                r |= UInt64(b & 0x7f) << shift
                if b < 0x80 { return r }
                shift += 7
            }
            return nil
        }
        while i < data.endIndex {
            guard let key = varint() else { return nil }
            let f = Int(key >> 3), type = key & 7
            switch type {
            case 0:
                guard let v = varint() else { return nil }
                if f == field { return .varint(v) }
            case 1: i += 8
            case 5: i += 4
            case 2:
                guard let n = varint(), n <= UInt64(data.endIndex - i) else { return nil }
                let end = i + Int(n)
                if f == field { return .bytes(data[i..<end]) }
                i = end
            default: return nil
            }
        }
        return nil
    }

    func varint(_ f: Int) -> UInt64? { if case .varint(let v)? = first(f) { return v }; return nil }
    func message(_ f: Int) -> Proto? { if case .bytes(let d)? = first(f) { return Proto(Data(d)) }; return nil }
    /// Début d'un texte de longueur quelconque ; `string` écarte les longs.
    func opening(_ f: Int) -> String? {
        guard case .bytes(let d)? = first(f) else { return nil }
        return String(decoding: d.prefix(1024), as: UTF8.self)
    }
    /// Fin d'un texte de longueur quelconque.
    func ending(_ f: Int) -> String? {
        guard case .bytes(let d)? = first(f) else { return nil }
        return String(decoding: d.suffix(1024), as: UTF8.self)
    }
    func string(_ f: Int) -> String? {
        guard case .bytes(let d)? = first(f), d.count < 512 else { return nil }
        return String(data: d, encoding: .utf8)
    }
}
