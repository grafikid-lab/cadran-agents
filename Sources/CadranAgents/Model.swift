import Foundation
import SwiftUI

enum ProviderID: String, CaseIterable, Identifiable, Codable {
    case codex, claude, antigravity, copilot, cursor, vibe
    var id: String { rawValue }

    var name: String {
        switch self {
        case .codex: return "Codex"
        case .claude: return "Claude Code"
        case .antigravity: return "Antigravity"
        case .copilot: return "Copilot"
        case .cursor: return "Cursor"
        case .vibe: return "Vibe"
        }
    }

    var defaultPlan: String {
        switch self {
        case .codex: return "Plus"
        case .claude: return "Max"
        case .antigravity: return "Pro"
        // lus sur la machine (gh, Cursor) : rien à supposer par défaut
        case .copilot, .cursor, .vibe: return ""
        }
    }

    var defaultColorHex: String {
        switch self {
        case .codex: return "#A78BFA"          // violet
        case .claude: return "#D97757"         // orange saumon de Claude
        case .antigravity: return "#4285F4"    // bleu dominant du logo ; dégradé par défaut
        case .copilot: return "#F2598A"        // rose du logo Copilot 2026 ; dégradé par défaut
        case .cursor: return "#F2F2F2"         // logo noir : blanc sur l'encre
        case .vibe: return "#FA520F"           // orange Mistral
        }
    }

    /// Anciennes couleurs par défaut : remplacées par celles de la marque si l'utilisateur ne les a pas changées.
    var legacyColorHex: String? {
        switch self {
        case .claude: return "#FF5A5F"
        case .antigravity: return "#34E5B0"
        case .copilot: return "#3FB950"
        default: return nil
        }
    }

    /// Ce qu'ouvre un clic sur le nom dans la bulle : une app (.app) ou une URL.
    var defaultOpenTarget: String {
        switch self {
        case .codex: return "/Applications/ChatGPT.app"
        case .claude: return "/Applications/Claude.app"
        case .antigravity: return "/Applications/Antigravity.app"
        case .copilot: return "https://github.com/settings/copilot"
        case .cursor: return "/Applications/Cursor.app"
        case .vibe: return "/Applications/Vibe.app"
        }
    }

    /// Identifiant de l'app quand son éditeur l'a renommée : le chemin prévu ne suffit plus à la trouver.
    /// Cursor s'appelle « Grok Build » depuis novembre 2026, sous le même identifiant.
    var renamedAppID: String? { self == .cursor ? "com.todesktop.230313mzl4w4u92" : nil }

    var sourceDescription: String {
        switch self {
        case .codex: return tr("Limites demandées à codex app-server ; coût lu dans ~/.codex/sessions")
        case .claude: return tr("Limites demandées à Claude Code (/usage) ; coût lu dans ~/.claude/projects")
        case .antigravity: return tr("agy usage --json (CLI Antigravity) ; coût lu dans ~/.gemini/antigravity*/conversations")
        case .copilot: return tr("gh api /copilot_internal/user (compte GitHub connecté à gh)")
        case .cursor: return tr("Forfait lu dans Cursor (state.vscdb) ; coût lu dans ~/.cursor/projects (réponses qui notent leurs tokens)")
        case .vibe: return tr("Forfait et tokens lus dans ~/.vibe (budget non lisible sur le Mac)")
        }
    }

    /// Services dont CadranAgents estime le coût en équivalent API.
    var hasCostEstimate: Bool { self != .copilot && self != .vibe }
}

/// Une fenêtre de quota : 5 h, 7 jours, ou le quota d'un modèle.
struct QuotaWindow: Equatable {
    var label: String
    var usedPercent: Double
    var resetsAt: Date?

    /// La fenêtre est passée : le chiffre enregistré ne vaut plus.
    var isExpired: Bool {
        guard let r = resetsAt else { return false }
        return r < Date()
    }

