import Foundation

/// Tokens d'une ou plusieurs réponses, par nature : chacune a son tarif.
struct Tokens: Equatable, Sendable {
    /// Entrée hors cache.
    var input = 0.0
    /// Contexte relu depuis le cache.
    var cacheRead = 0.0
    var write5m = 0.0
    var write1h = 0.0
    /// Sortie, réflexion comprise.
    var output = 0.0

    var all: Double { context + output }
    /// Ce que le modèle a reçu : la taille de la conversation à cet instant.
    var context: Double { input + cacheRead + write5m + write1h }

    func dollars(_ p: Price) -> Double {
        (input * p.input + output * p.output + cacheRead * p.cacheRead + write5m * p.cacheWrite5m + write1h * p.cacheWrite1h) / 1_000_000
    }

    static func += (a: inout Tokens, b: Tokens) {
        a.input += b.input; a.cacheRead += b.cacheRead; a.write5m += b.write5m; a.write1h += b.write1h; a.output += b.output
    }
}

/// Consommation des 7 ou 30 derniers jours : par heure, session et modèle.
/// Sur 7 jours, tirée des journaux déjà lus pour le coût de la semaine : aucune lecture ni donnée de plus.
struct Activity: Equatable, Sendable {
    struct Key: Hashable, Sendable {
        /// Rang dans `days`.
        var day: Int
        /// Heure de la montre, 0 à 23.
        var hour: Int
        /// Dizaine de minutes dans l'heure, 0 à 5 : de quoi rapprocher une réponse du relevé de quota qui l'a comptée.
        var ten: Int
        /// Nombre de débuts et de fins de fenêtres de quota déjà passés pour ce service : la réponse tombe
        /// exactement dans sa fenêtre, même quand elle a commencé au milieu d'une heure.
        var cut: Int
        var session: String
        var model: String
    }
    struct Tally: Equatable, Sendable {
        var replies = 0
        var tokens = Tokens()
        static func += (a: inout Tally, b: Tally) { a.replies += b.replies; a.tokens += b.tokens }
    }

    struct Session: Equatable, Sendable {
        /// Même identifiant que `AgentSession` : « claude:<id> ».
        let id: String
        let service: ProviderID
        /// Dossier où la session a commencé : c'est son projet, même si elle change de dossier ensuite.
        var folder: String?
        var title: String?
        /// Où elle a été lancée, quand le journal le dit (« cli », « claude-desktop », « exec », « editor »).
        var origin: String?
        /// Dernière réponse, sous-agents compris.
        var last = Date.distantPast
        /// Dernière réponse de la conversation elle-même : son modèle, et la taille de contexte qu'il a reçue.
        var spoke = Date.distantPast
        var model: String?
        var context: Double?
        /// Taille maximale du contexte, seulement si l'outil la note (Codex).
        var limit: Double?

        var project: String? { folder.map(Activity.root) }
    }

    /// Minuit de chaque jour, du plus ancien à aujourd'hui. Le premier (il y a 7 ou 30 jours) ne sert qu'aux
    /// fenêtres de quota, qui commencent au milieu d'un jour : ceux du calendrier sont les suivants.
    let days: [Date]
    /// Débuts et fins des fenêtres de quota connues, dans l'ordre.
    let cuts: [ProviderID: [Date]]
    let now: Date
    private(set) var cells: [Key: Tally] = [:]
    private(set) var sessions: [String: Session] = [:]
    /// Tarif de chaque modèle vu ; absent : ses tokens ne sont dans aucun total en dollars.
    private(set) var prices: [String: Price] = [:]
    /// Jours de 23 ou 25 heures : l'heure s'y demande au calendrier.
    private let odd: Set<Int>
    private let calendar: Calendar

    static func == (a: Activity, b: Activity) -> Bool {
        a.days == b.days && a.cuts == b.cuts && a.prices == b.prices && a.cells == b.cells && a.sessions == b.sessions
    }

    init(now: Date = Date(), days span: Int = 7, cuts: [ProviderID: [Date]] = [:], calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        let all = (0...span).map { calendar.date(byAdding: .day, value: $0 - span, to: today) ?? today.addingTimeInterval(Double($0 - span) * 86400) }
        days = all
        self.now = now
        self.cuts = cuts
        self.calendar = calendar
        let ends = all.dropFirst() + [calendar.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(86400)]
        odd = Set(zip(all, ends).enumerated().filter { abs($1.1.timeIntervalSince($1.0) - 86400) > 1 }.map(\.offset))
    }

