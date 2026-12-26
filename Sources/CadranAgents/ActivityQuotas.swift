import SwiftUI

/// Ce que détaille la page quand elle parle de quotas : un quota, et l'une de ses fenêtres.
struct QuotaFocus {
    let kind: QuotaHistory.Kind
    /// Ceux qui ont cette sorte de fenêtre, dans l'ordre du panneau.
    let quotas: [UsageStore.Quota]
    let chosen: UsageStore.Quota?
    /// Nil : rien n'a encore été consommé dans la fenêtre en cours.
    let span: QuotaSpan?
    let current: Bool
    let percent: Double
    /// Coût de toute la fenêtre, au tarif API ; nil : les journaux lus ne remontent pas si loin.
    let dollars: Double?

    init(_ all: [UsageStore.Quota], _ past: QuotaHistory, _ a: Activity?, period: ActivityFilter.Period, track: QuotaTrack?, window: Date?, now: Date = Date()) {
        let kind: QuotaHistory.Kind = period == .short ? .short : .long
        self.kind = kind
        let list = all.filter { $0.window(kind) != nil || !past.spans(kind, $0.track).isEmpty }
        func used(_ q: UsageStore.Quota) -> Double { q.window(kind)?.effectivePercent ?? 0 }
        let one = list.first { $0.track == track } ?? list.first { $0.track.service == track?.service } ?? list.max { used($0) < used($1) }
        quotas = list
        chosen = one
        let live = one.flatMap { past.span(kind, $0.track, at: now) }
        let picked = window.flatMap { w in one.flatMap { past.spans(kind, $0.track).first { abs($0.start.timeIntervalSince(w)) < 600 } } }
        let shown = picked ?? live
        span = shown
        current = picked == nil || picked == live
        percent = current ? one.map(used) ?? 0 : shown?.peak ?? 0
        dollars = shown.flatMap { s in a.flatMap { $0.dollars(s) } }
    }

    /// Une part de quota. `some` : il y a eu des réponses, même si le compteur n'a pas encore bougé d'un point.
    static func share(_ p: Double, some: Bool = false) -> String { (p > 0 || some) && p < 1 ? "<\(Fmt.nbsp)" + Fmt.percent(1) : Fmt.percent(p) }
}

extension ActivityBoard {
    static func sum(_ l: [Line]) -> String {
        let v = l.reduce(0) { $0 + $1.weight }
        return l.contains { $0.points != nil } ? QuotaFocus.share(v) : Fmt.roughDollars(v)
    }
}
extension ActivityBoard.Line {
    /// Part de quota ou coût, selon ce que montre la page. Rien que des modèles sans tarif : zéro serait faux.
    var figure: String {
        guard let dollars, dollars > 0 else { return tr("sans tarif") }
        return points.map { QuotaFocus.share($0, some: true) } ?? Fmt.roughDollars(dollars)
    }
    /// Ce que prend une réponse en moyenne ; cent, en part de quota, où une seule ne se verrait pas.
    var unit: String? {
        guard let points else { return perReply.map(Fmt.unitDollars) }
        return replies > 0 && points > 0 ? Fmt.finePercent(points / Double(replies) * 100) : nil
    }
}

// MARK: - Titre