    /// Durée de la fenêtre, d'après son libellé (« 5 h », « 7 j », « mois ») ; nil pour le quota d'un modèle.
    var duration: TimeInterval? {
        if label == "mois" || label == tr("mois") {
            guard let r = resetsAt, let start = Calendar.current.date(byAdding: .month, value: -1, to: r) else { return nil }
            return r.timeIntervalSince(start)
        }
        let p = label.split(separator: " ")
        guard p.count == 2, let n = Double(p[0]), let unit = ["min": 60.0, "h": 3600, "j": 86400, "d": 86400][String(p[1])] else { return nil }
        return n * unit
    }

    /// Part du temps de la fenêtre déjà écoulée : le repère du rythme (un constat, pas une prévision).
    func elapsed(now: Date = Date()) -> Double? {
        guard let r = resetsAt, r > now, let d = duration, d > 0 else { return nil }
        return min(1, max(0, 1 - r.timeIntervalSince(now) / d))
    }

    /// Moment où la fenêtre sera épuisée si le rythme continue ; nil si elle tient jusqu'à sa remise à zéro.
    /// Fenêtres longues seulement : sur 5 h, l'usage va trop par à-coups. Seuils choisis en rejouant 13 semaines
    /// de relevés réels : avant 15 % du temps ou sous 110 %, la projection se trompe trop souvent.
    func runsOut(measured: Date = Date()) -> Date? {
        guard let d = duration, d >= 7 * 86400, let r = resetsAt, let e = elapsed(now: measured), e >= 0.15 else { return nil }
        let p = effectivePercent
        guard p < 100, p >= 110 * e else { return nil }
        return r.addingTimeInterval(d * (100 * e / p - 1))
    }

    /// Valeur à afficher : 0 si la fenêtre est réinitialisée depuis la mesure.
    var effectivePercent: Double { isExpired ? 0 : min(max(usedPercent, 0), 100) }
}

struct Usage: Equatable {
    var short: QuotaWindow?
    var long: QuotaWindow?
    var plan: String?
    var measuredAt: Date?
    /// Fenêtre hebdomadaire propre à un modèle (Claude : « Fable »), en plus de la semaine tous modèles.
    /// Lue dans un format non documenté de Claude Code : nil quand il n'en donne pas.
    var scoped: QuotaWindow? = nil
    /// Autre quota du même forfait, que l'anneau ne suit pas (Antigravity : « Claude et GPT »).
    var reserve: QuotaWindow? = nil

    /// La semaine (ou le mois) sera épuisée avant sa remise à zéro, au rythme du dernier relevé.
    var runsOut: Date? { long?.runsOut(measured: measuredAt ?? Date()) }
    /// Un jour, jamais une heure : c'est un ordre de grandeur.
    var paceWarning: String? { runsOut.map { tr("À ce rythme, épuisé \(Fmt.roughDay($0))") } }

    /// Range deux fenêtres par durée : une fenêtre d'au moins 7 jours est la longue, même seule
    /// (Codex Pro n'a que la fenêtre hebdomadaire, renvoyée en « primary »).
    static func arranged(_ a: QuotaWindow?, minutesA: Int?, _ b: QuotaWindow?, minutesB: Int?)
        -> (short: QuotaWindow?, long: QuotaWindow?) {
        let week = 7 * 1440
        if b == nil, let a, let m = minutesA, m >= week { return (nil, a) }
        if a == nil, let b, let m = minutesB, m < week { return (b, nil) }
        return (a, b)
    }

    /// Sans les fenêtres remises à zéro depuis la mesure ; nil s'il n'en reste aucune.
    var droppingExpired: Usage? {
        // Heure de remise à zéro inconnue (historique de l'app Claude) : elle est passée au plus tard une durée après la mesure.
        func over(_ w: QuotaWindow?) -> Bool {
            guard let w else { return false }
            guard w.resetsAt == nil, let m = measuredAt, let d = w.duration else { return w.isExpired }
            return m.addingTimeInterval(d) < Date()
        }
        var u = self
        if over(u.short) { u.short = nil }
        if over(u.long) { u.long = nil }
        if over(u.scoped) { u.scoped = nil }
        if over(u.reserve) { u.reserve = nil }
        return u.short == nil && u.long == nil ? nil : u
    }
}