    /// Âge jusqu'où les journaux déjà lus restent en mémoire : de quoi passer de 7 à 30 jours sans tout relire.
    static var deep: Date { Date().addingTimeInterval(-32 * 86400) }

    /// Tout ce qui a été consommé depuis cet instant est compté.
    var start: Date { days[0] }
    /// Rang d'aujourd'hui, et nombre de jours du calendrier.
    var today: Int { days.count - 1 }

    /// Rangs de `cut` qui tombent entre deux limites connues.
    func range(from: Date, to: Date, _ id: ProviderID) -> ClosedRange<Int> {
        let c = cuts[id] ?? []
        let first = c.lastIndex { $0 <= from }.map { $0 + 1 } ?? 0
        return first...max(first, c.lastIndex { $0 < to }.map { $0 + 1 } ?? 0)
    }

    /// Dollars consommés dans une fenêtre de quota ; nil : les journaux lus ne remontent pas jusqu'à son début.
    func dollars(_ s: QuotaSpan) -> Double? {
        guard s.start >= start else { return nil }
        let r = range(from: s.start, to: s.end, s.track.service)
        var v = 0.0, known: [String: Double] = [:]
        for (k, t) in cells where r.contains(k.cut) && sessions[k.session]?.service == s.track.service {
            guard let p = prices[k.model] else { continue }
            let on = known[k.model] ?? (s.track.covers(k.model) ? 1 : 0)
            known[k.model] = on
            v += on * t.tokens.dollars(p)
        }
        return v
    }

    /// Ce que valait un dollar en points de quota dans une fenêtre, dizaine de minutes par dizaine de minutes.
    struct Rates {
        fileprivate(set) var perDollar: [Int: Double] = [:]
        fileprivate(set) var away = 0.0
        fileprivate static func rank(_ k: Key) -> Int { (k.day * 24 + k.hour) * 6 + k.ten }
        func points(_ k: Key, _ dollars: Double) -> Double { dollars * (perDollar[Self.rank(k)] ?? 0) }
    }

    /// Un service ne dit pas ce que chaque réponse lui prend, et ce prix change d'une heure à l'autre : au prorata du coût
    /// de toute la fenêtre, on se tromperait du simple au triple. Chaque hausse relevée va donc aux réponses faites depuis
    /// le relevé d'avant, au prorata de leur coût. `away` : les hausses sans aucune réponse sur ce Mac.
    func rates(_ s: QuotaSpan) -> Rates? {
        guard s.start >= start else { return nil }
        let r = range(from: s.start, to: s.end, s.track.service)
        var cost: [Int: Double] = [:], known: [String: Bool] = [:], out = Rates()
        for (k, t) in cells where r.contains(k.cut) && sessions[k.session]?.service == s.track.service {
            guard let p = prices[k.model] else { continue }
            let on = known[k.model] ?? s.track.covers(k.model)
            known[k.model] = on
            if on { cost[Rates.rank(k), default: 0] += t.tokens.dollars(p) }
        }
        func rank(_ d: Date) -> Int { let n = day(of: d) ?? 0; return (n * 24 + hour(of: d, day: n)) * 6 + ten(of: d, day: n) }
        let busy = cost.filter { $0.value > 0 }
        var from = s.start, level = 0.0
        for p in s.points {
            let a = rank(from), b = max(a, rank(p.date))
            var near = busy.filter { $0.key >= a && $0.key <= b }
            // Un relevé peut arriver quelques minutes après ce qu'il compte.
            if near.isEmpty { near = busy.filter { $0.key == a - 1 } }
            let sum = near.values.reduce(0, +)
            if sum > 0 { for n in near.keys { out.perDollar[n, default: 0] += (p.percent - level) / sum } } else { out.away += p.percent - level }
            from = p.date; level = p.percent
        }
        return out
    }

    /// Une horloge un peu en avance dans un journal : la réponse compte pour aujourd'hui.
    func day(of date: Date) -> Int? { days.lastIndex { $0 <= date } }

    /// Heure de la montre, 0 à 23.
    func hour(of date: Date, day: Int) -> Int {
        odd.contains(day) ? calendar.component(.hour, from: date) : min(23, max(0, Int(date.timeIntervalSince(days[day]) / 3600)))
    }