/// La part consommée de la fenêtre choisie, et de quoi passer à la précédente.
struct QuotaHeadline: View {
    let focus: QuotaFocus
    let past: QuotaHistory
    /// Coût de la sélection, si un filtre la réduit.
    let board: ActivityBoard?
    let projects: [String: String]
    let sessionName: String?
    @ObservedObject var pick: ActivityPick

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(big).font(.system(size: 26, weight: .semibold).monospacedDigit()).fixedSize()
                if let d = narrowed ? board?.dollars : focus.dollars, d > 0 {
                    Text("≈ \(Fmt.roughDollars(d))").font(.system(size: 15, weight: .semibold).monospacedDigit()).fixedSize()
                }
                Text(what).foregroundStyle(.secondary).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 0) {
                step(-1, "chevron.left", tr("Fenêtre précédente"))
                step(1, "chevron.right", tr("Fenêtre suivante"))
                HelpTip(text: Text(focus.kind == .short
                    ? "Chaque barre est une fenêtre de 5 h, haute de ce qu'elle a atteint. Vive et coiffée de blanc : pleine, le service a fait attendre."
                    : pick.weekly ? "Chaque barre est une semaine de quota, haute de ce qu'elle a atteint. Vive et coiffée de blanc : épuisée avant la fin."
                    : "Chaque jour, en vif ce qu'il a consommé, en sombre ce qui l'était déjà. Le trait blanc est le temps passé depuis la remise à zéro : une barre qui le dépasse va plus vite que la semaine.")
                    + Text(verbatim: "\n\n") + Text("Le pourcentage est celui du service. En dollars, ce que la même fenêtre aurait coûté au tarif API, d'après les journaux de ce Mac.\n\nPlus bas, la part de chaque session, projet et modèle est estimée : chaque hausse du quota va aux réponses faites à ce moment-là, selon leur coût."))
            }
            .padding(.top, 6)
            Spacer(minLength: 0)
            FilterChips(slot: nil, projects: projects, sessionName: sessionName, pick: pick)
        }
        .frame(height: 34)
    }

    private var narrowed: Bool { pick.filter.project != nil || pick.filter.model != nil || pick.filter.session != nil }
    private var big: String {
        guard narrowed, let board else { return Fmt.used(focus.percent) }
        return "≈ " + QuotaFocus.share(board.points)
    }

    private var what: String {
        guard let q = focus.chosen else { return "" }
        let name = q.track.name
        guard let s = focus.span, !focus.current else {
            if focus.kind == .short { return tr("des 5 h en cours de \(name)") }
            return month(q.long?.duration) ? tr("du mois en cours de \(name)") : tr("de la semaine en cours de \(name)")
        }
        if focus.kind == .short { return tr("des 5 h de \(name), \(Self.day(s.start)) \(Fmt.clock.string(from: s.start)) à \(Fmt.clock.string(from: s.end))") }
        return month(s.reset.timeIntervalSince(s.start)) ? tr("du mois de \(name), \(Self.day(s.start)) au \(Self.day(s.end))") : tr("de la semaine de \(name), \(Self.day(s.start)) au \(Self.day(s.end))")
    }
    private func month(_ d: TimeInterval?) -> Bool { (d ?? 0) > 8 * 86400 }
    static func day(_ d: Date) -> String { d.formatted(.dateTime.day().month(.abbreviated).locale(Fmt.locale)) }

    private func step(_ n: Int, _ symbol: String, _ name: String) -> some View {
        let list = focus.chosen.map { past.spans(focus.kind, $0.track) } ?? []
        // Rien de consommé dans celle en cours : elle vient après la dernière connue.
        let here = focus.span.flatMap { s in list.firstIndex { $0.start == s.start } } ?? list.count
        let to = here + n, can = n < 0 ? list.indices.contains(to) : here < list.count && !focus.current
        return Button {
            pick.track = focus.chosen?.track
            pick.window = list.indices.contains(to) && !list[to].contains(Date()) ? list[to].start : nil
            pick.back = list.indices.contains(to) ? QuotaScale.page(of: list[to], weekly: pick.weekly && focus.kind == .long) : 0
        } label: {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: 20, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!can)
        .opacity(can ? 1 : 0.35)
        .help(name)
        .accessibilityLabel(name)
    }
}

// MARK: - Pistes

/// Le calendrier des pistes : sept jours, ou huit semaines, et une page en arrière à la fois.
struct QuotaScale: Equatable {
    let from: Date
    let to: Date
    let days: Int
    var weekly: Bool { days > 7 }