/// Pourquoi la dernière lecture d'un service a échoué, et quand la suivante est prévue.
struct ReadIssue: Equatable {
    let why: String
    var next: Date? = nil
}

/// Ce que dit un anneau. Un dessin par état : un cercle plein ne veut dire que « quota épuisé ».
enum RingLook: Equatable {
    case normal
    /// Quota atteint : cercle complet, glyphe éteint, temps avant le retour dessous.
    case exhausted
    /// Relevé trop ancien : arc hachuré, âge à côté du chiffre.
    case stale
    /// Aucun plafond lisible : contour fin pointillé, consommation dessous.
    case noLimits
    /// Rien à montrer (lecture en cours, service absent ou en erreur) : piste seule, glyphe éteint.
    case off
}

/// Anneau d'un service, prêt à dessiner.
struct RingFace: Equatable {
    var look: RingLook
    var percent: Double? = nil
    /// Part du temps écoulé, marquée d'un trait ; nil si le relevé est ancien ou la fenêtre épuisée.
    var pace: Double? = nil
    /// Sous l'anneau.
    var text: String
    /// Petite précision à côté : âge d'un relevé ancien, ou fenêtre montrée si ce n'est pas celle attendue.
    var note: String? = nil
    /// Phrase pour VoiceOver, après le nom du service.
    var spoken: String

    /// Longueur du repère quand le panneau est rentré : cinq crans, le dernier réservé au quota épuisé.
    /// nil : pas de quota à montrer.
    var level: Double? {
        guard let p = percent, look != .off, look != .noLimits else { return nil }
        if look == .exhausted || p >= 100 { return 1 }
        return p <= 0 ? 0 : min(0.8, ceil(p / 25) * 0.2)
    }
}

enum ProviderState: Equatable {
    case loading
    case ok(Usage)
    /// Le service marche, mais aucun pourcentage n'est lisible (clé API, Cursor, Vibe) :
    /// l'anneau montre la consommation de la semaine à la place.
    case noLimits(String)
    case unavailable(String)

    var usage: Usage? {
        if case .ok(let u) = self { return u }
        return nil
    }

    var isNoLimits: Bool {
        if case .noLimits = self { return true }
        return false
    }
}

enum RingMetric: String, CaseIterable, Identifiable {
    case short, long, highest
    var id: String { rawValue }
    var label: String {
        switch self {
        case .short: return tr("Fenêtre courte (5 h)")
        case .long: return tr("Fenêtre hebdomadaire")
        case .highest: return tr("La plus consommée des deux")
        }
    }
    /// Libellé court de la pastille du panneau.
    var chip: String {
        switch self {
        case .short: return tr("5 h")
        case .long: return tr("7 j")
        case .highest: return "max"
        }
    }
    /// Bascule de la pastille : 5 h et 7 j s'échangent ; « la plus consommée » repasse à 5 h.
    var toggled: RingMetric { self == .short ? .long : .short }
}

/// Ce que montre le panneau quand la souris est ailleurs.
enum RestStyle: String, CaseIterable, Identifiable {
    case full, narrow, hidden
    var id: String { rawValue }
    var label: String {
        switch self {
        case .full: return tr("Complet")
        case .narrow: return tr("Étroit")
        case .hidden: return tr("Rentré")
        }
    }
}

enum DockEdge: String, CaseIterable, Identifiable {
    case right, left, top
    var id: String { rawValue }
    var label: String {
        switch self {
        case .right: return tr("Droite")
        case .left: return tr("Gauche")
        case .top: return tr("Haut")
        }
    }
}

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt32(s, radix: 16) ?? 0xFFFFFF
        self.init(.sRGB,
                  red: Double((v >> 16) & 0xFF) / 255,
                  green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255)
    }

    var hexString: String {
        let ns = NSColor(self).usingColorSpace(.sRGB) ?? .white
        return String(format: "#%02X%02X%02X",
                      Int(round(ns.redComponent * 255)),
                      Int(round(ns.greenComponent * 255)),
                      Int(round(ns.blueComponent * 255)))
    }
}

