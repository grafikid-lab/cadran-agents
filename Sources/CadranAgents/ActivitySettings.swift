import SwiftUI

/// Tableau de bord : les sessions, leur consommation, leurs modèles. À droite, de quoi filtrer ; tout clic y change
/// le total, le dessin et la liste des sessions.
struct ActivitySettings: View {
    @ObservedObject var prefs: Prefs
    @ObservedObject var store: UsageStore
    @ObservedObject var activity: ActivityStore = .shared
    @ObservedObject var live: SessionStore = .shared
    @ObservedObject var pick: ActivityPick = ActivityStore.shared.pick
    @StateObject private var memo = Memo()

    /// Le calcul de la semaine ne se refait que si elle ou le filtre a changé, pas à chaque état de session.
    private final class Memo: ObservableObject {
        private var key: (Activity, ActivityFilter, QuotaSpan?)?
        private var last: ActivityBoard?
        func board(_ a: Activity, _ f: ActivityFilter, _ s: QuotaSpan?) -> ActivityBoard {
            if let key, let last, key.1 == f, key.2 == s, key.0 == a { return last }
            let b = ActivityBoard(a, f, span: s)
            key = (a, f, s); last = b
            return b
        }
    }

    var body: some View {
        let a = activity.week, period = pick.filter.period
        let quotas = period.isQuota ? store.quotas(activity.past) : []
        let focus = period.isQuota ? QuotaFocus(quotas, activity.past, a, period: period, track: pick.track, window: pick.window) : nil
        // Trente jours, ou une fenêtre d'avant la semaine : la suite des journaux se lit à la demande.
        let deep = period == .month || (focus?.span).map { s in a.map { s.start < $0.now.addingTimeInterval(-7 * 86400 - 60) } ?? false } == true
        let short = deep && (a?.today ?? 30) < 30
        let board = a.map { memo.board($0, pick.filter, focus?.span) }
        let names = projectNames(a)
        Group {
            if let focus {
                quotaPage(focus, quotas, a, board, names, waiting: a == nil || short)
            } else if short {
                reading(tr("Lecture de trente jours de journaux…"))
            } else if let a, let board, !a.cells.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    ActivityHeadline(activity: a, board: board, projects: names, sessionName: sessionName(a), pick: pick)
                    HStack(alignment: .top, spacing: 30) {
                        VStack(alignment: .leading, spacing: 26) {
                            VStack(alignment: .leading, spacing: 12) {
                                ActivityChart(prefs: prefs, board: board, pick: pick)
                                if board.dollars > 0 { CostParts(board: board) }
                            }
                            sessions(a, board, names)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .leading, spacing: 26) {
                            ServiceFacets(prefs: prefs, store: store, activity: a, board: board, pick: pick)
                            projects(a, board, names)
                            ModelFacets(board: board, pick: pick)
                        }
                        .frame(width: 250)
                    }
                }
                missing(a, board)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    if a == nil {
                        reading(tr("Lecture des journaux de ce Mac…"))
                    } else {
                        Text("Rien à compter ces sept derniers jours").font(.headline)
                        Text("Le détail vient des journaux que Codex, Claude Code, Cursor et Antigravity tiennent sur ce Mac. Il apparaît après la première réponse d'un de ces services affichés dans le panneau.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 520, alignment: .leading)
                    }
                }
                // Les sessions ouvertes n'attendent pas la lecture des journaux.
                if !live.sessions.isEmpty { sessions(a, nil, names) }
                if let a { missing(a, nil) }
            }
        }
        .background(PageWatch { activity.watch($0) })
        .onExitCommand { pick.filter.clear(); pick.window = nil }
        .onChange(of: deep, initial: true) { _, on in activity.need(month: on) }
    }

    private func reading(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text).foregroundStyle(.secondary)
        }
    }

    // MARK: Quotas

    /// À gauche, chaque quota dans le temps, puis ce qui a rempli la fenêtre choisie ; à droite, où il reste de la place.
    @ViewBuilder private func quotaPage(_ q: QuotaFocus, _ quotas: [UsageStore.Quota], _ a: Activity?, _ board: ActivityBoard?, _ names: [String: String], waiting: Bool) -> some View {
        if q.quotas.isEmpty {
            Text("Aucun service affiché dans le panneau n'a ce quota.").foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                QuotaHeadline(focus: q, past: activity.past, board: board, projects: names, sessionName: a.flatMap(sessionName), pick: pick)
                HStack(alignment: .top, spacing: 30) {
                    VStack(alignment: .leading, spacing: 26) {
                        VStack(alignment: .leading, spacing: 12) {
                            QuotaLanes(prefs: prefs, focus: q, past: activity.past, pick: pick)
                            if !waiting, let board, board.dollars > 0 { CostParts(board: board) }
                        }
                        if waiting {
                            reading(tr("Lecture des journaux de ce Mac…"))
                        } else if q.span != nil, q.dollars == nil {
                            Text("Le détail d'une fenêtre se lit dans les journaux des trente derniers jours. Celle-ci est plus ancienne.")
                                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        } else {
                            sessions(a, board, names)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 26) {
                        QuotaMargins(prefs: prefs, lines: QuotaMargins.lines(quotas), chosen: q.chosen?.track, pick: pick)
                        if !waiting, let a, let board, q.dollars != nil {
                            projects(a, board, names)
                            ModelFacets(board: board, pick: pick)
                        }
                    }
                    .frame(width: 250)
                }
            }
        }
    }

    // MARK: Projets

    /// Nom affiché de chaque dossier. Masqués, ils gardent le même numéro quel que soit le filtre.
    private func projectNames(_ a: Activity?) -> [String: String] {
        let folders = Set((a.map { $0.sessions.values.compactMap(\.project) } ?? []) + live.all.compactMap { $0.folder.map(Activity.root) })
        guard prefs.hideSessionNames else { return Activity.names(folders) }
        let first = a.map { ActivityBoard($0, ActivityFilter()).projects.map(\.id) } ?? []
        let order = first.filter { !$0.isEmpty } + folders.subtracting(first).sorted()
        return Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, tr("Projet \($0 + 1)")) })
    }

    private func projects(_ a: Activity, _ b: ActivityBoard, _ names: [String: String]) -> some View {
        let lines = b.projects, most = lines.first?.weight ?? 0
        // Le choix reste visible, même loin dans la liste.
        let head = lines.prefix(lines.count <= pick.projectsShown + 1 ? lines.count : pick.projectsShown)
        let far = lines.dropFirst(head.count).first { $0.id == pick.filter.project }
        let rest = lines.dropFirst(head.count).filter { $0.id != far?.id }
        return SettingGroup(title: Text("Projets"), help: Text("Le dossier où chaque session a commencé. Les copies de travail Git comptent avec leur dépôt, les sous-agents avec la session qui les a lancés.")) {
            if lines.isEmpty { Text("Rien dans cette sélection.").foregroundStyle(.secondary) }
            ForEach(Array(head) + (far.map { [$0] } ?? [])) { l in
                FacetRow(name: l.id.isEmpty ? tr("Sans dossier") : names[l.id] ?? l.id,
                         middle: l.points == nil || l.dollars == 0 ? nil : Fmt.roughDollars(l.dollars ?? 0),
                         value: l.figure, share: most > 0 ? l.weight / most : 0,
                         on: pick.filter.project == l.id, dim: pick.filter.project != nil && pick.filter.project != l.id,
                         help: prefs.hideSessionNames || l.id.isEmpty ? nil : (l.id as NSString).abbreviatingWithTildeInPath) { pick.toggle(\.project, l.id) }
                    .contextMenu {
                        if !l.id.isEmpty, !prefs.hideSessionNames {
                            Button("Afficher dans le Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: l.id) }
                            Button("Copier le chemin") { activity.copy(l.id) }
                        }
                    }
            }
            if !rest.isEmpty {
                MoreRow(title: rest.count == 1 ? tr("1 autre projet") : tr("\(rest.count) autres projets"), value: ActivityBoard.sum(rest)) {
                    pick.projectsShown += ActivityPick.moreStep
                }
            } else if lines.count > ActivityPick.lineStep + 1 {
                MoreRow(title: tr("Réduire"), up: true) { pick.projectsShown = ActivityPick.lineStep }
            }
            if pick.filter.count == 0, b.away >= 1 {
                HStack(spacing: 5) {
                    Text("Sans trace ici").foregroundStyle(.secondary)
                    HelpTip(text: Text("Le quota a monté pendant qu'aucune session de ce Mac ne répondait : le web, le téléphone ou un autre ordinateur."))
                    Spacer(minLength: 4)
                    Text(QuotaFocus.share(b.away)).fontWeight(.medium).monospacedDigit()
                }
                .frame(height: 26)
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: Sessions

    private func sessionName(_ a: Activity) -> String? {
        guard let id = pick.filter.session else { return nil }
        return SessionLine.name(id, a.sessions[id], live.all.first { $0.id == id }, activity.book, hide: prefs.hideSessionNames)
    }

    private func lines(_ a: Activity?, _ b: ActivityBoard?, _ names: [String: String], openOnly: Bool) -> [SessionLine] {
        var f = pick.filter
        if let b { f.slot = b.slot }
        return SessionLine.list(a, b, f, open: live.sessions, all: live.all, openOnly: openOnly, sort: pick.sort ?? .usual(openOnly), book: activity.book,
                                projects: names, hide: prefs.hideSessionNames)
    }

    private func sessions(_ a: Activity?, _ b: ActivityBoard?, _ names: [String: String]) -> some View {
        let open = lines(a, b, names, openOnly: true)
        let openOnly = b == nil || (pick.openOnly ?? !open.isEmpty)
        let all = b == nil ? open : lines(a, b, names, openOnly: false)
        return SessionTable(lines: openOnly ? open : all, open: open.count, total: b == nil ? nil : all.count, openOnly: openOnly,
                            prefs: prefs, activity: activity, live: live, pick: pick)
    }

    // MARK: Ce qui manque

    /// Ce que les totaux ne comptent pas, dit franchement.
    @ViewBuilder private func missing(_ a: Activity, _ b: ActivityBoard?) -> some View {
        let silent = [ProviderID.copilot, .vibe].filter { prefs.activeProviders.contains($0) }.map(\.name)
        let removed = ProviderID.allCases.filter { $0.hasCostEstimate && !prefs.activeProviders.contains($0) && ServiceFinder.found($0) }.map(\.name)
        if !silent.isEmpty || !removed.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                if !silent.isEmpty { SettingNote(text: Text("Hors du total, faute de tarif ou de tokens lisibles : \(silent.formatted(.list(type: .and).locale(Fmt.locale))).")) }
                if !removed.isEmpty { SettingNote(text: Text("Hors du total, car retirés du panneau : \(removed.formatted(.list(type: .and).locale(Fmt.locale))).")) }
            }
        }
    }
}

// MARK: - Période et total

/// Deux questions, deux groupes, sur la ligne du titre : combien ça aurait coûté, en dollars, et où en sont les quotas, en pour cent.
struct ActivityPeriods: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var pick: ActivityPick = ActivityStore.shared.pick
    @ObservedObject var activity: ActivityStore = .shared

    var body: some View {
        // Aucun service n'annonce de fenêtre (clé API) : les quotas n'ont pas de sens.
        let quotas = store.quotas(activity.past), short = quotas.contains { $0.short != nil }, long = quotas.compactMap(\.long)
        HStack(spacing: 14) {
            if activity.week?.cells.isEmpty == false || pick.filter.period.isQuota {
                group(tr("Consommation"), [Choice(.today, tr("Aujourd'hui")), Choice(.week, tr("7 jours")), Choice(.month, tr("30 jours"))])
            }
            if short || !long.isEmpty {
                // Copilot et Cursor comptent au mois.
                let monthly = !long.isEmpty && long.allSatisfy { ($0.duration ?? 0) > 8 * 86400 }
                group(tr("Quotas"), (short ? [Choice(.short, tr("5 h"), spoken: tr("Quota de 5 heures"))] : [])
                    + (long.isEmpty ? [] : [Choice(.long, monthly ? tr("Mois") : tr("7 j"), spoken: monthly ? tr("Quota du mois") : tr("Quota de 7 jours"))]))
            }
        }
    }

    private func group(_ name: String, _ choices: [Choice<ActivityFilter.Period>]) -> some View {
        HStack(spacing: 7) {
            Text(name).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize().accessibilityHidden(true)
            Segments(name: name, selection: Binding(get: { pick.filter.period }, set: { pick.period($0) }), choices: choices)
        }
    }
}