    init(weekly: Bool, back: Int, now: Date = Date()) {
        let c = Calendar.current, n = weekly ? 56 : 7, end = c.date(byAdding: .day, value: 1 - back * n, to: c.startOfDay(for: now))!
        days = n
        to = end
        from = c.date(byAdding: .day, value: -n, to: end)!
    }
    func x(_ d: Date, _ width: CGFloat) -> CGFloat { width * d.timeIntervalSince(from) / to.timeIntervalSince(from) }
    func date(_ x: CGFloat, _ width: CGFloat) -> Date { from.addingTimeInterval(to.timeIntervalSince(from) * min(1, max(0, x / max(1, width)))) }
    /// Minuit de chaque jour, bornes comprises.
    var midnights: [Date] { (0...days).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: from) } }
    func holds(_ s: QuotaSpan) -> Bool { s.start < to && s.end > from }

    /// La page où se voit la fin d'une fenêtre.
    static func page(of s: QuotaSpan, weekly: Bool, now: Date = Date()) -> Int {
        let last = min(now, s.end.addingTimeInterval(-1))
        return max(0, Int((QuotaScale(weekly: weekly, back: 0, now: now).to.timeIntervalSince(last) / 86400 / (weekly ? 56 : 7)).rounded(.down)))
    }
}

/// Ce que dit une piste, en quelques mots. À part, pour être vérifié sans fenêtre.
enum QuotaWords {
    /// Combien de fois pleine, et combien de temps : ce qui dit si le quota freine le travail.
    static func windows(_ spans: [QuotaSpan], now: Date) -> String? {
        guard !spans.isEmpty else { return nil }
        let full = spans.filter { $0.fullAt != nil }.count
        guard full > 0 else { return spans.count == 1 ? tr("1 fenêtre, jamais pleine") : tr("\(spans.count) fenêtres, jamais pleine") }
        let blocked = spans.reduce(0) { $0 + $1.blocked(until: now) }
        return tr("pleine \(full) fois sur \(spans.count), \(Fmt.countdown(to: now.addingTimeInterval(blocked), from: now)) d'attente")
    }

    /// Semaines closes : la moyenne dit si le forfait est trop grand, ou trop petit.
    static func weeks(_ spans: [QuotaSpan], now: Date) -> String? {
        let done = spans.filter { $0.end <= now }
        guard !done.isEmpty else { return nil }
        let mean = Fmt.percent(done.reduce(0) { $0 + $1.peak } / Double(done.count)), full = done.filter { $0.fullAt != nil }.count
        return full > 0 ? tr("pleine \(full) fois sur \(done.count), \(mean) en moyenne") : tr("jamais pleine, \(mean) en moyenne")
    }

    /// La semaine en cours : où elle en est par rapport au temps. Un constat ; une projection seulement au-delà du seuil déjà éprouvé.
    static func week(_ w: QuotaWindow, now: Date) -> String {
        guard let r = w.resetsAt, r > now else { return w.effectivePercent > 0 ? "" : tr("rien consommé") }
        let back = moment(r, now: now)
        if w.effectivePercent >= 100 { return tr("épuisé, retour \(back)") }
        guard let e = w.elapsed(now: now) else { return tr("retour \(back)") }
        let time = tr("\(Fmt.percent(e * 100)) du temps passé")
        if let out = w.runsOut(measured: now) { return time + ", " + tr("épuisé \(Fmt.roughDay(out)) à ce rythme") }
        return time + ", " + tr("retour \(back)")
    }

    /// Au-delà d'une semaine, un jour de la semaine ne dirait plus lequel.
    static func moment(_ d: Date, now: Date = Date()) -> String {
        d.timeIntervalSince(now) < 6.5 * 86400 ? Fmt.resetMoment(d) : tr("le \(QuotaHeadline.day(d))")
    }

    /// Ce qu'un jour a consommé : le niveau atteint le soir, et les points gagnés, remises à zéro comprises.
    static func day(_ spans: [QuotaSpan], _ from: Date, _ to: Date) -> (level: Double, gain: Double)? {
        let l = spans.filter { $0.start < to && $0.end > from }
        guard let last = l.last else { return nil }
        return (last.level(at: to), l.reduce(0) { $0 + max(0, $1.level(at: min(to, $1.end)) - $1.level(at: from)) })
    }
}