    private func ten(of date: Date, day: Int) -> Int { max(0, Int(date.timeIntervalSince(days[day]) / 600)) % 6 }

    /// Début d'une heure de la montre.
    func time(day: Int, hour: Int) -> Date {
        odd.contains(day) ? calendar.date(bySettingHour: hour, minute: 0, second: 0, of: days[day]) ?? days[day] : days[day].addingTimeInterval(Double(hour) * 3600)
    }

    /// Une réponse. `aside` : écrite par un sous-agent, elle compte dans la session qui l'a lancé sans rien dire de
    /// sa conversation. `context` : taille relue dans le journal, sinon celle de la réponse.
    mutating func add(_ service: ProviderID, session: String, date: Date, model: String, price: Price?, aside: Bool = false,
                      context: Double? = nil, limit: Double? = nil, _ tokens: Tokens) {
        guard tokens.all > 0, let d = day(of: date) else { return }
        let name = model.isEmpty ? tr("modèle inconnu") : model
        if let price, prices[name] == nil { prices[name] = price }
        let cut = cuts[service]?.lastIndex { $0 <= date }.map { $0 + 1 } ?? 0
        cells[Key(day: d, hour: hour(of: date, day: d), ten: ten(of: date, day: d), cut: cut, session: session, model: name), default: Tally()]
            += Tally(replies: 1, tokens: tokens)
        var s = sessions[session] ?? Session(id: session, service: service)
        if date > s.last { s.last = date }
        if !aside, date >= s.spoke {
            s.spoke = date; s.model = name; s.context = context ?? tokens.context; s.limit = limit
        }
        sessions[session] = s
    }

    /// Ce que le journal dit de la session elle-même.
    mutating func describe(_ id: String, folder: String?, title: String?, origin: String?) {
        guard sessions[id] != nil else { return }
        sessions[id]!.folder = folder
        sessions[id]!.title = title
        sessions[id]!.origin = origin
    }

    /// Dossier du projet : une copie de travail (`git worktree`) compte avec le dépôt dont elle sort.
    static func root(_ folder: String) -> String {
        for mark in ["/.claude/worktrees/", "/.codex/worktrees/", "/.worktrees/"] {
            if let r = folder.range(of: mark) {
                // Codex range ses copies hors du dépôt : `~/.codex/worktrees/<id>/<dépôt>`.
                if mark.contains("codex") { return folder }
                return String(folder[..<r.lowerBound])
            }
        }
        return folder.count > 1 && folder.hasSuffix("/") ? String(folder.dropLast()) : folder
    }

    /// Dernier dossier du chemin ; deux projets du même nom gagnent leur dossier parent.
    static func names(_ paths: Set<String>, home: String = NSHomeDirectory()) -> [String: String] {
        func tail(_ p: String, _ n: Int) -> String { p.split(separator: "/").suffix(n).joined(separator: "/") }
        let real = paths.filter { !$0.isEmpty }
        let count = Dictionary(real.map { (tail($0, 1), 1) }, uniquingKeysWith: +)
        return Dictionary(uniqueKeysWithValues: real.map { p in
            if p == home { return (p, tr("Dossier personnel")) }
            if p == "/" { return (p, "/") }
            return (p, tail(p, count[tail(p, 1)] ?? 1 > 1 ? 2 : 1))
        })
    }
}

// MARK: - Filtre

/// Ce que montre la page. Chaque clic en change un morceau, et tout le reste suit.
struct ActivityFilter: Equatable {
    /// La consommation en dollars sur le calendrier, ou un quota en pour cent sur ses propres fenêtres.
    enum Period: String, CaseIterable {
        case today, week, month, short, long
        var isQuota: Bool { self == .short || self == .long }
    }
    var period = Period.week
    /// Début du jour ou de l'heure choisie : une date et non un rang, qui changerait de jour à minuit.
    var slot: Date?
    var service: ProviderID?
    /// Dossier ; vide : les sessions dont aucun dossier n'est noté.
    var project: String?
    var model: String?
    var session: String?

    var count: Int { [slot != nil, service != nil, project != nil, model != nil, session != nil].filter { $0 }.count }
    /// Garde la période.
    mutating func clear() { self = ActivityFilter(period: period) }
}