/// Le total de la sélection, ce qu'elle couvre, et de quoi en retirer chaque filtre.
private struct ActivityHeadline: View {
    let activity: Activity
    let board: ActivityBoard
    let projects: [String: String]
    let sessionName: String?
    @ObservedObject var pick: ActivityPick

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                // Rien que des modèles sans tarif : zéro dollar serait faux.
                Text(board.dollars == 0 && !board.unpriced.isEmpty ? tr("Sans tarif") : "≈ \(Fmt.roughDollars(board.dollars))")
                    .font(.system(size: 26, weight: .semibold).monospacedDigit())
                    .fixedSize()
                Text(when + (board.unpriced.isEmpty || board.dollars == 0 ? "" : tr(", partiel"))).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                HelpTip(text: Text(help))
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            FilterChips(slot: board.slot, projects: projects, sessionName: sessionName, pick: pick)
        }
        .frame(height: 34)
    }

    private var help: String {
        var t = tr("Tokens lus dans les journaux de ce Mac, au tarif API public. C'est un ordre de grandeur pour comparer tes sessions, tes projets et tes modèles : un forfait ne facture pas ce montant.")
        if !board.unpriced.isEmpty { t += "\n\n" + tr("Sans tarif public, donc hors du total : \(board.unpriced.joined(separator: ", ")).") }
        return t
    }

    private var when: String {
        // Une colonne choisie : c'est d'elle seule que parle le total.
        if let s = board.slot { return ActivityChart.spoken(s, hourly: pick.filter.period == .today) }
        switch pick.filter.period {
        case .today: return tr("aujourd'hui")
        case .month: return tr("en trente jours")
        default: return tr("en sept jours")
        }
    }
}