// MARK: - Langue

/// Texte affiché, dans la langue de l'app. La clé est le texte français ; les traductions sont dans
/// `Resources/<langue>.lproj/Localizable.strings` (`Text("…")` de SwiftUI y va tout seul).
func tr(_ text: String.LocalizationValue) -> String { String(localized: text) }

// MARK: - Formatage

enum Fmt {
    /// Langue choisie par macOS parmi celles de l'app (réglable par app dans Réglages Système).
    /// Sans fichier de traduction (programme lancé hors du paquet), les textes restent en français : les dates aussi.
    static let french = Bundle.main.path(forResource: "en", ofType: "lproj") == nil || Bundle.main.preferredLocalizations.first?.hasPrefix("fr") == true
    static let locale = Locale(identifier: french ? "fr_FR" : "en_US")
    static let nbsp = "\u{202F}"

    static func percent(_ v: Double) -> String {
        "\(Int(v.rounded()))\(french ? nbsp : "")%"
    }

    /// Pourcentage d'un quota : « 100 % » seulement quand il est vraiment atteint.
    static func used(_ v: Double) -> String { percent(v < 100 ? min(v, 99) : v) }

    /// « 2 h 10 », « 38 min », « 3 j 4 h »
    static func countdown(to date: Date, from now: Date = Date()) -> String {
        let s = max(0, Int(date.timeIntervalSince(now)))
        let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60
        if d > 0 { return h > 0 ? tr("\(d) j \(h) h") : tr("\(d) j") }
        if h > 0 { return m > 0 ? tr("\(h) h \(String(format: "%02d", m))") : tr("\(h) h") }
        return tr("\(max(m, 1)) min")
    }

    static func age(of date: Date, now: Date = Date()) -> String {
        let s = Int(now.timeIntervalSince(date))
        if s < 60 { return tr("à l'instant") }
        if s < 3600 { return tr("il y a \(s / 60) min") }
        if s < 86400 { return tr("il y a \(s / 3600) h") }
        return tr("il y a \(s / 86400) j")
    }

    /// Texte à dire : « 5 h » devient « 5 heures », « 1 h 11 » « 1 heure 11 ». VoiceOver épelle les abréviations.
    static func aloud(_ text: String) -> String {
        let units = french ? ["h": "heure", "j": "jour", "min": "minute"] : ["h": "hour", "d": "day", "min": "minute"]
        var words = text.replacingOccurrences(of: "≈", with: french ? "environ " : "about ").components(separatedBy: " ")
        for i in words.indices.dropFirst() {
            let tail = words[i].drop { $0.isLetter }
            guard let n = Int(words[i - 1]), let u = units[String(words[i].prefix { $0.isLetter })], tail.allSatisfy(\.isPunctuation) else { continue }
            words[i] = u + (n > 1 ? "s" : "") + tail
        }
        return words.joined(separator: " ")
    }

    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Fmt.locale
        f.dateFormat = "HH:mm"
        return f
    }()

    static let dayClock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Fmt.locale
        f.dateFormat = "EEE HH:mm"
        return f
    }()

    /// « aujourd'hui », « demain », « vers jeudi », « vers le 28 » : le jour d'une projection, sans heure.
    static func roughDay(_ date: Date, from now: Date = Date()) -> String {
        let c = Calendar.current
        let days = c.dateComponents([.day], from: c.startOfDay(for: now), to: c.startOfDay(for: date)).day ?? 0
        if days <= 0 { return tr("aujourd'hui") }
        if days == 1 { return tr("demain") }
        return days < 7 ? tr("vers \(weekday.string(from: date))") : tr("vers le \(c.component(.day, from: date))")
    }

    private static let weekday: DateFormatter = {
        let f = DateFormatter()
        f.locale = Fmt.locale
        f.dateFormat = "EEEE"
        return f
    }()

    static func resetMoment(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? clock.string(from: date) : dayClock.string(from: date)
    }
}
