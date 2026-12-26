import Foundation

/// Un groupe de modèles Antigravity (« Gemini Models », « Claude and GPT models »)
/// qui partage une limite 5 h et une limite hebdomadaire.
struct AntigravityGroup: Equatable, Identifiable {
    var name: String
    var short: QuotaWindow?
    var long: QuotaWindow?
    var id: String { name }

    var worst: Double { max(short?.effectivePercent ?? 0, long?.effectivePercent ?? 0) }
}

/// Lit les quotas via la CLI Antigravity : `agy usage --json`.
/// Pas de jeton manipulé ici : la CLI s'authentifie elle-même.
enum AntigravityProvider {
    static func fetchGroups() async throws -> [AntigravityGroup] {
        guard let exe = Tools.find("agy")?.path else {
            throw ProviderError.message(tr("Commande agy introuvable : c'est elle qui donne les quotas d'Antigravity."))
        }
        let data = try await run(exe, ["usage", "--json"], timeout: 45)
        return try parse(data)
    }

    static func parse(_ data: Data) throws -> [AntigravityGroup] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ProviderError.message(tr("Réponse de agy illisible."))
        }
        guard (obj["status"] as? String) == "SUCCESS",
              let cmd = obj["command"] as? [String: Any],
              let d = cmd["data"] as? [String: Any],
              let groups = d["groups"] as? [[String: Any]] else {
            let why = (obj["response"] as? String).map { String($0.prefix(160)) } ?? tr("statut inattendu")
            throw ProviderError.message(tr("agy usage a échoué : \(why)"))
        }
        return groups.compactMap { g in
            guard let name = g["name"] as? String else { return nil }
            var out = AntigravityGroup(name: name)
            for b in g["buckets"] as? [[String: Any]] ?? [] {
                // Absent : quota inconnu d'agy, pas épuisé. Un quota à zéro est bien écrit « 0 » (journal de version d'agy).
                guard let f = (b["remaining_fraction"] as? NSNumber)?.doubleValue else { continue }
                let reset = (b["reset_time"] as? String).flatMap(parseISO)
                switch b["window"] as? String {
                case "5h": out.short = QuotaWindow(label: tr("5 h"), usedPercent: (1 - f) * 100, resetsAt: reset)
                case "weekly": out.long = QuotaWindow(label: tr("7 j"), usedPercent: (1 - f) * 100, resetsAt: reset)
                default: break
                }
            }
            return out
        }
    }

    /// Groupe affiché : celui choisi dans les réglages, sinon le plus entamé.
    static func usage(from groups: [AntigravityGroup], selected: String, measuredAt: Date) -> Usage {
        let g = groups.first { $0.name == selected } ?? groups.max { $0.worst < $1.worst }!
        var u = Usage(short: g.short, long: g.long, plan: shortName(g.name), measuredAt: measuredAt)
        // L'autre quota du forfait, celui qui a le plus de marge : sans lui, une réserve entière resterait invisible.
        if let other = groups.filter({ $0.name != g.name }).min(by: { $0.worst < $1.worst }) {
            u.reserve = [other.short, other.long].compactMap { $0 }.max { $0.effectivePercent < $1.effectivePercent }
            u.reserve?.label = shortName(other.name)
        }
        return u
    }

    static func shortName(_ group: String) -> String {
        switch group {
        case "Gemini Models": return "Gemini"
        case "Claude and GPT models": return tr("Claude et GPT")
        default: return group
        }
    }

    /// Lance `exe` et rend sa sortie standard. La sortie va dans un fichier temporaire et la fin
    /// est signalée par `terminationHandler` : `waitUntilExit` sur un fil GCD peut ne jamais rendre
    /// la main (vu le 19 déc. 2026 : agy bloqué 12 h, quotas figés). Le délai conclut toujours.
    static func run(_ exe: String, _ args: [String], timeout: TimeInterval, label: String = "agy usage") async throws -> Data {
        try await runStatus(exe, args, timeout: timeout, label: label).out
    }

    /// Avec le code de sortie : une réponse vide ne dit pas pourquoi elle l'est.
    static func runStatus(_ exe: String, _ args: [String], timeout: TimeInterval, label: String) async throws -> (out: Data, status: Int32) {
        try await withCheckedThrowingContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: exe)
            p.arguments = args
            var env = ProcessInfo.processInfo.environment
            env["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
            env["PATH"] = Tools.searchPath
            p.environment = env
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("cadranagents-\(UUID().uuidString).out")
            guard FileManager.default.createFile(atPath: url.path, contents: nil),
                  let out = try? FileHandle(forWritingTo: url) else {
                cont.resume(throwing: ProviderError.message(tr("\(label) : fichier temporaire impossible.")))
                return
            }
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            p.standardInput = FileHandle.nullDevice
            let lock = NSLock()
            var done = false
            func finish(_ r: Result<(out: Data, status: Int32), Error>) {
                lock.lock()
                let first = !done
                done = true
                lock.unlock()
                guard first else { return }
                try? out.close()
                try? FileManager.default.removeItem(at: url)
                cont.resume(with: r)
            }
            p.terminationHandler = { p in
                let data = (try? Data(contentsOf: url)) ?? Data()
                finish(.success((data, p.terminationStatus)))
            }
            do { try p.run() } catch { finish(.failure(error)); return }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if p.isRunning { p.terminate() }
                finish(.failure(ProviderError.message(tr("\(label) n'a pas répondu en \(Int(timeout)) s."))))
            }
        }
    }
}