/// Un filtre par pastille, à retirer d'un clic. Les noms se serrent avant de se résumer.
struct FilterChips: View {
    let slot: Date?
    let projects: [String: String]
    let sessionName: String?
    @ObservedObject var pick: ActivityPick

    var body: some View {
        ViewThatFits(in: .horizontal) {
            chips(width: 170)
            chips(width: 104)
            if pick.filter.count > 1 { clear(tr("Retirer \(pick.filter.count) filtres")) } else { chips(width: 60) }
        }
    }

    private func chips(width: CGFloat) -> some View {
        let f = pick.filter
        return HStack(spacing: 6) {
            if let s = slot { chip(ActivityChart.spoken(s, hourly: f.period == .today), width) { pick.filter.slot = nil } }
            if let s = f.service { chip(s.name, width) { pick.filter.service = nil } }
            if let p = f.project { chip(p.isEmpty ? tr("Sans dossier") : projects[p] ?? tr("1 projet"), width) { pick.filter.project = nil } }
            if let m = f.model { chip(ModelName.short(m), width) { pick.filter.model = nil } }
            if f.session != nil { chip(sessionName ?? tr("1 session"), width) { pick.filter.session = nil } }
            if f.count > 1 { clear(tr("Tout voir")) }
        }
    }

    private func clear(_ title: String) -> some View {
        Button(title) { pick.filter.clear() }.controlSize(.small).fixedSize()
    }