/// La consommation vue à travers un filtre, calculée en une seule passe.
/// Chaque liste ignore son propre choix : les autres lignes gardent leur montant, et un clic passe de l'une à l'autre.
struct ActivityBoard {
    struct Slot: Identifiable, Equatable {
        /// Début du jour ou de l'heure.
        let id: Date
        /// Heure de la montre ; nil : un jour entier.
        let hour: Int?
        let today: Bool
        var parts: [ProviderID: Double] = [:]
        var dollars: Double { parts.values.reduce(0, +) }
    }
    struct Line: Identifiable, Equatable {
        let id: String
        var name: String
        var tokens = Tokens()
        var replies = 0
        /// Nil : aucun tarif public pour ce modèle.
        var dollars: Double? = 0
        /// Points de quota, pour une fenêtre ; nil : la page parle en dollars.
        var points: Double?
        var weight: Double { points ?? dollars ?? 0 }
        var perReply: Double? { replies > 0 ? dollars.map { $0 / Double(replies) } : nil }
    }
    struct Use: Equatable {
        var dollars = 0.0, replies = 0, unpriced = false
        var points: Double?
        var weight: Double { points ?? dollars }
    }

    private(set) var slots: [Slot] = []
    /// Jour ou heure choisie, si elle est encore dans la période ; sinon elle ne filtre rien.
    private(set) var slot: Date?
    private(set) var dollars = 0.0
    private(set) var replies = 0
    /// Points de quota de la sélection, et ceux de la fenêtre qui n'ont laissé aucune trace sur ce Mac.
    private(set) var points = 0.0
    private(set) var away = 0.0
    /// Tokens des seuls modèles tarifés : de quoi refaire le total avec un autre tarif.
    private(set) var tokens = Tokens()
    /// Dollars par nature : contexte relu, contexte mis en cache, entrée, sortie.
    private(set) var split: (read: Double, write: Double, input: Double, output: Double) = (0, 0, 0, 0)
    private(set) var services: [ProviderID: Double] = [:]
    private(set) var projects: [Line] = []
    private(set) var models: [Line] = []
    private(set) var sessions: [String: Use] = [:]
    /// Modèles sans tarif dans la sélection : le total est partiel.
    private(set) var unpriced: [String] = []

    /// `span` : la fenêtre de quota à détailler, pour les périodes de quota. Nil : rien à montrer.
    init(_ a: Activity, _ f: ActivityFilter, span: QuotaSpan? = nil) {
        // Les cases du dessin, dans l'ordre, vides comprises. Un quota a le sien.
        let hourly = f.period == .today
        var order: [Int] = []   // jour * 24 + heure, ou jour * 24
        switch f.period {
        case .week: order = (a.today - 6...a.today).map { $0 * 24 }
        case .month: order = (1...a.today).map { $0 * 24 }
        case .today: order = (0..<24).map { a.today * 24 + $0 }
        case .short, .long: break
        }
        let window = span.map { a.range(from: $0.start, to: $0.end, $0.track.service) }
        let rates = span.flatMap(a.rates)
        away = rates?.away ?? 0
        var covered: [String: Bool] = [:]
        func date(_ n: Int) -> Date { a.time(day: n / 24, hour: n % 24) }
        var bars = Dictionary(uniqueKeysWithValues: order.map { ($0, Slot(id: date($0), hour: hourly ? $0 % 24 : nil, today: $0 / 24 == a.today)) })
        let picked = f.slot.flatMap { s in order.first { date($0) == s } }
        slot = picked.map(date)

        var byProject: [String: Line] = [:], byModel: [String: Line] = [:]
        var bare = Set<String>()
        for (k, t) in a.cells {
            switch f.period {
            case .today: guard k.day == a.today else { continue }
            case .week: guard k.day > a.today - 7 else { continue }
            case .month: guard k.day > 0 else { continue }
            case .short, .long: guard window?.contains(k.cut) == true else { continue }
            }
            guard let s = a.sessions[k.session] else { continue }
            if f.period.isQuota, let t = span?.track {
                guard s.service == t.service else { continue }
                let on = covered[k.model] ?? t.covers(k.model)
                covered[k.model] = on
                guard on else { continue }
            }
            let project = s.project ?? ""
            let n = k.day * 24 + (hourly ? k.hour : 0)
            // Un jour choisi qui n'est plus dans la période ne filtre rien.
            let inSlot = picked == nil || picked == n
            // Un quota ne parle que de son service.
            let inService = f.period.isQuota || f.service == nil || f.service == s.service
            let inProject = f.project == nil || f.project == project
            let inModel = f.model == nil || f.model == k.model
            let inSession = f.session == nil || f.session == k.session
            let misses = [inSlot, inService, inProject, inModel, inSession].filter { !$0 }.count
            guard misses <= 1 else { continue }
            let price = a.prices[k.model]
            let cost = price.map(t.tokens.dollars)
            let all = misses == 0
            let part = rates.map { $0.points(k, cost ?? 0) }

            if all || !inSlot { bars[n]?.parts[s.service, default: 0] += cost ?? 0 }
            if all || !inService { services[s.service, default: 0] += cost ?? 0 }
            if all || !inProject { Self.add(&byProject, project, t, cost ?? 0, part) }
            if all || !inModel { Self.add(&byModel, k.model, t, cost, part) }
            if all || !inSession {
                var u = sessions[k.session] ?? Use()
                u.dollars += cost ?? 0; u.replies += t.replies; if cost == nil { u.unpriced = true }
                if let part { u.points = (u.points ?? 0) + part }
                sessions[k.session] = u
            }
            guard all else { continue }
            replies += t.replies
            guard let price, let cost else { bare.insert(k.model); continue }
            dollars += cost
            points += part ?? 0
            tokens += t.tokens
            split.read += t.tokens.cacheRead * price.cacheRead / 1_000_000
            split.write += (t.tokens.write5m * price.cacheWrite5m + t.tokens.write1h * price.cacheWrite1h) / 1_000_000
            split.input += t.tokens.input * price.input / 1_000_000
            split.output += t.tokens.output * price.output / 1_000_000
        }
        slots = order.compactMap { bars[$0] }
        projects = byProject.values.sorted(by: Self.rank)
        models = byModel.values.map { l in var l = l; l.name = ModelName.short(l.id); return l }.sorted(by: Self.rank)
        unpriced = bare.sorted()
    }

