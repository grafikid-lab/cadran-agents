import AppKit
import Combine
import Foundation
import SQLite3

/// Agent d'une session : les services à forfait, plus des agents sans anneau (opencode, Hermes).
enum SessionAgent: String, Sendable {
    case codex, claude, antigravity, copilot, vibe, opencode, hermes

    var name: String {
        switch self {
        case .opencode: return "opencode"
        case .hermes: return "Hermes"
        default: return ProviderID(rawValue: rawValue)?.name ?? rawValue
        }
    }
}

/// Une session d'agent ouverte sur ce Mac.
struct AgentSession: Identifiable, Equatable, Sendable {
    enum Phase: Int, Comparable, Sendable {
        /// A fini son tour depuis peu, ou attend une réponse ou une permission.
        case waiting = 0
        case working = 1
        /// Ouverte, rien de récent.
        case idle = 2
        static func < (a: Phase, b: Phase) -> Bool { a.rawValue < b.rawValue }
    }

    let id: String
    let tool: SessionAgent
    var name: String
    let folder: String?
    var phase: Phase
    /// Dernier changement d'état.
    let since: Date
    /// Logiciel où tourne la session.
    var host: SessionHost
    /// Effet d'un clic.
    var action: SessionAction
    /// Ce que la session attend quand l'outil le dit : « permission », « question », « dialogue » ou « réponse ».
    var asks: String? = nil
    /// Question écrite en fin de réponse, et non posée par l'outil : le tour est fini, on peut donc l'ignorer.
    var wroteQuestion = false
    /// Tâche de fond : un `claude -p` lancé par un script, sans conversation à rouvrir.
    /// Jamais « t'attend » : elle s'arrête d'elle-même quand le script a sa réponse.
    var background = false
    /// Session qui a lancé la tâche de fond : elle en prend le logiciel et le clic.
    var launchedBy: String? = nil

    var seenKey: String { "\(id)@\(Int(since.timeIntervalSince1970))" }
    /// Tour fini, pas encore lu : peut être marquée vue. Une session bloquée (`asks`) attend une réponse, pas une lecture.
    var unread: Bool { phase == .waiting && asks == nil }
    /// Arrêtée tant que tu n'as pas répondu (permission, question).
    var blocked: Bool { phase == .waiting && asks != nil }
    /// S'éteint d'un clic sur sa pastille : tour à lire, ou question écrite qu'on choisit d'ignorer.
    var dismissable: Bool { unread || (blocked && wroteQuestion) }
    /// Bloquée sur une autorisation à donner ; sinon (question, dialogue, réponse), c'est une réponse à écrire ou à choisir.
    var asksPermission: Bool { blocked && asks == tr("permission") }
    /// Ordre de la liste : bloquées, à lire, en travail, inactives ; la plus récente d'abord.
    static func listOrder(_ a: AgentSession, _ b: AgentSession) -> Bool {
        func rank(_ x: AgentSession) -> Int { x.blocked ? 0 : x.phase.rawValue + 1 }
        return (rank(a), -a.since.timeIntervalSince1970) < (rank(b), -b.since.timeIntervalSince1970)
    }
    var canOpen: Bool { action != .none }
}

/// Dernier événement de tour d'un journal qui ne fait que s'allonger, lu par la fin.
/// Un tour long peut écrire plusieurs Mo sans nouvel événement : la lecture remonte jusqu'à lui, et
/// le résultat est gardé tant que le fichier n'a pas changé (ensuite, seule la suite est lue).
enum TurnLog {
    typealias Event = (String?, Date?)
    private struct Known { var size: UInt64; var modified: Date?; var event: Event }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: [String: Known] = [:]
    static let chunk: UInt64 = 256 * 1024
    /// Au-delà, l'état est inconnu plutôt que de relire un journal entier.
    static let limit: UInt64 = 16 * 1024 * 1024

    static func last(_ path: String, _ parse: (Substring) -> Event?) -> Event {
        guard let h = FileHandle(forReadingAtPath: path) else { return (nil, nil) }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        let old = lock.withLock { known[path] }
        if let old, old.size == size, old.modified == modified { return old.event }
        // Le fichier a grandi : rien de neuf avant l'ancienne fin, moins une ligne peut-être coupée.
        let grown = old.flatMap { $0.size < size && $0.event.0 != nil ? $0 : nil }
        let floor = max(grown.map { $0.size > chunk ? $0.size - chunk : 0 } ?? 0, size > limit ? size - limit : 0)
        var end = size, tail = Data(), event: Event?
        while event == nil, end > floor {
            let start = max(floor, end > chunk ? end - chunk : 0)
            guard (try? h.seek(toOffset: start)) != nil, let data = try? h.read(upToCount: Int(end - start)) else { break }
            var block = data + tail
            // Première ligne coupée : gardée pour le bloc d'avant.
            if start > 0, let nl = block.firstIndex(of: 10) {
                tail = Data(block[block.startIndex...nl])
                block = Data(block[block.index(after: nl)...])
            } else if start > 0 {
                tail = block; block = Data()
            }
            for line in String(decoding: block, as: UTF8.self).split(separator: "\n").reversed() {
                if let e = parse(line) { event = e; break }
            }
            end = start
        }
        let found = event ?? grown?.event ?? (nil, nil)
        lock.withLock {
            if known.count > 500 { known.removeAll() }
            known[path] = Known(size: size, modified: modified, event: found)
        }
        return found
    }
}

/// Question écrite en fin de réponse : l'agent a fini son tour, mais attend une réponse.
/// Seule la fin de la dernière ligne compte ; le texte n'est ni gardé ni montré.
enum WrittenQuestion {
    static func ends(_ text: String) -> Bool {
        guard let line = text.suffix(2000).split(whereSeparator: \.isNewline).last(where: { !$0.allSatisfy(\.isWhitespace) }) else { return false }
        // Gras, code, guillemet ou parenthèse peuvent fermer après le point d'interrogation.
        let end = line.last { !$0.isWhitespace && !"*_`~\"'»”’)]".contains($0) }
        return end.map { "?？؟".contains($0) } ?? false
    }