    private func chip(_ name: String, _ width: CGFloat, _ remove: @escaping () -> Void) -> some View {
        Button(action: remove) {
            HStack(spacing: 5) {
                Text(name).lineLimit(1).truncationMode(.middle)
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 9)
            .frame(height: 24)
            .frame(maxWidth: width)
            .fixedSize(horizontal: true, vertical: false)
            .background(Capsule().fill(Color.primary.opacity(Access.highContrast ? 0.18 : 0.08)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel("Retirer le filtre \(name)")
    }
}

// MARK: - Dessin

/// Des colonnes sur l'encre du panneau : les couleurs des anneaux y gardent leur contraste, en clair comme en sombre.
/// Des jours, ou des heures quand la période tient dans une journée.
struct ActivityChart: View {
    /// Colonne sous la souris. Ici et pas dans la page : la survoler ne recalcule rien d'autre.
    final class Hover: ObservableObject { @Published var slot: Date? }
    @Environment(\.accessibilityReduceMotion) private var still
    @ObservedObject var prefs: Prefs
    let board: ActivityBoard
    @ObservedObject var pick: ActivityPick
    @StateObject private var hover = Hover()
    private static let height: CGFloat = 96

    var body: some View {
        let slots = board.slots
        let top = slots.map(\.dollars).max() ?? 0
        let chosen = board.slot
        let focus = hover.slot ?? chosen
        VStack(alignment: .leading, spacing: 8) {
            readout(slots.first { $0.id == focus }).padding(.horizontal, 8)
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(Array(slots.enumerated()), id: \.element.id) { i, s in
                    Button { pick.toggle(\.slot, s.id) } label: {
                        VStack(spacing: 5) {
                            Spacer(minLength: 0)
                            Text(amount(s.dollars))
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.white.opacity(s.id == focus || s.dollars == top || Access.highContrast ? 1 : 0.72))
                                .fixedSize()
                                // Une heure est trop étroite pour son montant : le plus fort, et celle qu'on vise.
                                .opacity(s.dollars > 0 && (slots.count <= 8 || s.id == focus || (focus == nil && s.dollars == top)) ? 1 : 0)
                                .frame(width: 1)
                            column(s, top, wide: slots.count <= 8)
                            Rectangle().fill(.white.opacity(0.22)).frame(height: 1).padding(.top, -5)
                            Text(axis(s, i, slots.count))
                                .font(.system(size: 11, weight: s.id == chosen ? .bold : .medium))
                                .foregroundStyle(.white.opacity(s.id == focus || (s.today && s.hour == nil) || Access.highContrast ? 1 : 0.7))
                                .fixedSize()
                                .frame(width: 1, height: 14)
                        }
                        .frame(maxWidth: .infinity)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white.opacity(s.id == hover.slot ? 0.07 : 0)).padding(.vertical, -4))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .opacity(focus == nil || focus == s.id ? 1 : 0.5)
                    .onHover { inside in
                        if inside { hover.slot = s.id } else if hover.slot == s.id { hover.slot = nil }
                    }
                    .accessibilityLabel(spoken(s))
                    .accessibilityAddTraits(s.id == chosen ? .isSelected : [])
                }
            }
            .frame(height: Self.height + 46)
        }
        .animation(.easeOut(duration: 0.12), value: focus)
        .animation(still ? nil : .easeOut(duration: 0.25), value: board.slots)
        .padding(.horizontal, 10)
        .padding(.top, 12)
        .padding(.bottom, 12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(panelInk))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(Access.highContrast ? 0.75 : 0)))
        // Flèches : la colonne d'à côté.
        .onMoveCommand { d in
            guard let i = slots.firstIndex(where: { $0.id == chosen }) else { if d == .left || d == .right { pick.filter.slot = slots.last?.id }; return }
            if d == .left, i > 0 { pick.filter.slot = slots[i - 1].id }
            if d == .right, i + 1 < slots.count { pick.filter.slot = slots[i + 1].id }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(slots.first?.hour == nil ? "Coût par jour" : "Coût par heure")
    }

    /// La colonne visée, service par service ; sinon le rythme, sur les seuls jours ou heures où il s'est passé quelque chose.
    @ViewBuilder private func readout(_ s: ActivityBoard.Slot?) -> some View {
        HStack(spacing: 14) {
            if let s {
                Text(Self.spoken(s.id, hourly: s.hour != nil)).foregroundStyle(.white)
                let parts = ProviderID.allCases.compactMap { id in s.parts[id].map { (id, $0) } }.filter { $0.1 > 0 }
                if parts.isEmpty { Text("rien") }
                ForEach(parts, id: \.0) { id, v in
                    HStack(spacing: 5) {
                        Circle().fill(prefs.color(id)).frame(width: 7, height: 7)
                        Text(parts.count > 4 ? Fmt.compactDollars(v) : "\(id.name) \(Fmt.roughDollars(v))")
                    }
                }
            } else {
                let busy = board.slots.filter { $0.dollars > 0 }
                let mean = busy.isEmpty ? 0 : busy.reduce(0) { $0 + $1.dollars } / Double(busy.count)
                Text(busy.isEmpty ? (board.unpriced.isEmpty ? tr("Rien dans cette sélection.") : tr("Aucun tarif public pour ce modèle : pas de coût à dessiner.")) : board.slots.first?.hour == nil
                     ? tr("\(Fmt.roughDollars(mean)) par jour d'activité") : tr("\(Fmt.roughDollars(mean)) par heure d'activité"))
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
        .foregroundStyle(.white.opacity(Access.highContrast ? 1 : 0.72))
        .lineLimit(1)
        .frame(height: 16)
        .accessibilityHidden(true)
    }

    private func column(_ s: ActivityBoard.Slot, _ top: Double, wide: Bool) -> some View {
        let parts = ProviderID.allCases.compactMap { id in s.parts[id].map { (id: id, dollars: $0) } }.filter { $0.dollars > 0 }
        let scale = top > 0 ? Self.height / top : 0, r: CGFloat = wide ? 4 : 2.5
        return VStack(spacing: 2) {
            // Du bas vers le haut dans l'ordre du panneau : la première couleur reste sur la ligne de base.
            ForEach(parts.reversed(), id: \.id) { p in
                let first = p.id == parts.last?.id, h = max(2, p.dollars * scale - (first ? 0 : 2))
                UnevenRoundedRectangle(topLeadingRadius: first ? min(r, h) : 0, topTrailingRadius: first ? min(r, h) : 0)
                    .fill(prefs.color(p.id))
                    .frame(width: wide ? 34 : 12, height: h)
                    .overlay {
                        // « Différencier sans couleur » : la marque du service dans sa part.
                        if Access.shapes, wide, h >= 18 {
                            ProviderMark(id: p.id).frame(width: 10, height: 10).padding(3).background(Circle().fill(panelInk))
                        }
                    }
            }
        }
    }

    private func axis(_ s: ActivityBoard.Slot, _ i: Int, _ n: Int) -> String {
        guard let h = s.hour else {
            if s.today { return tr("auj.") }
            guard n > 8 else { return s.id.formatted(.dateTime.weekday(.abbreviated).locale(Fmt.locale)) }
            // Un mois : chaque lundi, sauf trop près d'aujourd'hui.
            return Calendar.current.component(.weekday, from: s.id) == 2 && i < n - 2 ? QuotaHeadline.day(s.id) : ""
        }
        return n <= 8 || h % 3 == 0 ? Self.clock(h) : ""
    }
    private func amount(_ v: Double) -> String { v < 10 ? Fmt.dollars(v) : Fmt.compactDollars(v) }

    static func clock(_ h: Int) -> String { Fmt.french ? "\(h)\(Fmt.nbsp)h" : h == 0 ? "12am" : h < 12 ? "\(h)am" : h == 12 ? "12pm" : "\(h - 12)pm" }
    static func spoken(_ d: Date, hourly: Bool) -> String {
        guard hourly else { return d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(Fmt.locale)) }
        let c = Calendar.current, h = clock(c.component(.hour, from: d))
        return c.isDateInToday(d) ? h : d.formatted(.dateTime.weekday(.abbreviated).locale(Fmt.locale)) + " " + h
    }
    private func spoken(_ s: ActivityBoard.Slot) -> String {
        let parts = ProviderID.allCases.compactMap { id in s.parts[id].map { (id, $0) } }.filter { $0.1 > 0 }
        let day = s.id.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Fmt.locale)) + (s.hour.map { ", " + Self.clock($0) } ?? "")
        return Fmt.aloud(([day, Fmt.roughDollars(s.dollars)] + (parts.count > 1 ? parts.map { "\($0.name) \(Fmt.roughDollars($1))" } : [])).joined(separator: ", "))
    }
}