    private static func add(_ d: inout [String: Line], _ id: String, _ t: Activity.Tally, _ cost: Double?, _ points: Double?) {
        var l = d[id] ?? Line(id: id, name: id)
        l.tokens += t.tokens
        l.replies += t.replies
        l.dollars = cost.flatMap { c in l.dollars.map { $0 + c } }
        if let points { l.points = (l.points ?? 0) + points }
        d[id] = l
    }

    /// Du plus au moins coûteux ; sans tarif, à la fin, par tokens.
    private static func rank(_ a: Line, _ b: Line) -> Bool {
        if let x = a.points, let y = b.points, x != y { return x > y }
        return (a.dollars ?? -1, a.tokens.all, b.id) > (b.dollars ?? -1, b.tokens.all, a.id)
    }
}

/// Nom court d'un modèle : « claude-opus-5-6 » devient « Opus 5.6 ». Forme inconnue : l'identifiant, tel quel.
enum ModelName {
    static func short(_ id: String) -> String {
        var m = id
        if let r = m.range(of: #"-20\d{6}$"#, options: .regularExpression) { m.removeSubrange(r) }
        let p = m.split(separator: "-").map(String.init)
        func number(_ s: String) -> Bool { !s.isEmpty && s.allSatisfy { $0.isNumber || $0 == "." } }
        func words(_ w: ArraySlice<String>) -> String { w.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ") }
        guard p.count >= 2 else { return id }
        switch p[0] {
        case "claude":
            // « opus-5-6 », ou l'ancien ordre « 3-5-sonnet ».
            let digits = p.dropFirst().filter(number), rest = p.dropFirst().filter { !number($0) }
            guard !digits.isEmpty, !rest.isEmpty else { return id }
            return words(rest[...]) + " " + digits.joined(separator: ".")
        case "gpt": return number(p[1]) ? ("GPT-" + p[1] + " " + words(p.dropFirst(2))).trimmingCharacters(in: .whitespaces) : id
        case "gemini": return number(p[1]) ? ("Gemini " + p[1] + " " + words(p.dropFirst(2))).trimmingCharacters(in: .whitespaces) : id
        default: return id
        }
    }
}

/// Tarif cherché une fois par modèle : une semaine compte des dizaines de milliers de réponses.
struct PriceLookup {
    private var known: [String: Price?] = [:]
    mutating func callAsFunction(_ model: String) -> Price? {
        if let p = known[model] { return p }
        let p = PriceList.shared.price(model)
        known[model] = .some(p)
        return p
    }
}