/// Une piste par quota, toutes sur le même calendrier : des pourcentages de limites différentes ne s'additionnent pas,
/// ils se comparent au même instant.
struct QuotaLanes: View {
    /// Instant sous la souris, le même pour toutes les pistes. Ici et pas dans la page : le survol ne recalcule rien d'autre.
    final class Hover: ObservableObject { @Published var date: Date? }
    @ObservedObject var prefs: Prefs
    let focus: QuotaFocus
    let past: QuotaHistory
    @ObservedObject var pick: ActivityPick
    var now = Date()
    @StateObject var hover = Hover()

    private var weekly: Bool { pick.weekly && focus.kind == .long }
    private var scale: QuotaScale { QuotaScale(weekly: weekly, back: pick.back, now: now) }
    private var tall: CGFloat { [0, 72, 72, 58, 48, 40][min(5, focus.quotas.count)] }

    var body: some View {
        let scale = scale
        VStack(alignment: .leading, spacing: 6) {
            header(scale).padding(.horizontal, 8)
            VStack(spacing: 2) { ForEach(focus.quotas) { lane($0, scale) } }
                .overlay { GeometryReader { g in cursor(scale, g.size) }.allowsHitTesting(false) }
                .onContinuousHover { p in
                    // Une seule largeur pour toutes les pistes : la leur, moins leurs marges.
                    if case .active(let at) = p { move(to: at.x) } else if hover.date != nil { hover.date = nil }
                }
                .background(GeometryReader { g in Color.clear.onAppear { width.value = g.size.width }.onChange(of: g.size.width) { _, w in width.value = w } })
            axis(scale).padding(.horizontal, Self.inset)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(panelInk))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(Access.highContrast ? 0.75 : 0)))
        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
        .foregroundStyle(.white.opacity(Access.highContrast ? 1 : 0.72))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(focus.kind == .short ? "Quotas de 5 heures" : "Quotas de la semaine")
    }

    private static let inset: CGFloat = 8
    private final class Width: ObservableObject { var value: CGFloat = 0 }
    @StateObject private var width = Width()

    private func move(to x: CGFloat) {
        let d = scale.date(x - Self.inset, width.value - 2 * Self.inset), c = Calendar.current
        // Par pas d'une heure, ou d'un jour : inutile de redessiner entre deux.
        let snap = focus.kind == .short ? c.dateInterval(of: .hour, for: d)?.start.addingTimeInterval(1800) : c.startOfDay(for: d).addingTimeInterval(12 * 3600)
        if hover.date != snap { hover.date = snap }
    }

    // MARK: En-tête et axe

    private func header(_ s: QuotaScale) -> some View {
        let oldest = focus.quotas.compactMap { past.since[$0.track] }.min()
        return HStack(spacing: 2) {
            arrow("chevron.left", weekly ? tr("Huit semaines plus tôt") : tr("Semaine précédente"), (oldest ?? now) < s.from) { pick.back += 1 }
            arrow("chevron.right", weekly ? tr("Huit semaines plus tard") : tr("Semaine suivante"), pick.back > 0) { pick.back -= 1 }
            Text(hover.date.map { d in d.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Fmt.locale)) } ?? tr("\(QuotaHeadline.day(s.from)) au \(QuotaHeadline.day(s.to.addingTimeInterval(-1)))"))
                .foregroundStyle(.white.opacity(hover.date == nil && !Access.highContrast ? 0.72 : 1))
                .padding(.leading, 4)
            Spacer(minLength: 8)
            if focus.kind == .long {
                if !pick.weekly {
                    HStack(spacing: 5) {
                        Rectangle().fill(.white).frame(width: 14, height: 1.5)
                        Text("temps passé").font(.system(size: 11, weight: .medium))
                    }
                    .padding(.trailing, 10)
                    .accessibilityHidden(true)
                }
                HStack(spacing: 2) {
                    tab(tr("Jours"), !pick.weekly) { pick.weekly = false; pick.back = 0 }
                    tab(tr("Semaines"), pick.weekly) { pick.weekly = true; pick.back = 0 }
                }
            }
        }
        .frame(height: 20)
    }

    private func arrow(_ symbol: String, _ name: String, _ can: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(can ? 0.85 : 0.25))
                .frame(width: 20, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!can).help(name).accessibilityLabel(name)
    }

    private func tab(_ name: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(name).font(.system(size: 11, weight: on ? .semibold : .medium)).foregroundStyle(.white.opacity(on || Access.highContrast ? 1 : 0.6))
                .padding(.horizontal, 8).frame(height: 20)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white.opacity(on ? 0.18 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func axis(_ s: QuotaScale) -> some View {
        let c = Calendar.current
        let marks = s.weekly ? stride(from: 0, to: 56, by: 7).map { s.midnights[$0] } : Array(s.midnights.dropLast())
        return HStack(spacing: 0) {
            ForEach(marks, id: \.self) { d in
                let today = !s.weekly && c.isDate(d, inSameDayAs: now)
                Text(s.weekly ? QuotaHeadline.day(d) : today ? tr("auj.") : d.formatted(.dateTime.weekday(.abbreviated).locale(Fmt.locale)) + (pick.back > 0 ? " \(c.component(.day, from: d))" : ""))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(today || Access.highContrast ? 1 : 0.7))
                    .frame(maxWidth: .infinity, alignment: s.weekly ? .leading : .center)
            }
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }

    /// Le jour ou l'heure visés, à travers toutes les pistes.
    @ViewBuilder private func cursor(_ s: QuotaScale, _ size: CGSize) -> some View {
        if let d = hover.date {
            let w = size.width - 2 * Self.inset
            let wide = focus.kind == .long && !s.weekly
            let a = wide ? Calendar.current.startOfDay(for: d) : d
            Rectangle().fill(.white.opacity(wide ? 0.07 : 0.4))
                .frame(width: wide ? w / 7 : 1, height: size.height)
                .offset(x: Self.inset + s.x(a, w))
        }
    }

    // MARK: Une piste

    private func lane(_ q: UsageStore.Quota, _ s: QuotaScale) -> some View {
        let on = focus.chosen?.track == q.track
        let spans = past.spans(focus.kind, q.track).filter(s.holds)
        let live = q.window(focus.kind)
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Circle().fill(prefs.color(q.track.service)).frame(width: 7, height: 7)
                Text(q.track.name).fontWeight(.semibold).foregroundStyle(.white)
                if let live { Text(Fmt.used(live.effectivePercent)).fontWeight(.semibold).foregroundStyle(.white.opacity(q.stale ? 0.6 : 1)) }
                Spacer(minLength: 8)
                Text(hover.date.map { said(spans, q.track, $0) } ?? status(q, spans, s)).truncationMode(.head)
            }
            .lineLimit(1)
            .frame(height: 18)
            LanePlot(spans: spans, scale: s, daily: focus.kind == .long && !s.weekly, color: prefs.color(q.track.service),
                     chosen: on ? focus.span?.start : nil, since: past.since[q.track], now: now, contrast: Access.highContrast)
                .equatable()
                .frame(height: tall + 14)
                .overlay {
                    // Un bouton par fenêtre, sur toute la hauteur : une barre de deux points se clique aussi.
                    GeometryReader { g in
                        ForEach(spans) { w in
                            let a = max(0, s.x(w.start, g.size.width)), b = min(g.size.width, s.x(w.end, g.size.width)), wide = max(12, b - a)
                            Button { choose(q.track, w) } label: { Color.clear.contentShape(Rectangle()) }
                                .buttonStyle(.plain)
                                .focusable(false)
                                .frame(width: wide, height: g.size.height)
                                .offset(x: (a + b - wide) / 2)
                        }
                    }
                }
        }
        .padding(.horizontal, Self.inset)
        .padding(.top, 2)
        .padding(.bottom, 5)
        .background {
            Button { choose(q.track, nil) } label: { shape.fill(.white.opacity(on ? 0.1 : 0)).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .focusable(false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(q.track.name)
        .accessibilityValue(Fmt.aloud([live.map { tr("\(Fmt.used($0.effectivePercent)) utilisés") } ?? "", status(q, spans, s)].filter { !$0.isEmpty }.joined(separator: ", ")))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { choose(q.track, nil) }
    }

    /// La fenêtre visée ; à côté des barres, le quota en cours.
    private func choose(_ t: QuotaTrack, _ s: QuotaSpan?) {
        let w = s.flatMap { $0.contains(now) ? nil : $0.start }
        // Un second clic sur la même fenêtre revient à celle en cours.
        pick.window = pick.track == t && pick.window == w ? nil : w
        pick.track = t
    }

    private func status(_ q: UsageStore.Quota, _ spans: [QuotaSpan], _ s: QuotaScale) -> String {
        let from = past.since[q.track], young = from.map { $0 > s.from.addingTimeInterval(86400) } ?? true
        let known = from.map { tr("suivi depuis \(Calendar.current.isDate($0, inSameDayAs: now) ? tr("aujourd'hui") : tr("le \(QuotaHeadline.day($0))"))") } ?? tr("pas encore suivi")
        if from.map({ $0 >= s.to }) ?? true { return known }
        if focus.kind == .long, !s.weekly, pick.back == 0, let w = q.long { return q.stale ? tr("relevé ancien") : QuotaWords.week(w, now: now) }
        let text = s.weekly ? QuotaWords.weeks(spans, now: now) : focus.kind == .short ? QuotaWords.windows(spans, now: now)
            : spans.map(\.peak).max().map { tr("pic à \(Fmt.used($0))") }
        return [text ?? (young ? nil : tr("rien consommé")), young ? known : nil].compactMap { $0 }.joined(separator: ", ")
    }

    /// Ce que la piste vaut à l'instant visé.
    private func said(_ spans: [QuotaSpan], _ t: QuotaTrack, _ d: Date) -> String {
        guard d <= now || Calendar.current.isDate(d, inSameDayAs: now) else { return "" }
        guard let since = past.since[t], since < Calendar.current.startOfDay(for: d).addingTimeInterval(86400) else { return tr("pas encore suivi") }
        if focus.kind == .long, !pick.weekly {
            let a = Calendar.current.startOfDay(for: d), b = min(now, a.addingTimeInterval(86400))
            guard let v = QuotaWords.day(spans, a, b) else { return tr("rien consommé") }
            return v.gain >= 1 ? tr("\(Fmt.used(v.level)), dont \(Fmt.percent(v.gain)) ce jour-là") : tr("\(Fmt.used(v.level)), rien ce jour-là")
        }
        guard let s = spans.last(where: { $0.contains(d) }) else { return tr("rien consommé") }
        if focus.kind == .long { return tr("\(QuotaHeadline.day(s.start)) au \(QuotaHeadline.day(s.end)) : \(Fmt.used(s.peak))") }
        let when = tr("\(Fmt.clock.string(from: s.start)) à \(Fmt.clock.string(from: s.end)) : \(Fmt.used(s.peak))")
        return s.fullAt.map { when + ", " + tr("pleine dès \(Fmt.clock.string(from: $0))") } ?? when
    }
}

/// Le dessin d'une piste. Une barre par fenêtre, large de sa durée et haute de ce qu'elle a atteint ; ou une par jour,
/// avec en vif ce que ce jour a consommé, et un trait blanc où en était le temps.
private struct LanePlot: View, Equatable {
    let spans: [QuotaSpan]
    let scale: QuotaScale
    let daily: Bool
    let color: Color
    let chosen: Date?
    let since: Date?
    let now: Date
    let contrast: Bool

    static func == (a: LanePlot, b: LanePlot) -> Bool {
        a.spans == b.spans && a.scale == b.scale && a.daily == b.daily && a.color == b.color && a.chosen == b.chosen && a.since == b.since && a.contrast == b.contrast
            // La minute ne change le dessin que d'une fraction de point.
            && abs(a.now.timeIntervalSince(b.now)) < 600
    }

    var body: some View {
        Canvas { c, size in
            let w = size.width, base = size.height - 1, tall = size.height - 15
            func y(_ p: Double) -> CGFloat { base - tall * min(100, max(0, p)) / 100 }
            // Jours, plafond, ligne de base. Pointillée : pas encore de relevé, ce qui n'est pas « rien ».
            for d in scale.midnights.dropFirst().dropLast() where !scale.weekly { rule(c, scale.x(d, w), y(100), scale.x(d, w), base, 0.08) }
            rule(c, 0, y(100), w, y(100), contrast ? 0.5 : 0.2)
            let known = min(w, max(0, since.map { scale.x($0, w) } ?? w))
            if known > 0 { rule(c, 0, base, known, base, 0.3, dash: [2, 4]) }
            if known < w { rule(c, known, base, w, base, contrast ? 0.7 : 0.32) }
            if daily { days(c, w, y, base) } else { windows(c, w, y, base) }
        }
        .accessibilityHidden(true)
    }

    private func rule(_ c: GraphicsContext, _ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ o: Double, dash: [CGFloat] = []) {
        var p = Path(); p.move(to: CGPoint(x: x1, y: y1)); p.addLine(to: CGPoint(x: x2, y: y2))
        c.stroke(p, with: .color(.white.opacity(o)), style: StrokeStyle(lineWidth: 1, dash: dash))
    }

    private func bar(_ x: CGFloat, _ w: CGFloat, _ top: CGFloat, _ base: CGFloat, _ r: CGFloat) -> Path {
        let h = max(1.5, base - top), k = min(r, h, w / 2)
        return UnevenRoundedRectangle(topLeadingRadius: k, topTrailingRadius: k).path(in: CGRect(x: x, y: base - h, width: w, height: h))
    }

    private func windows(_ c: GraphicsContext, _ w: CGFloat, _ y: (Double) -> CGFloat, _ base: CGFloat) {
        let labels = scale.weekly
        for s in spans {
            // Celle en cours s'arrête à maintenant.
            let a = max(0, scale.x(s.start, w)), b = min(w, scale.x(min(s.end, scale.weekly ? max(now, s.start.addingTimeInterval(86400)) : s.end), w))
            let wide = max(2, b - a - 2), full = s.fullAt != nil, top = y(s.peak)
            let p = bar(a + 1, wide, top, base, 3)
            c.fill(p, with: .color(color.opacity(full || contrast ? 1 : 0.62)))
            // Plafond touché : un trait blanc, pour ne pas le dire par la seule couleur.
            if full { c.fill(Path(CGRect(x: a + 1, y: top - 1, width: wide, height: 2)), with: .color(.white)) }
            if s.start == chosen { c.stroke(bar(a - 0.5, wide + 3, top - 2.5, base + 0.5, 4), with: .color(.white), lineWidth: 1.5) }
            if labels, wide > 26 { text(c, Fmt.used(s.peak), (a + b) / 2, top, s.start == chosen || full) }
        }
    }

    private func days(_ c: GraphicsContext, _ w: CGFloat, _ y: (Double) -> CGFloat, _ base: CGFloat) {
        let marks = scale.midnights
        for (a, b) in zip(marks, marks.dropFirst()) where a <= now {
            for s in spans where s.start < b && s.end > a {
                // Une remise à zéro au milieu du jour le coupe en deux, à sa place.
                let from = max(a, s.start), to = min(b, s.end), seen = min(to, now)
                guard seen > from else { continue }
                let left = scale.x(from, w), right = scale.x(to, w), wide = min(34, right - left - 6)
                guard wide > 1 else { continue }
                let x = (left + right - wide) / 2, before = s.level(at: from), after = s.level(at: seen)
                if after > 0 {
                    if before > 0 { c.fill(bar(x, wide, y(before) + (after > before ? 1 : 0), base, after > before ? 0 : 3), with: .color(color.opacity(contrast ? 0.55 : 0.36))) }
                    if after > before { c.fill(bar(x, wide, y(after), before > 0 ? y(before) - 1 : base, 3), with: .color(color)) }
                    if after >= 100 { c.fill(Path(CGRect(x: x, y: y(100) - 1, width: wide, height: 2)), with: .color(.white)) }
                }
                let time = min(1, seen.timeIntervalSince(s.start) / s.reset.timeIntervalSince(s.start)) * 100
                c.fill(Path(CGRect(x: x - 4, y: y(time) - 0.75, width: wide + 8, height: 1.5)), with: .color(.white.opacity(0.9)))
                if after - before >= 1, wide >= 20 { text(c, "+" + Fmt.percent(after - before), (left + right) / 2,
                                                               // Entre la barre et le trait s'il y a la place, sinon au-dessus des deux.
                                                               y(after) - y(time) >= 18 ? y(after) : min(y(after), y(time)), s.start == chosen) }
            }
        }
    }

    private func text(_ c: GraphicsContext, _ t: String, _ x: CGFloat, _ top: CGFloat, _ strong: Bool) {
        let label = c.resolve(Text(t).font(.system(size: 10.5, weight: .semibold).monospacedDigit()).foregroundColor(.white.opacity(strong || contrast ? 1 : 0.8)))
        let size = label.measure(in: CGSize(width: 80, height: 20)), at = CGPoint(x: x, y: max(6, top - 8))
        // La ligne des 100 % s'arrête autour du chiffre au lieu de le barrer.
        var hole = c
        hole.blendMode = .destinationOut
        hole.fill(Path(CGRect(x: x - size.width / 2 - 3, y: at.y - 5, width: size.width + 6, height: 10)), with: .color(.black))
        c.draw(label, at: at)
    }
}

// MARK: - Marge

/// Où lancer la suite : ce qu'il reste à chaque quota, du plus libre au plus entamé.
struct QuotaMargins: View {
    struct Line: Identifiable, Equatable {
        let track: QuotaTrack
        let left: Double
        let reset: Date?
        /// Rien ne passe avant cette heure.
        let back: Date?
        var id: QuotaTrack { track }
    }
    @ObservedObject var prefs: Prefs
    let lines: [Line]
    let chosen: QuotaTrack?
    @ObservedObject var pick: ActivityPick

    static func lines(_ quotas: [UsageStore.Quota], now: Date = Date()) -> [Line] {
        quotas.compactMap { q -> Line? in
            guard !q.stale, let w = q.long ?? q.short else { return nil }
            let used = w.effectivePercent
            // Un seul quota épuisé suffit à bloquer : c'est le dernier revenu qui libère.
            let back = [q.short, q.long].compactMap { $0 }.filter { $0.effectivePercent >= 100 }.compactMap(\.resetsAt).max()
            return Line(track: q.track, left: 100 - used, reset: w.resetsAt.flatMap { $0 > now ? $0 : nil }, back: back)
        }
        .sorted { ($0.back == nil ? 1 : 0, $0.left) > ($1.back == nil ? 1 : 0, $1.left) }
    }

    var body: some View {
        if !lines.isEmpty {
            SettingGroup(title: Text("Marge restante"), help: Text("Ce qu'il reste de la semaine, du plus libre au plus entamé : de quoi choisir où lancer la suite. Au milieu, le temps pour t'en servir : ce qui reste à la remise à zéro est perdu.\n\nUn service dont les 5 h sont pleines passe à la fin de la liste, avec le temps avant son retour.")) {
                ForEach(lines) { l in
                    FacetRow(name: l.track.shortName, middle: l.back.map { tr("retour \(Fmt.countdown(to: $0))") } ?? l.reset.map { Fmt.countdown(to: $0) },
                             value: Fmt.percent(l.left), share: l.back == nil ? l.left / 100 : 0, on: chosen == l.track, dim: l.back != nil,
                             tile: AnyView(ServiceTile(id: l.track.service, color: prefs.color(l.track.service))),
                             help: l.reset.map { tr("\(l.track.name) : remise à zéro \(QuotaWords.moment($0))") }) {
                        pick.track = l.track
                        pick.window = nil
                    }
                }
            }
        }
    }
}