/// D'où vient le coût : ce que la conversation relit à chaque réponse, ce qu'elle met en cache, et ce que le modèle écrit.
private struct CostParts: View {
    let board: ActivityBoard

    var body: some View {
        let s = board.split, sum = s.read + s.write + s.input + s.output
        let parts: [(name: String, v: Double, tint: Double)] = [
            (tr("Contexte relu"), s.read, 0.85), (tr("Mis en cache"), s.write, 0.6), (tr("Entrée"), s.input, 0.42), (tr("Sortie"), s.output, Access.highContrast ? 0.32 : 0.24),
        ]
        VStack(alignment: .leading, spacing: 7) {
            GeometryReader { g in
                HStack(spacing: 2) {
                    ForEach(parts.filter { sum > 0 && $0.v > 0 }, id: \.name) { p in
                        Rectangle().fill(Color.primary.opacity(p.tint)).frame(width: max(2, (g.size.width - 6) * p.v / sum))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 6)
            .clipShape(Capsule())
            HStack(spacing: 14) {
                ForEach(parts, id: \.name) { p in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(p.tint)).frame(width: 8, height: 8)
                        Text(p.name).foregroundStyle(.secondary)
                        Text(Fmt.percent(sum > 0 ? p.v / sum * 100 : 0)).fontWeight(.semibold).monospacedDigit()
                    }
                }
                Spacer(minLength: 0)
                HelpTip(text: Text("D'où vient le coût de la sélection.\n\nContexte relu : toute la conversation, renvoyée à chaque réponse. S'il domine, compacte la session ou ouvres-en une neuve.\n\nMis en cache : le contexte écrit une première fois, ou réécrit après une longue pause.\n\nSortie : ce que le modèle écrit, réflexion comprise. Si elle domine, un effort plus bas ou un modèle plus petit change la note."))
            }
            .font(.system(size: 12))
            .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Services, projets, modèles

/// Un service : son coût, et ses fenêtres de quota. Cliquer une fenêtre montre ce qui l'a remplie.
private struct ServiceFacets: View {
    @ObservedObject var prefs: Prefs
    @ObservedObject var store: UsageStore
    let activity: Activity
    let board: ActivityBoard
    @ObservedObject var pick: ActivityPick

    var body: some View {
        let seen = Set(activity.sessions.values.map(\.service))
        let ids = prefs.activeProviders.filter { $0.hasCostEstimate && (seen.contains($0) || store.state($0).usage != nil) }
        let f = pick.filter
        VStack(alignment: .leading, spacing: 8) {
            ForEach(ids) { id in
                let on = f.service == id, dim = f.service != nil && !on
                VStack(spacing: 2) {
                    FacetRow(name: id.name, value: board.services[id].map { $0 > 0 ? Fmt.roughDollars($0) : tr("sans tarif") } ?? "—", on: on, dim: dim,
                             tile: AnyView(ServiceTile(id: id, color: prefs.color(id)))) { pick.toggle(\.service, id) }
                    if let u = store.state(id).usage {
                        HStack(spacing: 4) {
                            gauge(id, u.short, .short)
                            gauge(id, u.long, .long)
                            Spacer(minLength: 0)
                        }
                        .padding(.leading, 22)
                    }
                }
            }
        }
    }

    @ViewBuilder private func gauge(_ id: ProviderID, _ w: QuotaWindow?, _ p: ActivityFilter.Period) -> some View {
        if let w {
            QuotaButton(label: w.label, percent: w.effectivePercent, stale: store.isStale(id),
                        help: help(id, w), spoken: tr("\(id.name), quota \(w.label), \(Fmt.used(w.effectivePercent))")) { pick.quota(store.ringTrack(id), p) }
        }
    }

    private func help(_ id: ProviderID, _ w: QuotaWindow) -> String {
        var t = w.resetsAt.map { w.isExpired ? tr("Remis à zéro depuis le relevé.") : tr("Retour dans \(Fmt.countdown(to: $0)).") } ?? ""
        if store.isStale(id), let m = store.state(id).usage?.measuredAt { t += " " + tr("Relevé ancien, \(Fmt.age(of: m)).") }
        t += " " + tr("Clique pour voir ce qui remplit cette fenêtre.")
        return t.trimmingCharacters(in: .whitespaces)
    }
}

private struct QuotaButton: View {
    @StateObject private var hover = Flag()
    let label: String
    let percent: Double
    let stale: Bool
    let help: String
    let spoken: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(label).foregroundStyle(.secondary)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(Access.highContrast ? 0.35 : 0.14))
                    Capsule().fill(Color.primary.opacity(stale ? 0.3 : 0.7)).frame(width: max(percent > 0 ? 3 : 0, 30 * percent / 100))
                }
                .frame(width: 30, height: 4)
                Text(Fmt.used(percent)).fontWeight(.semibold).foregroundStyle(stale ? .secondary : .primary)
            }
            .font(.system(size: 11).monospacedDigit())
            .fixedSize()
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(hover.on ? 0.07 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
        .help(help)
        .accessibilityLabel(spoken)
        .accessibilityHint("Montre ce qui remplit cette fenêtre")
    }
}