    /// Ligne d'un journal Claude Code : « question » ou « answer » pour le dernier texte de l'agent, autre chose si
    /// un message ou un outil l'a suivi. Réflexion, sous-agents et lignes de service ne comptent pas.
    static func claude(_ line: Substring) -> TurnLog.Event? {
        guard line.contains("\"assistant\"") || line.contains("\"user\""),
              let d = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let type = d["type"] as? String, type == "assistant" || type == "user",
              d["isSidechain"] as? Bool != true, d["isMeta"] as? Bool != true else { return nil }
        guard type == "assistant" else { return ("user", nil) }
        let blocks = (d["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
        if blocks.contains(where: { $0["type"] as? String == "tool_use" }) { return ("tool", nil) }
        guard let text = blocks.last(where: { $0["type"] as? String == "text" })?["text"] as? String,
              !text.allSatisfy(\.isWhitespace) else { return nil }
        return (ends(text) ? "question" : "answer", nil)
    }
}

/// Lit, sans rien modifier, les fichiers que Claude Code, Codex et Antigravity tiennent sur ce Mac,
/// puis demande à herdr l'état exact des sessions qu'il héberge.
/// Formats internes non documentés : un format qui change donne une liste vide pour cet outil,
/// jamais un état inventé.
enum SessionScanner {
    /// Un tour fini depuis moins longtemps que ça compte comme « t'attend ».
    static let waitingWindow: TimeInterval = 12 * 3600
    /// Lecture : fils sans activité depuis plus longtemps que ça ignorés (le plus long choix du
    /// réglage). La fenêtre choisie par l'utilisateur s'applique ensuite dans SessionStore.
    static let listWindow: TimeInterval = 72 * 3600
    /// Maximum choisi dans les réglages : la lecture va au moins jusque-là.
    static var maxShown: Int { UserDefaults.standard.integer(forKey: "sessionMax") }
    /// Identifiants épinglés d'un outil (« codex:<id> ») : lus même passé `listWindow`. Validés, ils entrent dans une requête.
    private static func pinned(_ tool: String) -> [String] {
        (UserDefaults.standard.stringArray(forKey: "pinnedSessions") ?? [])
            .filter { $0.hasPrefix(tool + ":") }.map { String($0.dropFirst(tool.count + 1)) }
            .filter { $0.range(of: #"^[A-Za-z0-9_-]{1,250}$"#, options: .regularExpression) != nil }
    }
    private static func columns(_ db: String, _ table: String) -> Set<String> {
        Set(query(db, "select name from pragma_table_info('\(table)')", columns: 1).map { $0[0] })
    }

    /// Plusieurs terminaux dans le même dossier : lequel tient cette session, on ne sait pas. L'app s'ouvre, sans
    /// choisir un onglet au hasard.
    private static func vague(_ a: SessionAction) -> SessionAction {
        if case .terminalTab(let app, _, _) = a { return .activate(app) }
        return a
    }

    /// Contexte d'un passage : processus, règles et herdr lus une seule fois.
    struct Context {
        let procs: ProcTable
        let resolver: HostResolver
        let herdrExe: String?
        let herdr: [HerdrAgent]
        var airLocal: [Int32: [AirLocal]] = [:]

        init() {
            procs = ProcTable.read()
            resolver = HostResolver(procs: procs, rules: HostRule.load())
            herdrExe = Herdr.exe(procs)
            herdr = herdrExe.map(Herdr.agents) ?? []
        }

        /// Logiciel d'un agent ; `terminal` par défaut.
        mutating func host(pid: Int32, folder: String?, session: String, name: String) -> (SessionHost, SessionAction, AirLocal?) {
            guard let f = resolver.resolve(pid: pid, folder: folder, session: session, name: name) else { return (.terminal, .none, nil) }
            guard let air = f.airHost else { return (f.host, f.action, nil) }
            if airLocal[air] == nil {
                airLocal[air] = Air.local(hostExe: procs.exe(air), args: procs.procs[air]?.args ?? [])
            }
            let local = airLocal[air]?.first { $0.childPid == pid }
            if case .air(let ide, let project) = f.action {
                // Le projet de la session Air, plutôt que son dossier de travail.
                return (f.host, .air(ide: ide, project: local?.project ?? project), local)
            }
            return (f.host, f.action, local)
        }
    }

    static func scan(now: Date = Date()) -> [AgentSession] {
        var ctx = Context()
        var out: [AgentSession] = []
        out += claude(now, &ctx)
        out += codex(now, &ctx)
        out += antigravity(now, &ctx)
        out += vibe(now, &ctx)
        out += copilot(now, &ctx)
        out += opencode(now, &ctx)
        out += hermes(now, &ctx)
        out = out.filter { $0.host != .ownApp }.map { enrich($0, ctx) }
        // La même session reprise dans deux terminaux : une ligne, la plus récente.
        out = Dictionary(out.map { ($0.id, $0) }, uniquingKeysWith: { $0.since >= $1.since ? $0 : $1 }).map(\.value)
        // Une tâche de fond s'ouvre comme la session qui l'a lancée (conversation, volet herdr, projet Air).
        let byID = Dictionary(out.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        out = out.map { x in
            guard let p = x.launchedBy.flatMap({ byID[$0] }) else { return x }
            var x = x
            x.host = p.host
            x.action = p.action
            return x
        }
        // À égalité, l'identifiant : le même ordre d'une lecture à l'autre.
        return out.sorted { ($0.phase, -$0.since.timeIntervalSince1970, $0.id) < ($1.phase, -$1.since.timeIntervalSince1970, $1.id) }
    }

    /// État exact et volet précis venus de herdr, quand il connaît la session.
    private static func enrich(_ x: AgentSession, _ ctx: Context) -> AgentSession {
        var x = x
        let sid = String(x.id.split(separator: ":", maxSplits: 1).last ?? "")
        guard [.claude, .codex, .antigravity].contains(x.tool), !x.background else { return x }   // les seuls agents que herdr nomme
        let toolName = x.tool == .antigravity ? "agy" : (x.tool == .claude ? "claude" : "codex")
        // Codex partage un service de fond entre ses fenêtres : herdr peut s'attribuer le fil d'un
        // Codex lancé ailleurs. Pour Codex, l'identifiant ne suffit pas, le dossier doit concorder.
        let byID = ctx.herdr.first { $0.session == sid && (x.tool != .codex || $0.cwd == x.folder) }
        let byPlace = x.host.id == "herdr"
            ? ctx.herdr.first { $0.agent == toolName && $0.cwd == x.folder && ($0.session == nil || x.tool == .codex) }
            : nil
        if let h = byID ?? byPlace,
           let exe = ctx.herdrExe {
            x.host = SessionHost(id: "herdr", label: "herdr")
            x.action = .herdr(exe: exe, pane: h.pane, terminal: ctx.resolver.herdrTerminal, attached: ctx.resolver.herdrAttached)
            herdrState(h.status, &x)
        }
        return x
    }

    /// Claude Code dit lui-même qu'il est bloqué, et sur quoi : plus précis que herdr. Une question écrite reste une
    /// question, volet regardé ou non ; seuls un nouveau tour ou une permission la remplacent.
    static func herdrState(_ status: String, _ x: inout AgentSession) {
        guard x.asks == nil || (x.wroteQuestion && ["working", "blocked"].contains(status)),
              let (phase, asks) = herdrPhase(status) else { return }
        x.phase = phase; x.asks = asks; x.wroteQuestion = false
    }

    static func herdrPhase(_ s: String) -> (AgentSession.Phase, String?)? {
        switch s {
        case "working": return (.working, nil)
        case "blocked": return (.waiting, tr("permission"))
        case "done": return (.waiting, nil)
        case "idle": return (.idle, nil)
        default: return nil
        }
    }

    private static var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    /// Diagnostic : effet d'un clic, en clair.
    static func describe(_ a: SessionAction) -> String {
        switch a {
        case .none: return "pas d'ouverture"
        case .url(let u): return "lien \(u.scheme ?? "")://"
        case .activate(let app): return "app \(app.deletingPathExtension().lastPathComponent)"
        case .openFolder(let app, _): return "dossier dans \(app.deletingPathExtension().lastPathComponent)"
        case .editorConversation(let app, _, let link):
            return "conversation dans \(app.deletingPathExtension().lastPathComponent) (\(link.host ?? ""))"
        case .terminalTab(_, _, let tty): return "onglet \(tty)"
        case .ghosttyTerminal(_, let folder): return "terminal Ghostty de \(folderName(folder) ?? folder)"
        case .herdr(_, let pane, let t, let attached):
            return "volet herdr \(pane)" + (attached ? "" : " (rouvre herdr dans \(t?.deletingPathExtension().lastPathComponent ?? "Terminal"))")
        case .air(let ide, _): return "projet dans \(ide?.deletingPathExtension().lastPathComponent ?? "?")"
        case .herdrApp(_, _, let t): return t.map { "agent \($0) dans l'app Herdr" } ?? "app Herdr"
        case .service(let id): return "app \(id.name)"
        }
    }

    // MARK: Claude Code

    /// Motif d'attente de Claude Code, en un mot (valeurs de `waitingFor` : https://code.claude.com/docs/en/agent-view).
    static func claudeAsks(_ waitingFor: String?) -> String {
        switch waitingFor {
        case "permission prompt", "sandbox request", "worker request": return tr("permission")
        case "input needed": return tr("question")
        case "dialog open": return tr("dialogue")
        default: return tr("réponse")
        }
    }

    /// `~/.claude/sessions/<pid>.json` : une fiche par session interactive, tenue par Claude Code
    /// (CLI, app Claude, PhpStorm), avec nom, dossier et état `busy`, `idle` ou `waiting`
    /// (bloquée, avec le motif dans `waitingFor`).
    private static func claude(_ now: Date, _ ctx: inout Context) -> [AgentSession] {
        let dir = home.appendingPathComponent(".claude/sessions")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        var out: [AgentSession] = []
        var pidOf: [String: Int32] = [:]   // id de session -> processus claude
        for url in files where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url), data.count < 64_000,
                  let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let pid = d["pid"] as? Int, let sid = d["sessionId"] as? String,
                  (d["kind"] as? String ?? "interactive") == "interactive",
                  isAlive(pid, since: ms(d["startedAt"])) else { continue }
            let status = d["status"] as? String ?? ""
            let task = ctx.resolver.backgroundTask(Int32(pid))
            let started = ms(d["startedAt"]) ?? now
            let changed = ms(d["statusUpdatedAt"]) ?? ms(d["updatedAt"]) ?? started
            let phase: AgentSession.Phase
            var asks: String?, wrote = false
            switch status {
            case "busy": phase = .working
            case "waiting":
                // Une tâche de fond n'attend jamais l'utilisateur : son tour est encore en cours.
                phase = task == nil ? .waiting : .working
                if task == nil { asks = claudeAsks(d["waitingFor"] as? String) }
            case "idle":
                // Une session ouverte sans aucun tour garde la date de son ouverture.
                let ranATurn = changed.timeIntervalSince(started) > 5
                phase = ranATurn && now.timeIntervalSince(changed) < waitingWindow && task == nil ? .waiting : .idle
                wrote = phase == .waiting && claudeLog(sid).map { TurnLog.last($0, WrittenQuestion.claude).0 == "question" } ?? false
                if wrote { asks = tr("question") }
            // État inconnu (autre version de Claude Code) : la session reste listée, sans état inventé.
            default: phase = .idle
            }
            let cwd = d["cwd"] as? String
            let given = (d["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let name = (d["nameSource"] as? String == "user" ? given : nil) ?? task?.label ?? given ?? folderName(cwd) ?? tr("Session")
            let host: SessionHost
            let action: SessionAction
            if (d["entrypoint"] as? String) == "claude-desktop" {
                host = .claudeApp
                if let h = d["hostSessionId"] as? String, h.range(of: #"^local_[A-Za-z0-9-]{1,64}$"#, options: .regularExpression) != nil,
                   let u = URL(string: "claude://code/continue?session=\(h)") {
                    action = .url(u)
                } else {
                    action = .none
                }
            } else if let editor = ctx.resolver.vsCodeEditor(of: Int32(pid)),
                      (d["entrypoint"] as? String) == "claude-vscode" || !ctx.resolver.launchedByShell(Int32(pid)),
                      sid.range(of: #"^[A-Za-z0-9-]{1,64}$"#, options: .regularExpression) != nil,
                      let link = HostResolver.extensionLink(editor, "anthropic.claude-code/open?session=\(sid)") {
                // Extension Claude Code de VS Code, Cursor… : la fenêtre du dossier, puis la conversation
                // (lien documenté : https://code.claude.com/docs/en/vs-code-settings).
                host = HostResolver.extensionHost(editor)
                action = .editorConversation(app: editor, folder: cwd, link: link)
            } else {
                (host, action, _) = ctx.host(pid: Int32(pid), folder: cwd, session: sid, name: name)
            }
            out.append(AgentSession(id: "claude:\(sid)", tool: .claude, name: name, folder: cwd,
                                    phase: phase, since: changed, host: host, action: action,
                                    asks: asks, wroteQuestion: wrote, background: task != nil))
            pidOf["claude:\(sid)"] = Int32(pid)
        }
        // Session Claude listée la plus proche parmi les parents d'une tâche de fond.
        let byPid = Dictionary(out.filter { !$0.background }.compactMap { x in pidOf[x.id].map { ($0, x.id) } },
                               uniquingKeysWith: { a, _ in a })
        for i in out.indices where out[i].background {
            guard let pid = pidOf[out[i].id] else { continue }
            out[i].launchedBy = ctx.procs.chain(pid).dropFirst().lazy.compactMap { byPid[$0] }.first
        }
        return out
    }

    /// Journal d'une session, `~/.claude/projects/<dossier>/<id>.jsonl`. Le dossier est celui du départ, même si la
    /// session en a changé depuis : on le cherche, et sa place est gardée.
    private static func claudeLog(_ sid: String) -> String? {
        let fm = FileManager.default
        if let p = infoLock.withLock({ claudeLogs[sid] }), fm.fileExists(atPath: p) { return p }
        guard sid.range(of: #"^[A-Za-z0-9-]{1,64}$"#, options: .regularExpression) != nil else { return nil }
        let root = home.appendingPathComponent(".claude/projects").path
        func date(_ p: String) -> Date { (try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date ?? .distantPast }
        let found = ((try? fm.contentsOfDirectory(atPath: root)) ?? []).map { "\(root)/\($0)/\(sid).jsonl" }
            .filter(fm.fileExists(atPath:)).max { date($0) < date($1) }
        infoLock.withLock { claudeLogs[sid] = found }
        return found
    }
    nonisolated(unsafe) private static var claudeLogs: [String: String] = [:]

    // MARK: Codex

    /// Fils récents de `~/.codex/state_5.sqlite` (app ChatGPT, CLI, éditeurs), hors `codex exec`
    /// et sous-agents ; l'état vient du dernier événement de tour du journal du fil.
    private static func codex(_ now: Date, _ ctx: inout Context) -> [AgentSession] {
        let db = home.appendingPathComponent(".codex/state_5.sqlite").path
        let since = Int(now.addingTimeInterval(-listWindow).timeIntervalSince1970)
        // Colonnes ajoutées au fil des versions de Codex : une absente ne vide pas la liste.
        let cols = columns(db, "threads")
        guard ["id", "rollout_path", "cwd", "source", "updated_at"].allSatisfy(cols.contains) else { return [] }
        let title = cols.contains("title") ? "title" : "''"
        let pins = pinned("codex").map { "'\($0)'" }.joined(separator: ",")
        let sql = """
            select id, rollout_path, cwd, \(cols.contains("name") ? "coalesce(nullif(name,''), \(title))" : title), source,
                   \(cols.contains("originator") ? "coalesce(originator,'')" : "''"), updated_at
            from threads where \(cols.contains("archived") ? "archived = 0 and" : "") (updated_at > \(since) or id in (\(pins)))
            order by id in (\(pins)) desc, updated_at desc limit \(max(60, maxShown))
            """
        // Codex interactifs en cours (ils ont un terminal), par dossier : leur logiciel hôte se lit
        // dans leurs parents. Les services de fond (app-server, exec-server) n'en ont pas.
        var codexByFolder: [String: [Int32]] = [:]
        // Extension Codex d'un éditeur : son service `codex app-server` tourne sous l'éditeur.
        let procs = ctx.procs, resolver = ctx.resolver
        let codexEditor = procs.pids(named: "codex")
            .filter { procs.procs[$0]?.args.contains(where: { $0.hasPrefix("app-server") }) ?? false }
            .lazy.compactMap { resolver.vsCodeEditor(of: $0) }.first
        for pid in ctx.procs.pids(named: "codex") {
            guard let p = ctx.procs.procs[pid], p.tty != nil,
                  !p.args.contains(where: { $0.hasPrefix("app-server") || ["exec", "exec-server", "mcp-server"].contains($0) }),
                  let cwd = ProcTable.cwd(pid) else { continue }
            codexByFolder[cwd, default: []].append(pid)
        }
        var out: [AgentSession] = []
        // Du plus récent au plus ancien : un Codex ouvert tient le dernier fil de son dossier (« /new » en ouvre un autre).
        let threads = query(db, sql, columns: 7).sorted { (Double($0[6]) ?? 0) > (Double($1[6]) ?? 0) }
        let several = codexByFolder.filter { $0.value.count > 1 }
        for r in threads {
            let source = r[4]
            guard source == "vscode" || source == "cli" else { continue }
            let (lastEvent, eventDate) = lastTurnEvent(r[1])
            let updated = Date(timeIntervalSince1970: Double(r[6]) ?? 0)
            let mod = (try? URL(fileURLWithPath: r[1]).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? updated
            let phase: AgentSession.Phase
            let when = eventDate ?? updated
            switch lastEvent {
            case "task_started":
                // Un tour lancé sans trace depuis 15 min : processus arrêté en route.
                phase = now.timeIntervalSince(mod) < 900 ? .working : .idle
            case "task_complete", "question":
                phase = now.timeIntervalSince(when) < waitingWindow ? .waiting : .idle
            default:
                phase = .idle
            }
            let wrote = phase == .waiting && lastEvent == "question"
            let title = r[3].split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            let name = title.isEmpty ? (folderName(r[2]) ?? "Fil Codex") : String(title.prefix(80))
            let originator = r[5].lowercased()
            var host: SessionHost
            var action: SessionAction = .none
            let inTerminal = originator.contains("tui") || source == "cli"
            // L'app Codex montre aussi les fils lancés en terminal : un fil dont le terminal est
            // fermé (plus aucun Codex pour lui dans son dossier) se rouvre dans l'app.
            let pid = inTerminal ? codexByFolder[r[2]]?.popLast() : nil
            if originator.contains("desktop") || (inTerminal && pid == nil) {
                host = .chatGPTApp
                action = URL(string: "codex://threads/\(r[0])").map(SessionAction.url) ?? .none
            } else if source == "vscode", !inTerminal, let editor = codexEditor,
                      r[0].range(of: #"^[A-Za-z0-9-]{1,64}$"#, options: .regularExpression) != nil,
                      let link = HostResolver.extensionLink(editor, "openai.chatgpt/local/\(r[0])") {
                // Extension Codex : la fenêtre du dossier, puis le fil. Route `/local/:conversationId`
                // lue dans le code de l'extension, non documentée : au pire, seule la fenêtre s'ouvre.
                host = HostResolver.extensionHost(editor)
                action = .editorConversation(app: editor, folder: r[2], link: link)
            } else {
                host = inTerminal ? .terminal : .editor
                if let pid = pid ?? codexByFolder[r[2]]?.last {
                    (host, action, _) = ctx.host(pid: pid, folder: r[2], session: r[0], name: name)
                    if several[r[2]] != nil { action = vague(action) }
                }
            }
            out.append(AgentSession(id: "codex:\(r[0])", tool: .codex, name: name,
                                    folder: r[2], phase: phase, since: when, host: host, action: action,
                                    asks: wrote ? tr("question") : nil, wroteQuestion: wrote))
        }
        return out
    }

    /// Dernier `task_started`, `task_complete` ou `turn_aborted` du journal ; « question » pour un tour fini sur une question écrite.
    private static func lastTurnEvent(_ path: String) -> (String?, Date?) {
        TurnLog.last(path) { line in
            guard line.contains("\"event_msg\""),
                  line.contains("task_started") || line.contains("task_complete") || line.contains("turn_aborted"),
                  let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let payload = obj["payload"] as? [String: Any], let type = payload["type"] as? String,
                  ["task_started", "task_complete", "turn_aborted"].contains(type) else { return nil }
            let asks = type == "task_complete" && (payload["last_agent_message"] as? String).map(WrittenQuestion.ends) ?? false
            return (asks ? "question" : type, (obj["timestamp"] as? String).flatMap(iso))
        }
    }

    // MARK: Antigravity

    /// Conversations de la CLI `agy` et de l'éditeur. Une conversation compte comme ouverte
    /// si un `agy` interactif tourne dans son dossier (CLI) ou si l'éditeur tourne.
    /// En travail si sa base a été écrite il y a moins d'une minute.
    private static func antigravity(_ now: Date, _ ctx: inout Context) -> [AgentSession] {
        let gemini = home.appendingPathComponent(".gemini")
        let agyPids = interactiveAgy(ctx.procs)
        let agyDirs = Set(agyPids.values)
        let pins = Set(pinned("agy"))
        let editorRunning = NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.lastPathComponent == "Antigravity.app" }
        var out: [AgentSession] = []
        for (sub, isEditor) in [("antigravity-cli/conversations", false), ("antigravity/conversations", true)] {
            if isEditor && !editorRunning { continue }
            if !isEditor && agyDirs.isEmpty { continue }
            let dir = gemini.appendingPathComponent(sub)
            let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            var latestPerFolder: [String: (URL, Date)] = [:]
            for url in files where url.pathExtension == "db" {
                let mod = lastWrite(url)
                guard now.timeIntervalSince(mod) < listWindow || pins.contains(url.deletingPathExtension().lastPathComponent) else { continue }
                let info = conversationInfo(url, mod)
                let folder = info.folder ?? ""
                if !isEditor && !agyDirs.contains(folder) { continue }
                // Une seule conversation par session agy : la plus récente de ce dossier.
                let key = isEditor ? url.path : folder
                if let cur = latestPerFolder[key], cur.1 >= mod { continue }
                latestPerFolder[key] = (url, mod)
            }
            for (_, (url, mod)) in latestPerFolder {
                let info = conversationInfo(url, mod)
                let age = now.timeIntervalSince(mod)
                let phase: AgentSession.Phase = age < 60 ? .working : (age < waitingWindow ? .waiting : .idle)
                let wrote = phase == .waiting && conversationAsks(url, mod)
                let sid = url.deletingPathExtension().lastPathComponent
                let name = info.title ?? folderName(info.folder) ?? tr("Conversation")
                var host = isEditor ? SessionHost.antigravityEditor : .terminal
                var action: SessionAction = isEditor ? .service(.antigravity) : .none
                if !isEditor, let pid = agyPids.first(where: { $0.value == info.folder })?.key {
                    (host, action, _) = ctx.host(pid: pid, folder: info.folder, session: sid, name: name)
                }
                out.append(AgentSession(id: "agy:\(sid)", tool: .antigravity, name: name,
                                        folder: info.folder, phase: phase, since: mod, host: host, action: action,
                                        asks: wrote ? tr("question") : nil, wroteQuestion: wrote))
            }
        }
        return out
    }

    // MARK: Vibe

    /// Sessions de l'app Vibe (toujours listées : un clic la rouvre dessus) et du CLI `vibe`
    /// (seulement tant qu'un `vibe` tourne dans leur dossier). « T'attend » : tour fini que Vibe
    /// marque comme non vu, depuis moins de 2 h.
    private static func vibe(_ now: Date, _ ctx: inout Context) -> [AgentSession] {
        let cli = Vibe.cliProcesses(ctx.procs)
        var latestCLI: [String: Vibe.Session] = [:]
        var out: [AgentSession] = []
        for v in Vibe.sessions(within: listWindow, keep: Set(pinned("vibe")), now: now) {
            if v.entrypoint == "cli" {
                // Une session par CLI ouvert : la plus récente de son dossier.
                guard let f = v.folder, cli.values.contains(f) else { continue }
                if let cur = latestCLI[f], cur.lastActivity >= v.lastActivity { continue }
                latestCLI[f] = v
                continue
            }
            out.append(vibeSession(v, now, host: .vibeApp, action: Vibe.link(v.id).map(SessionAction.url) ?? .service(.vibe)))
        }
        for (folder, v) in latestCLI {
            guard let pid = cli.first(where: { $0.value == folder })?.key else { continue }
            let (host, action, _) = ctx.host(pid: pid, folder: folder, session: v.id, name: v.title ?? "")
            out.append(vibeSession(v, now, host: host, action: action))
        }
        return out
    }

    private static func vibeSession(_ v: Vibe.Session, _ now: Date, host: SessionHost, action: SessionAction) -> AgentSession {
        let age = now.timeIntervalSince(v.lastActivity)
        let phase: AgentSession.Phase = v.working ? .working : (v.unseen && age < waitingWindow ? .waiting : .idle)
        return AgentSession(id: "vibe:\(v.id)", tool: .vibe, name: v.title ?? folderName(v.folder) ?? "Session Vibe",
                            folder: v.folder, phase: phase, since: v.lastActivity, host: host, action: action)
    }

    private static func lastWrite(_ url: URL) -> Date {
        let a = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        // Un journal vide ne dit rien : ouvrir la base pour la lire suffit à le créer.
        let w = try? URL(fileURLWithPath: url.path + "-wal").resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let b = (w?.fileSize ?? 0) > 0 ? w?.contentModificationDate : nil
        return [a, b].compactMap { $0 }.max() ?? .distantPast
    }

    /// Titre (première ligne du premier message) et dossier de travail d'une conversation.
    /// Gardés tant que la base n'a pas changé : une conversation en compte des dizaines de Mo.
    private static func conversationInfo(_ url: URL, _ mod: Date) -> (title: String?, folder: String?) {
        if let k = infoLock.withLock({ infos[url.path] }), k.mod == mod { return (k.title, k.folder) }
        let i = readInfo(url)
        infoLock.withLock { infos[url.path] = (mod, i.title, i.folder) }
        return i
    }
    /// La dernière étape est une réponse (type 15, texte en 20.1) qui finit par une question. Gardé comme le reste.
    static func conversationAsks(_ url: URL, _ mod: Date) -> Bool {
        if let k = infoLock.withLock({ asking[url.path] }), k.mod == mod { return k.asks }
        let last = blobs(url.path, "select case when step_type = 15 then step_payload end from steps order by idx desc limit 1").first
        let asks = last.flatMap { Proto($0).message(20)?.ending(1) }.map(WrittenQuestion.ends) ?? false
        infoLock.withLock { asking[url.path] = (mod, asks) }
        return asks
    }
    nonisolated(unsafe) private static var asking: [String: (mod: Date, asks: Bool)] = [:]
    private static let infoLock = NSLock()
    nonisolated(unsafe) private static var infos: [String: (mod: Date, title: String?, folder: String?)] = [:]

    // MARK: Titres des sessions passées

    /// Titres des fils Codex, comme dans la liste. Une base absente ou d'un autre format : aucun titre.
    static func codexTitles(_ ids: [String]) -> [String: String] {
        let db = home.appendingPathComponent(".codex/state_5.sqlite").path
        let ids = ids.filter { $0.range(of: #"^[A-Za-z0-9-]{1,64}$"#, options: .regularExpression) != nil }
        let cols = columns(db, "threads")
        guard !ids.isEmpty, cols.contains("id"), cols.contains("title") else { return [:] }
        let name = cols.contains("name") ? "coalesce(nullif(name,''), title)" : "title"
        var out: [String: String] = [:]
        for r in query(db, "select id, \(name) from threads where id in (\(ids.map { "'\($0)'" }.joined(separator: ",")))", columns: 2) {
            let t = r[1].split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            if !t.isEmpty { out[r[0]] = String(t.prefix(80)) }
        }
        return out
    }

    /// Titre d'une conversation Antigravity (CLI ou éditeur).
    static func antigravityTitle(_ id: String) -> String? {
        guard id.range(of: #"^[A-Za-z0-9-]{1,64}$"#, options: .regularExpression) != nil else { return nil }
        for sub in ["antigravity-cli/conversations", "antigravity/conversations"] {
            let url = home.appendingPathComponent(".gemini/\(sub)/\(id).db")
            if FileManager.default.fileExists(atPath: url.path) { return conversationInfo(url, lastWrite(url)).title }
        }
        return nil
    }

    private static func readInfo(_ url: URL) -> (title: String?, folder: String?) {
        var title: String?, folder: String?
        if let blob = blobs(url.path, "select data from trajectory_metadata_blob limit 1").first,
           let s = Proto(blob).message(1)?.string(1) ?? Proto(blob).string(7),
           let u = URL(string: s), u.isFileURL {
            folder = u.path
        }
        if let blob = blobs(url.path, "select step_payload from steps where step_type = 14 order by idx limit 1").first,
           let text = Proto(blob).message(19)?.opening(2) {
            var line = text.split(separator: "\n").first.map(String.init) ?? text
            if line.hasPrefix("/plan ") { line.removeFirst(6) }
            line = line.trimmingCharacters(in: .whitespaces)
            if !line.isEmpty { title = String(line.prefix(80)) }
        }
        return (title, folder)
    }

    /// `agy` interactifs en cours et leur dossier (hors `-p`, `--print`, `--prompt` et sous-commandes).
    private static func interactiveAgy(_ procs: ProcTable) -> [Int32: String] {
        let skip: Set<String> = ["-p", "--print", "--prompt", "-i", "acp", "usage", "conversations", "models", "mcp", "login",
                                 "logout", "update", "install", "plugin", "plugins", "agent", "agents", "changelog", "help",
                                 "mic-serve", "remote-control"]
        var out: [Int32: String] = [:]
        for pid in procs.pids(named: "agy") + procs.pids(named: "antigravity") {
            // Une commande se lit en première place, une option partout : le reste peut être le message.
            guard let args = procs.procs[pid]?.args, !skip.contains(args.dropFirst().first ?? ""),
                  !args.dropFirst().contains(where: { $0.hasPrefix("-") && skip.contains($0) }),
                  let cwd = ProcTable.cwd(pid) else { continue }
            out[pid] = cwd
        }
        return out
    }

    // MARK: Copilot

    /// `~/.copilot/session-state/<id>/` (Copilot CLI, VS Code, app Copilot) : `workspace.yaml` pour le
    /// nom, le dossier et le client, `inuse.<pid>.lock` tant qu'un processus tient la session, et le
    /// journal `events.jsonl` pour l'état. Ni la configuration ni les clés de `~/.copilot` ne sont lues.
    private static func copilot(_ now: Date, _ ctx: inout Context) -> [AgentSession] {
        let root = (ProcessInfo.processInfo.environment["COPILOT_HOME"].map { URL(fileURLWithPath: $0) }
            ?? home.appendingPathComponent(".copilot")).appendingPathComponent("session-state")
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        var out: [AgentSession] = []
        for dir in dirs {
            let id = dir.lastPathComponent
            guard id.range(of: #"^[A-Za-z0-9_-]{1,256}$"#, options: .regularExpression) != nil,
                  let entries = try? fm.contentsOfDirectory(atPath: dir.path) else { continue }
            // Session ouverte : un processus vivant tient son verrou.
            let pid = entries.lazy.compactMap { e -> Int32? in
                guard e.hasPrefix("inuse."), e.hasSuffix(".lock") else { return nil }
                guard let p = Int32(e.dropFirst(6).dropLast(5)) else { return nil }
                let made = (try? fm.attributesOfItem(atPath: dir.appendingPathComponent(e).path))?[.modificationDate] as? Date
                return isAlive(Int(p), since: made) ? p : nil
            }.first
            guard let pid else { continue }
            let ws = yamlScalars(dir.appendingPathComponent("workspace.yaml"))
            let events = dir.appendingPathComponent("events.jsonl").path
            let (last, when) = copilotTurn(events)
            let mod = (try? URL(fileURLWithPath: events).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            let since = when ?? mod ?? now
            let phase: AgentSession.Phase
            switch last {
            case "open": phase = now.timeIntervalSince(mod ?? since) < 900 ? .working : .idle
            case "done": phase = now.timeIntervalSince(since) < waitingWindow ? .waiting : .idle
            default: phase = .idle
            }
            let cwd = ws["cwd"]
            let title = (ws["name"] ?? ws["summary"]).map { String($0.prefix(80)) }
            let name = title ?? folderName(cwd) ?? "Session Copilot"
            var host: SessionHost
            var action: SessionAction
            let client = ws["client_name"]?.lowercased() ?? ""
            let editor = ctx.resolver.vsCodeEditor(of: pid)
            if client.contains("vscode") || (editor != nil && !ctx.resolver.launchedByShell(pid)),
               let app = editor ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.VSCode") {
                host = HostResolver.extensionHost(app)
                // VS Code (1.148 et plus) rouvre une session Copilot par `<schéma>://file/<dossier>?copilotCliSession=<id>`
                // (src/vs/platform/window/common/window.ts). Les autres éditeurs : la fenêtre du dossier.
                let isVSCode = (Bundle(url: app)?.bundleIdentifier?.lowercased() ?? "").hasPrefix("com.microsoft.vscode")
                if isVSCode, let cwd, let link = copilotLink(app, cwd, id) {
                    action = .editorConversation(app: app, folder: nil, link: link)
                } else {
                    action = cwd.map { .openFolder(app: app, folder: $0) } ?? .activate(app)
                }
            } else {
                // Copilot CLI : l'onglet du terminal, le volet herdr… comme les autres agents.
                (host, action, _) = ctx.host(pid: pid, folder: cwd, session: id, name: name)
            }
            out.append(AgentSession(id: "copilot:\(id)", tool: .copilot, name: name, folder: cwd,
                                    phase: phase, since: since, host: host, action: action))
        }
        return out
    }

    private static func copilotLink(_ app: URL, _ folder: String, _ id: String) -> URL? {
        guard let scheme = HostResolver.urlScheme(app) else { return nil }
        var c = URLComponents()
        c.scheme = scheme
        c.host = "file"
        c.path = folder
        c.queryItems = [URLQueryItem(name: "copilotCliSession", value: id)]
        return c.url
    }

    /// État du dernier tour du journal, lu par la fin : `open` (tour en cours), `done` (tour fini),
    /// `stopped` (interrompu, session fermée), avec sa date. Les événements des sous-agents
    /// (`agentId`, `parentToolCallId`) sont ignorés.
    private static func copilotTurn(_ path: String) -> (String?, Date?) {
        let open: Set<String> = ["user.message", "assistant.turn_start", "assistant.message", "assistant.reasoning",
                                 "tool.execution_start", "tool.execution_complete"]
        let done: Set<String> = ["assistant.turn_end", "session.task_complete", "session.idle"]
        let stopped: Set<String> = ["abort", "session.shutdown"]
        return TurnLog.last(path) { line in
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let type = obj["type"] as? String, obj["agentId"] == nil,
                  (obj["data"] as? [String: Any])?["parentToolCallId"] == nil else { return nil }
            let state = open.contains(type) ? "open" : done.contains(type) ? "done" : stopped.contains(type) ? "stopped" : nil
            return state.map { ($0, (obj["timestamp"] as? String).flatMap(iso)) }
        }
    }

    /// Valeurs simples `clé: valeur` du premier niveau d'un YAML (guillemets retirés, blocs ignorés).
    private static func yamlScalars(_ url: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: url), data.count < 256_000 else { return [:] }
        var out: [String: String] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            guard let first = line.first, first != " ", first != "\t", first != "#",
                  let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            var v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if v.count >= 2, let q = v.first, q == "\"" || q == "'", v.last == q { v = String(v.dropFirst().dropLast()) }
            guard !key.isEmpty, !v.isEmpty, !["|", ">", "|-", ">-", "|+", ">+"].contains(v) else { continue }
            out[key] = v
        }
        return out
    }

    // MARK: opencode

    /// `~/.local/share/opencode/opencode.db` (table `session_v2`) : sessions principales récentes,
    /// listées si un opencode interactif tourne dans leur dossier (onglet du terminal) ou si l'app
    /// opencode est ouverte (lien `<schéma>://session/<id>`). Format interne qui change souvent :
    /// une colonne absente donne un état plus pauvre, une table absente aucune session.
    private static func opencode(_ now: Date, _ ctx: inout Context) -> [AgentSession] {
        let base = ProcessInfo.processInfo.environment["XDG_DATA_HOME"].map { URL(fileURLWithPath: $0) }
            ?? home.appendingPathComponent(".local/share")
        let db = base.appendingPathComponent("opencode/opencode.db").path
        guard FileManager.default.fileExists(atPath: db) else { return [] }
        var byFolder: [String: [Int32]] = [:]
        for pid in ctx.procs.pids(named: "opencode") {
            guard let p = ctx.procs.procs[pid], p.tty != nil,
                  !p.args.dropFirst().contains(where: { ["serve", "run", "web", "acp", "mcp"].contains($0) }),
                  let cwd = ProcTable.cwd(pid) else { continue }
            byFolder[cwd, default: []].append(pid)
        }
        let app = NSWorkspace.shared.runningApplications.first {
            ($0.bundleIdentifier ?? "").lowercased().hasPrefix("ai.opencode.")
        }?.bundleURL
        guard !byFolder.isEmpty || app != nil else { return [] }
        let cols = columns(db, "session_v2")
        let pins = pinned("opencode").map { "'\($0)'" }.joined(separator: ",")
        let several = byFolder.filter { $0.value.count > 1 }
        guard cols.contains("directory"), cols.contains("time_updated") else { return [] }
        let col = { (c: String) in cols.contains(c) ? c : "null" }
        let since = Int(now.addingTimeInterval(-listWindow).timeIntervalSince1970 * 1000)
        let sql = """
            select id, directory, coalesce(title,''), time_updated, coalesce(\(col("time_busy")),''),
                   coalesce(\(col("time_idle")),''), coalesce(\(col("time_viewed")),'')
            from session_v2 where \(col("parent_id")) is null and \(col("time_archived")) is null
              and (time_updated > \(since) or id in (\(pins)))
            order by id in (\(pins)) desc, time_updated desc limit \(max(40, maxShown))
            """
        let hasBusy = cols.contains("time_busy")
        let date = { (s: String) in Double(s).map { Date(timeIntervalSince1970: $0 / 1000) } }
        var out: [AgentSession] = []
        // Du plus récent au plus ancien : un `opencode` ouvert tient la dernière session de son dossier.
        for r in query(db, sql, columns: 7).sorted(by: { (Double($0[3]) ?? 0) > (Double($1[3]) ?? 0) }) {
            let id = r[0], folder = r[1]
            guard id.range(of: #"^ses[A-Za-z0-9_-]{1,250}$"#, options: .regularExpression) != nil else { continue }
            let updated = date(r[3]) ?? now
            let busy = date(r[4]), idle = date(r[5]), viewed = date(r[6])
            let phase: AgentSession.Phase
            if hasBusy, let busy, busy > (idle ?? .distantPast) {
                phase = now.timeIntervalSince(updated) < 900 ? .working : .idle
            } else if hasBusy, let idle, now.timeIntervalSince(idle) < waitingWindow, (viewed ?? .distantPast) < idle {
                phase = .waiting
            } else {
                // Version sans `time_busy` : seule une écriture récente se voit.
                phase = !hasBusy && now.timeIntervalSince(updated) < 60 ? .working : .idle
            }
            let name = r[2].isEmpty ? (folderName(folder) ?? tr("Session opencode")) : String(r[2].prefix(80))
            var host: SessionHost
            var action: SessionAction
            if let pid = byFolder[folder]?.popLast() {
                (host, action, _) = ctx.host(pid: pid, folder: folder, session: id, name: name)
                if several[folder] != nil { action = vague(action) }
            } else if let app, let link = HostResolver.extensionLink(app, "session/\(id)") {
                host = SessionHost(id: Bundle(url: app)?.bundleIdentifier ?? "opencode-app", label: HostResolver.label(app))
                action = .editorConversation(app: app, folder: nil, link: link)
            } else { continue }
            out.append(AgentSession(id: "opencode:\(id)", tool: .opencode, name: name, folder: folder,
                                    phase: phase, since: idle ?? updated, host: host, action: action))
        }
        return out
    }

    // MARK: Hermes

    /// `~/.hermes/runtime/active_sessions.json` : sessions tenues par un processus en vie (CLI, TUI,
    /// app). Nom, dossier et dates dans `~/.hermes/state.db` ; un tour en cours tient un bail dans
    /// `session_turn_leases`. Les sessions des messageries (surface `gateway`) ne s'ouvrent dans aucun
    /// logiciel : non listées. `auth.json` et la configuration ne sont jamais lus.
    private static func hermes(_ now: Date, _ ctx: inout Context) -> [AgentSession] {
        let root = ProcessInfo.processInfo.environment["HERMES_HOME"].map { URL(fileURLWithPath: $0) }
            ?? home.appendingPathComponent(".hermes")
        guard let data = try? Data(contentsOf: root.appendingPathComponent("runtime/active_sessions.json")), data.count < 1_000_000,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = obj["entries"] as? [[String: Any]] else { return [] }
        let db = root.appendingPathComponent("state.db").path
        var out: [AgentSession] = []
        var done = Set<String>()
        for e in entries {
            // L'identifiant entre dans la requête : seuls lettres, chiffres, `_` et `-` passent.
            guard let sid = e["session_id"] as? String, !done.contains(sid),
                  sid.range(of: #"^[A-Za-z0-9_-]{1,128}$"#, options: .regularExpression) != nil,
                  let pid = (e["pid"] as? Int).flatMap(Int32.init(exactly:)),
                  isAlive(Int(pid), since: (e["updated_at"] as? Double).map(Date.init(timeIntervalSince1970:))),
                  let surface = e["surface"] as? String, surface != "gateway" else { continue }
            done.insert(sid)
            let row = query(db, """
                select coalesce(title,''), coalesce(cwd,''), coalesce(last_activity_at, started_at),
                       coalesce(last_read_at,0), coalesce(message_count,0) from sessions where id = '\(sid)'
                """, columns: 5).first
            let lease = query(db, "select expires_at from session_turn_leases where conversation_id = '\(sid)'", columns: 1)
                .first.flatMap { Double($0[0]) }
            let activity = row.flatMap { Double($0[2]) }.map(Date.init(timeIntervalSince1970:))
                ?? (e["updated_at"] as? Double).map(Date.init(timeIntervalSince1970:)) ?? now
            let read = row.flatMap { Double($0[3]) } ?? 0
            let ranATurn = (row.flatMap { Int($0[4]) } ?? 0) > 0
            let phase: AgentSession.Phase
            if let lease, lease > now.timeIntervalSince1970 {
                phase = .working
            } else if ranATurn, now.timeIntervalSince(activity) < waitingWindow, read < activity.timeIntervalSince1970 {
                phase = .waiting
            } else {
                phase = .idle
            }
            let folder = row.flatMap { $0[1].isEmpty ? nil : $0[1] }
            let name = row.flatMap { $0[0].isEmpty ? nil : String($0[0].prefix(80)) } ?? folderName(folder) ?? "Session Hermes"
            var host: SessionHost
            var action: SessionAction
            if surface == "desktop" {
                // App Hermes : `hermes://open/<id>` mène à la route de la session
                // (apps/desktop : hermes-open-target.ts, routes.ts `sessionRoute`).
                let procs = ctx.procs
                let app = procs.chain(pid).lazy.compactMap { HostResolver.appBundle(procs.exe($0)) }.first
                    ?? URL(string: "hermes://").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }
                host = SessionHost(id: app.flatMap { Bundle(url: $0)?.bundleIdentifier } ?? "hermes-app", label: "Hermes")
                if let app, let link = URL(string: "hermes://open/\(sid)") {
                    action = .editorConversation(app: app, folder: nil, link: link)
                } else {
                    action = .none
                }
            } else {
                (host, action, _) = ctx.host(pid: pid, folder: folder, session: sid, name: name)
            }
            out.append(AgentSession(id: "hermes:\(sid)", tool: .hermes, name: name, folder: folder,
                                    phase: phase, since: activity, host: host, action: action))
        }
        return out
    }

    // MARK: Outils

    /// Le processus qui a écrit une fiche à `since` tourne-t-il encore ? Après un plantage ou un redémarrage, macOS
    /// redonne son numéro à un autre : celui-là a démarré après la fiche, ou appartient à un autre compte.
    static func isAlive(_ pid: Int, since: Date?) -> Bool {
        guard let id = Int32(exactly: pid), id > 0, kill(id, 0) == 0 else { return false }
        guard let since else { return true }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(id, PROC_PIDTBSDINFO, 0, &info, size) == size else { return true }
        // Une minute de marge : l'horloge du Mac peut avoir été remise à l'heure entre-temps.
        return Double(info.pbi_start_tvsec) <= since.timeIntervalSince1970 + 60
    }

    private static func ms(_ v: Any?) -> Date? {
        guard let n = v as? Double ?? (v as? Int).map(Double.init) else { return nil }
        return Date(timeIntervalSince1970: n / 1000)
    }

    private static func iso(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }

    static func folderName(_ path: String?) -> String? {
        guard let p = path, !p.isEmpty else { return nil }
        return (p as NSString).lastPathComponent
    }

    /// Lecture seule ; `mode=ro` laisse SQLite lire le journal WAL de l'outil sans rien écrire.
    /// Outil fermé, ce journal n'existe plus et SQLite refuse `mode=ro` dès la première requête : la base est
    /// complète, `immutable` la lit telle quelle.
    static func open(_ path: String) -> OpaquePointer? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        for mode in ["mode=ro", "immutable=1"] {
            var db: OpaquePointer?
            let uri = "file:\(path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path)?\(mode)"
            guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else { sqlite3_close(db); continue }
            sqlite3_busy_timeout(db, 300)
            if sqlite3_exec(db, "select 1 from sqlite_master limit 1", nil, nil, nil) == SQLITE_CANTOPEN { sqlite3_close(db); continue }
            return db
        }
        return nil
    }

    private static func query(_ path: String, _ sql: String, columns: Int32) -> [[String]] {
        guard let db = open(path) else { return [] }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        var rows: [[String]] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            rows.append((0..<columns).map { i in sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "" })
        }
        return rows
    }

    private static func blobs(_ path: String, _ sql: String) -> [Data] {
        guard let db = open(path) else { return [] }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        var out: [Data] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let n = Int(sqlite3_column_bytes(stmt, 0))
            if n > 0, let p = sqlite3_column_blob(stmt, 0) { out.append(Data(bytes: p, count: n)) }
        }
        return out
    }
}

/// Sessions affichées, relues toutes les 5 s quand la pastille est active.
@MainActor
final class SessionStore: ObservableObject {
    static let shared = SessionStore()
    /// Toutes les sessions trouvées, logiciels masqués compris (pour le filtre).
    @Published private(set) var all: [AgentSession] = []
    /// Sessions montrées : sans les logiciels masqués par le filtre, sauf leurs sessions bloquées.
    var sessions: [AgentSession] {
        let hidden = Prefs.shared.hiddenHosts
        return listable.filter { $0.blocked || !hidden.contains($0.host.id) }
    }
    /// Ce que la liste montrerait sans filtre : le filtre ne compte que celles-là, jamais une session introuvable.
    var listable: [AgentSession] {
        let p = Prefs.shared
        let oldest = Date().addingTimeInterval(-Double(p.sessionWindowHours) * 3600)
        return all.filter { x in
            // En travail ou en attente : toujours ; épinglée : toujours ; inactive : selon les réglages.
            if x.phase != .idle || p.pinnedSessions.contains(x.id) { return true }
            return !p.sessionsActiveOnly && x.since >= oldest
        }
    }
    /// Sessions « t'attend » déjà ouvertes depuis la liste : elles passent en inactives.
    /// Gardées d'un lancement à l'autre.
    @Published private var seen = Set(UserDefaults.standard.stringArray(forKey: "seenSessions") ?? []) {
        didSet { if seen != oldValue { UserDefaults.standard.set(seen.sorted(), forKey: "seenSessions") } }
    }
    /// Une lecture vient de finir, que la liste ait changé ou non.
    let scanned = PassthroughSubject<Void, Never>()
    private var timer: Timer?
    private var running = false
    private var started = Date.distantPast
    /// Dernier mouvement de la souris dans la liste, et lecture qui attend qu'elle en sorte.
    private var heldAt = Date.distantPast
    private var late: [AgentSession]?
    /// Passages sautés d'affilée, panneau masqué et alertes coupées.
    private var skipped = 0

    private init() {}

    var waiting: [AgentSession] { sessions.filter { $0.phase == .waiting } }
    /// Sessions à lire dans un logiciel masqué par le filtre.
    var maskedWaiting: [AgentSession] {
        let hidden = Prefs.shared.hiddenHosts
        return all.filter { $0.unread && hidden.contains($0.host.id) }
    }
    /// Oublie une session vue quand elle a disparu, mais pas avant trois jours : son logiciel peut
    /// être fermé, ou son service masqué, le temps d'une lecture. La clé finit par sa date (« id@secondes »).
    nonisolated static func keepSeen(_ key: String, found: Set<String>, now: Date = Date()) -> Bool {
        if found.contains(key) { return true }
        guard let t = key.split(separator: "@").last.flatMap({ Double($0) }) else { return false }
        return now.timeIntervalSince1970 - t < 3 * 86400
    }
    /// Souris dans la liste : rien ne bouge sous le curseur. La nouvelle liste s'affiche quand elle en sort,
    /// ou après dix secondes sans mouvement.
    func hold(_ on: Bool) {
        heldAt = on ? Date() : .distantPast
        guard !on, let list = late else { return }
        late = nil
        if list != all { all = list }
    }

    var workingCount: Int { sessions.filter { $0.phase == .working }.count }

    func start() {
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            MainActor.assumeIsolated { SessionStore.shared.tick() }
        }
    }

    /// Personne ne regarde ni n'attend d'alerte : une lecture par minute suffit.
    private func tick() {
        if !Prefs.shared.panelVisible, !(Notifier.shared.on && Notifier.shared.sessions), skipped < 11 { skipped += 1; return }
        skipped = 0
        refresh()
    }

    func stop() {
        timer?.invalidate(); timer = nil
        late = nil
        all = []
    }

    /// `after` : ne relit que si la dernière lecture a commencé il y a au moins tant de secondes.
    func refresh(after: TimeInterval = 0) {
        guard !running, Date().timeIntervalSince(started) >= after else { return }
        running = true
        started = Date()
        Task.detached(priority: .utility) {
            let found = SessionScanner.scan()
            await MainActor.run {
                let s = SessionStore.shared
                s.running = false
                let keys = Set(found.map(\.seenKey))
                // Une affectation redessine tout le panneau, même à valeur égale : seulement s'il y a du nouveau.
                let kept = s.seen.filter { SessionStore.keepSeen($0, found: keys) }
                if kept != s.seen { s.seen = kept }
                let list = found.map { x in
                    guard x.dismissable, s.seen.contains(x.seenKey) else { return x }
                    var y = x
                    y.phase = .idle
                    return y
                }.sorted(by: AgentSession.listOrder)
                let held = Date().timeIntervalSince(s.heldAt) < 10
                s.late = held ? list : nil
                if !held, list != s.all { s.all = list }
                s.scanned.send()
            }
        }
    }

    /// Ouvertures en cours, et dernières ouvertures ratées (la raison s'affiche dans la ligne).
    @Published private(set) var opening: Set<String> = []
    @Published private(set) var openIssues: [String: OpenIssue] = [:]

    /// Ouvre la session dans son logiciel ; une session « à lire » devient vue, seulement si l'ouverture a réussi.
    /// Bloquée, elle reste en attente : l'ouvrir ne suffit pas, il faut y répondre ou annuler.
    /// `done` : appelé à la fin, vrai si la session s'est ouverte.
    func open(_ x: AgentSession, done: ((Bool) -> Void)? = nil) {
        guard !opening.contains(x.id) else { return }
        opening.insert(x.id)
        openIssues[x.id] = nil
        Task {
            let r = await SessionOpener.perform(x.action)
            opening.remove(x.id)
            finishOpening(x, r)
            done?(r == .opened)
        }
    }

    func finishOpening(_ x: AgentSession, _ r: OpenOutcome) {
        switch r {
        case .opened:
            if x.unread { markSeen(x) }
            refresh()
        case .failed(let issue):
            openIssues[x.id] = issue
            // La raison reste le temps d'être lue, puis la ligne reprend son détail.
            DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in
                if self?.openIssues[x.id] == issue { self?.openIssues[x.id] = nil }
            }
        }
    }

    /// Marque vue sans l'ouvrir (lue ailleurs, dans son logiciel).
    /// Une question écrite s'ignore de la même façon. Une session arrêtée sur une permission ou une fiche de question
    /// (Claude Code, herdr) reste en attente jusqu'à la réponse.
    func markSeen(_ x: AgentSession) {
        if x.dismissable { seen.insert(x.seenKey) }
        // Lue avant ce geste, elle le ferait oublier.
        late = nil
        all = all.map { y in
            guard y.dismissable, seen.contains(y.seenKey) else { return y }
            var z = y
            z.phase = .idle
            return z
        }.sorted(by: AgentSession.listOrder)
    }

    /// Pour les captures : liste imposée.
    func overrideForSnapshot(_ list: [AgentSession]) { all = list }
}