/// Pastille sur l'encre, comme dans le dessin : une couleur presque blanche se perdrait sur la page.
struct ServiceTile: View {
    let id: ProviderID
    let color: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous).fill(panelInk)
            .overlay {
                if Access.shapes { ProviderMark(id: id).padding(3) } else { Circle().fill(color).padding(4.5) }
            }
            .frame(width: 17, height: 17)
            .accessibilityHidden(true)
    }
}

/// Les modèles de la sélection, ce que coûte une réponse de chacun, et le même travail au tarif d'un autre.
private struct ModelFacets: View {
    let board: ActivityBoard
    @ObservedObject var pick: ActivityPick
    @StateObject private var open = Flag()

    var body: some View {
        let lines = board.models, most = lines.first?.weight ?? 0, chosen = pick.filter.model
        let head = open.on || lines.count <= 7 ? lines : lines.filter { l in lines.prefix(6).contains(l) || l.id == chosen }
        let rest = lines.filter { l in !head.contains(l) }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("Modèles").font(.headline).accessibilityAddTraits(.isHeader)
                HelpTip(text: Text("Au milieu, ce que prend une réponse en moyenne. Il dépend du tarif, mais aussi de la taille des conversations : une session longue coûte plus cher à chaque réponse, quel que soit le modèle."))
                Spacer(minLength: 0)
                Text(pick.filter.period.isQuota ? "pour 100 rép." : "par réponse").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize().padding(.trailing, 62)
            }
            .padding(.bottom, 8)
            if lines.isEmpty { Text("Rien dans cette sélection.").foregroundStyle(.secondary) }
            ForEach(head) { l in
                FacetRow(name: l.name, middle: l.unit, value: l.figure, share: most > 0 ? l.weight / most : 0,
                         on: chosen == l.id, dim: chosen != nil && chosen != l.id,
                         help: tr("\(l.id) · \(l.replies) réponses · \(Fmt.tokens(Int(l.tokens.all))) tokens")) { pick.toggle(\.model, l.id) }
                    .contextMenu { Button("Copier l'identifiant") { ActivityStore.shared.copy(l.id) } }
            }
            if !rest.isEmpty {
                MoreRow(title: rest.count == 1 ? tr("1 autre modèle") : tr("\(rest.count) autres modèles"), value: ActivityBoard.sum(rest)) { open.on = true }
            } else if open.on, lines.count > 7 {
                MoreRow(title: tr("Réduire"), up: true) { open.on = false }
            }
            if board.dollars > 0, !pick.filter.period.isQuota { compare.padding(.top, 10) }
        }
    }

    @ViewBuilder private var compare: some View {
        let price = pick.compare.flatMap(PriceList.shared.price)
        Divider()
        HStack(spacing: 6) {
            Menu {
                ForEach(ModelFamily.all(PriceList.shared.models)) { f in
                    Section(f.name) {
                        ForEach(f.models, id: \.self) { m in
                            Button { pick.compare = m } label: { if pick.compare == m { Label(ModelName.short(m), systemImage: "checkmark") } else { Text(ModelName.short(m)) } }
                        }
                    }
                }
                if price != nil { Divider(); Button("Ne plus comparer") { pick.compare = nil } }
            } label: {
                HStack(spacing: 5) {
                    Text(price == nil ? tr("Comparer à un autre tarif") : tr("Au tarif de \(ModelName.short(pick.compare ?? ""))"))
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            HelpTip(text: Text("Les tokens de la sélection, au tarif API d'un autre modèle : de quoi juger si ce travail mérite son modèle. Un autre modèle écrirait plus ou moins : c'est un ordre de grandeur."))
            Spacer(minLength: 0)
        }
        .frame(height: 34)
        if let price {
            // Sous le nom du modèle : à côté, un montant à quatre chiffres n'aurait plus sa place.
            let cost = board.tokens.dollars(price), change = cost / board.dollars * 100 - 100
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(abs(change) < 0.5 ? tr("même coût, à tokens égaux") : change < 0 ? tr("\(Fmt.percent(-change)) de moins, à tokens égaux") : tr("\(Fmt.percent(change)) de plus, à tokens égaux"))
                    .font(.callout).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text("≈ \(Fmt.roughDollars(cost))").fontWeight(.semibold).monospacedDigit().fixedSize()
            }
            .padding(.top, -4)
        }
    }
}

/// Modèles tarifés d'une même maison, du plus récent au plus ancien.
struct ModelFamily: Identifiable {
    let name: String
    let models: [String]
    var id: String { name }

    static func all(_ models: [String]) -> [ModelFamily] {
        let houses = [("claude", "Claude"), ("gpt", "GPT"), ("gemini", "Gemini")]
        func recent(_ l: [String]) -> [String] {
            func version(_ m: String) -> Double { Double(ModelName.short(m).split(whereSeparator: { " -".contains($0) }).first { Double($0) != nil } ?? "0") ?? 0 }
            return l.sorted { version($0) != version($1) ? version($0) > version($1) : $0 < $1 }
        }
        let known = houses.map { h in ModelFamily(name: h.1, models: recent(models.filter { $0.hasPrefix(h.0 + "-") })) }
        let other = models.filter { m in !houses.contains { m.hasPrefix($0.0 + "-") } }
        return (known + [ModelFamily(name: tr("Autres"), models: other)]).filter { !$0.models.isEmpty }
    }
}

/// Une ligne à choisir : sa part en fond, neutre, son montant à droite.
struct FacetRow: View {
    @StateObject private var hover = Flag()
    let name: String
    var middle: String? = nil
    let value: String
    var share: Double = 0
    let on: Bool
    let dim: Bool
    var tile: AnyView? = nil
    var help: String? = nil
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Button(action: action) {
            HStack(spacing: 8) {
                tile
                Text(name).fontWeight(on || tile != nil ? .semibold : .regular).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if let middle { Text(middle).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize() }
                Text(value).fontWeight(on ? .semibold : .medium).fixedSize().frame(width: middle == nil ? nil : 54, alignment: .trailing)
            }
            .monospacedDigit()
            .foregroundStyle(dim && !hover.on ? .secondary : .primary)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(alignment: .leading) {
                GeometryReader { g in
                    shape.fill(Color.primary.opacity(on ? 0.14 : hover.on ? 0.07 : 0))
                    if !on { shape.fill(Color.primary.opacity(Access.highContrast ? 0.18 : 0.075)).frame(width: g.size.width * min(1, share))
                        // Plus étroite que ses coins, la part ne serait qu'une tache.
                        .opacity(g.size.width * share < 12 ? 0 : 1) }
                }
            }
            .overlay(shape.strokeBorder(Color.primary.opacity(on && Access.highContrast ? 0.7 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
        .padding(.horizontal, -8)
        .padding(.bottom, 2)
        .help(help ?? "")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

/// Le reste d'une liste, en une ligne qui en montre plus.
struct MoreRow: View {
    @StateObject private var hover = Flag()
    let title: String
    var value: String? = nil
    var up = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                Image(systemName: up ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .semibold))
                Spacer(minLength: 4)
                if let value { Text(value).monospacedDigit() }
            }
            .foregroundStyle(hover.on ? .primary : .secondary)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
        .accessibilityHint(up ? "" : "En montre plus")
    }
}

extension Fmt {
    /// « 1,2 % » : une petite part, au dixième.
    static func finePercent(_ v: Double) -> String {
        guard v < 9.95 else { return percent(v) }
        let f = NumberFormatter()
        f.locale = Fmt.locale
        f.minimumFractionDigits = 1
        f.maximumFractionDigits = 1
        let small = v > 0 && v < 0.1, n = f.string(from: NSNumber(value: max(v, small ? 0.1 : 0))) ?? "0"
        return (small ? "<\(nbsp)" : "") + n + (french ? nbsp : "") + "%"
    }
    /// Coût d'une réponse, souvent sous le centime.
    static func unitDollars(_ v: Double) -> String {
        guard v < 0.1 else { return roughDollars(v) }
        let f = NumberFormatter()
        f.locale = Fmt.locale
        f.minimumFractionDigits = 3
        f.maximumFractionDigits = 3
        let small = v > 0 && v < 0.001, n = f.string(from: NSNumber(value: max(v, small ? 0.001 : 0))) ?? "0"
        return (small ? "<\(nbsp)" : "") + (french ? "\(n)\(nbsp)$" : "$\(n)")
    }
}

/// Dit si la page se voit : ni fermée, ni recouverte, ni dans une fenêtre rangée.
private struct PageWatch: NSViewRepresentable {
    let change: (Bool) -> Void

    final class Probe: NSView {
        var change: (Bool) -> Void = { _ in }
        private var token: NSObjectProtocol?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let token { NotificationCenter.default.removeObserver(token) }
            token = window.map { w in
                NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.tell() }
                }
            }
            tell()
        }
        // Au tour suivant : SwiftUI refuse qu'on change ce qu'il est en train de dessiner.
        private func tell() { DispatchQueue.main.async { [weak self] in self.map { $0.change($0.window?.occlusionState.contains(.visible) == true) } } }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Probe { let v = Probe(); v.change = change; return v }
    func updateNSView(_ v: Probe, context: Context) { v.change = change }
    static func dismantleNSView(_ v: Probe, coordinator: ()) { let c = v.change; DispatchQueue.main.async { c(false) } }
}
