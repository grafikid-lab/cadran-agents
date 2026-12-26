import AppKit
import SwiftUI

/// Couleurs d'état, distinctes des couleurs de marque des services.
enum SessionInk {
    /// Bloquée : arrêtée jusqu'à ta réponse. Toujours avec une forme propre (carré), jamais la couleur seule.
    static let blocked = Color(hex: "#FF7A70")
    /// À lire : tour fini.
    static let waiting = Color(hex: "#F5A524")
    static let working = Color(hex: "#2DD4BF")
    static let idle = Color(.sRGB, red: 0.45, green: 0.45, blue: 0.49)
}

/// Groupes de la liste, dans l'ordre : ce qui te bloque reste en tête, même devant une session épinglée.
enum SessionGroup: Int, CaseIterable {
    case blocked, pinned, unread, working, idle

    /// Nom enregistré dans les réglages.
    var key: String { String(describing: self) }

    var title: String {
        switch self {
        case .blocked: return tr("Bloquées")
        case .pinned: return tr("Épinglées")
        case .unread: return tr("À lire")
        case .working: return tr("En travail")
        case .idle: return tr("Inactives")
        }
    }

    static func of(_ x: AgentSession, pinned: Set<String>) -> SessionGroup {
        if x.blocked { return .blocked }
        if pinned.contains(x.id) { return .pinned }
        switch x.phase {
        case .waiting: return .unread
        case .working: return .working
        case .idle: return .idle
        }
    }
}

/// Liste des sessions, ouverte au survol de la pastille.
struct SessionList: View {
    let sessions: [AgentSession]
    /// Sessions que la liste montrerait sans filtre : alimente le filtre.
    var all: [AgentSession] = []
    var hidden: Set<String> = []
    var pinned = false
    var onToggleHost: (SessionHost) -> Void = { _ in }
    var onUnpin: () -> Void = {}
    var pinnedIDs: Set<String> = []
    var expanded = false
    var onPin: (AgentSession) -> Void = { _ in }
    var onToggleExpanded: () -> Void = {}
    var folded: Set<SessionGroup> = []
    var onToggleGroup: (SessionGroup) -> Void = { _ in }
    /// Sessions montrées au plus, liste dépliée (réglage).
    var cap = 20
    /// Hauteur disponible, en lignes.
    let maxRows: Double
    let hideNames: Bool
    let s: CGFloat
    let onOpen: (AgentSession) -> Void
    /// Marque vue sans l'ouvrir.
    var onMarkSeen: (AgentSession) -> Void = { _ in }
    /// Sessions qui t'attendent dans un logiciel masqué : une ligne en pied les signale.
    var masked: [AgentSession] = []
    var onShowMasked: () -> Void = {}
    var opening: Set<String> = []
    /// Ouvertures ratées : la raison remplace le détail de la ligne.
    var openIssues: [String: OpenIssue] = [:]
    /// Ligne survolée (gardée dans PanelState : pas de @State sans les macros SwiftUI).
    let hoveredRow: String?
    /// Ligne où se tient le surlignage (la dernière survolée).
    var highlightRow: String? = nil
    let onRowHover: (String?) -> Void
    /// Ligne choisie au clavier : surlignage franc, et défilement jusqu'à elle.
    var keyRow: String? = nil

    /// Dernier « + N autres » cliqué : seule cette ouverture fait défiler la liste d'elle-même.
    @MainActor private static var expandedAt = Date.distantPast

    /// Hauteur d'un titre de groupe, en lignes.
    static let titleRows = 0.65

    enum Line: Identifiable {
        /// `count` : sessions du groupe, montrées ou non.
        case title(SessionGroup, count: Int, folded: Bool)
        case session(AgentSession)

        var id: String {
            switch self {
            case .title(let g, _, _): "titre-\(g.key)"
            case .session(let x): x.id
            }
        }
        var height: Double { if case .title = self { SessionList.titleRows } else { 1 } }
    }

    /// Liste prête à dessiner. Les hauteurs sont comptées en lignes ; un titre de groupe en vaut une fraction.
    struct Plan {
        enum Footer { case none, more, less, capped }
        /// Titres et sessions, dans l'ordre des groupes.
        var lines: [Line] = []
        /// Sessions montrées.
        var rows: [AgentSession] { lines.compactMap { if case .session(let x) = $0 { x } else { nil } } }
        /// Lignes montrées quand la liste est repliée, et sessions laissées derrière « + N autres ».
        var fit = 0
        var hidden = 0
        /// Sessions écartées par le maximum choisi, même liste dépliée.
        var over = 0
        var footer = Footer.none
        var scroll = false
        /// Hauteur des lignes et titres visibles, sans le pied.
        var body = 1.0
        /// Hauteur totale, pied et note compris.
        var totalRows = 1.0

        var height: Double { lines.reduce(0) { $0 + $1.height } }
        /// Haut d'une session, en lignes.
        func top(_ id: String) -> Double? {
            guard let i = lines.firstIndex(where: { $0.id == id }) else { return nil }
            return lines[..<i].reduce(0) { $0 + $1.height }
        }
    }

    /// Ordre et découpe. Repliée : ce qui tient, puis « + N autres ». Dépliée : jusqu'à `cap` sessions qui
    /// défilent, puis « Réduire ». Un groupe replié garde son titre et son nombre.
    /// `note` : une ligne de plus pour les sessions masquées qui t'attendent.
    static func layout(_ list: [AgentSession], maxRows: Double, pinned: Set<String>, expanded: Bool, note: Bool = false,
                       folded: Set<SessionGroup> = [], cap: Int = 20) -> Plan {
        let extra = note ? 1.0 : 0
        let room = max(maxRows - extra, 1)
        guard !list.isEmpty else { return Plan(totalRows: 1 + extra) }
        let groups = Dictionary(grouping: list) { SessionGroup.of($0, pinned: pinned) }
        // Petit panneau : la place va aux sessions, pas aux titres ; rien ne s'y replie.
        let titled = room >= 4
        let shut = titled ? folded : []
        let open = SessionGroup.allCases.filter { !shut.contains($0) }.reduce(0) { $0 + (groups[$1]?.count ?? 0) }
        let most = min(open, max(cap, 1))
        /// Les `n` premières sessions des groupes ouverts, et tous les titres repliés.
        func plan(_ n: Int) -> Plan {
            var p = Plan(), left = n
            for g in SessionGroup.allCases {
                guard let l = groups[g] else { continue }
                let shown = shut.contains(g) ? [] : Array(l.prefix(left))
                left -= shown.count
                if titled, shut.contains(g) || !shown.isEmpty { p.lines.append(.title(g, count: l.count, folded: shut.contains(g))) }
                p.lines += shown.map { .session($0) }
            }
            p.fit = n
            p.over = open - most
            p.body = p.height
            return p
        }
        var out = plan(most)
        let foot = out.over > 0 ? 1.0 : 0
        if out.body + foot <= room + 0.001 {
            out.footer = out.over > 0 ? .capped : .none
            out.totalRows = out.body + foot + extra
            return out
        }
        let fit = most > 1 ? (1...most).last { plan($0).body + 1 <= room + 0.001 } ?? 1 : most
        out = plan(expanded ? most : fit)
        out.fit = fit
        out.hidden = most - fit
        out.footer = out.hidden == 0 ? (out.over > 0 ? .capped : .none) : expanded ? .less : .more
        if out.body > max(room - 1, 1) { out.scroll = true; out.body = max(room - 1, 1) }
        out.totalRows = out.body + (out.footer == .none ? 0 : 1) + extra
        return out
    }

    var body: some View {
        let lay = Self.layout(sessions, maxRows: maxRows, pinned: pinnedIDs, expanded: expanded, note: !masked.isEmpty,
                              folded: folded, cap: cap)
        let rows = lay.rows
        VStack(alignment: .leading, spacing: 0) {
            header
                .frame(height: 26 * s, alignment: .topLeading)
            HostFilter(all: all, hidden: self.hidden, s: s, onToggle: onToggleHost)
                .frame(height: 34 * s, alignment: .topLeading)
            if sessions.isEmpty {
                Text(all.isEmpty ? "Aucune session à afficher" : "Toutes les sessions sont masquées par le filtre")
                    .font(.system(size: 11 * s))
                    .foregroundStyle(inkSecondary)
                    .frame(height: 38 * s, alignment: .leading)
            }
            if lay.scroll {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) { stack(lay) }
                        .onAppear {
                            // Dépliée par le clavier : la ligne choisie doit se voir.
                            if let keyRow { DispatchQueue.main.async { proxy.scrollTo(keyRow) }; return }
                            // On voit arriver les sessions dépliées.
                            guard Date().timeIntervalSince(Self.expandedAt) < 0.5, !rows.isEmpty else { return }
                            let target = rows[min(lay.fit, rows.count - 1)].id
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                                withAnimation(Motion.spring(0.55, 0.9)) { proxy.scrollTo(target, anchor: .bottom) }
                            }
                        }
                        .onChange(of: keyRow) { _, id in
                            if let id { withAnimation(Motion.hover) { proxy.scrollTo(id) } }
                        }
                }
                .frame(height: CGFloat(lay.body) * 38 * s)
                .transition(.opacity)
            } else {
                stack(lay)
            }
            if lay.footer != .none { footer(lay) }
            if !masked.isEmpty { maskedNote }
        }
        .padding(.leading, 20 * s)
        .padding(.trailing, 14 * s)
        .padding(.vertical, 16 * s)
    }

    /// Un seul surlignage pour toutes les lignes : posé sur leur pile, pas sur chaque ligne.
    private func stack(_ lay: Plan) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(lay.lines) { line in
                switch line {
                case .title(let g, let n, let shut): groupTitle(g, n, shut).id(line.id)
                case .session(let x): row(x).frame(height: 38 * s).id(x.id)
                }
            }
        }
        .background(alignment: .topLeading) { highlight(lay) }
    }

    /// Titre de groupe : toute la ligne se clique, le chevron dit si le groupe est ouvert.
    private func groupTitle(_ g: SessionGroup, _ n: Int, _ shut: Bool) -> some View {
        Button { onToggleGroup(g) } label: {
            HStack(spacing: 5 * s) {
                Text(g.title).foregroundStyle(inkSecondary)
                // Replié : le nombre, à la couleur de l'état s'il t'attend.
                if shut {
                    Text("\(n)").monospacedDigit()
                        .foregroundStyle(g == .blocked ? SessionInk.blocked : g == .unread ? SessionInk.waiting : .white)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9 * s, weight: .bold))
                    .foregroundStyle(inkSecondary)
                    .rotationEffect(.degrees(shut ? -90 : 0))
                    .frame(width: 24 * s)
            }
            .font(.system(size: 10.5 * s, weight: .semibold))
            .frame(height: 38 * Self.titleRows * s)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
        .onHover { if $0 { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
        .help(shut ? "Déplier" : "Replier")
        .accessibilityLabel("\(g.title), \(n)")
        .accessibilityValue(shut ? "Replié" : "Déplié")
        .accessibilityAddTraits(.isHeader)
    }

    /// Pied : « + N autres » déplie la liste, « Réduire » la replie ; il dit aussi ce que le maximum écarte.
    @ViewBuilder private func footer(_ lay: Plan) -> some View {
        let over = Text("\(lay.over) au-delà du maximum")
        let n = lay.hidden
        if lay.footer == .capped {
            over.font(.system(size: 10.5 * s, weight: .medium))
                .foregroundStyle(inkSecondary)
                .frame(height: 38 * s)
                .padding(.leading, 36 * s)
                .help("Maximum de sessions : Réglages, zone Sessions")
        } else {
            Button {
                if !expanded { Self.expandedAt = Date() }
                onToggleExpanded()
            } label: {
                HStack(spacing: 5 * s) {
                    if expanded { Text("Réduire") }
                    else { Text("+ \(n) autre\(n > 1 ? "s" : "") session\(n > 1 ? "s" : "")") }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9 * s, weight: .bold))
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                    Spacer(minLength: 0)
                    if expanded, lay.over > 0 { over.padding(.trailing, 8 * s) }
                }
                .font(.system(size: 10.5 * s, weight: .medium))
                .foregroundStyle(inkSecondary)
                .frame(height: 38 * s)
                .padding(.leading, 36 * s)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPress())
            .onHover { if $0 { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
            .animation(Motion.spring(0.32, 0.86), value: expanded)
            .help(expanded ? "Replier la liste" : "Afficher jusqu'à \(cap) sessions")
        }
    }

    /// Le filtre ne cache pas ce qui t'attend : une ligne le dit, un clic réaffiche ces logiciels.
    private var maskedNote: some View {
        let n = masked.count
        return Button(action: onShowMasked) {
            HStack(spacing: 8 * s) {
                WaitMark(blocked: false, size: 8 * s)
                Text(n > 1 ? "\(n) sessions masquées t'attendent" : "1 session masquée t'attend")
                    .foregroundStyle(inkSecondary)
                Text("Afficher").foregroundStyle(.white).underline()
                Spacer(minLength: 0)
            }
            .font(.system(size: 10.5 * s, weight: .medium))
            .lineLimit(1)
            .frame(height: 38 * s)
            .padding(.leading, 9 * s)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
        .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.09)).frame(height: 1) }
        .help("Réafficher \(Set(masked.map(\.host.label)).sorted().joined(separator: ", "))")
    }

    private var header: some View {
        let blocked = sessions.filter(\.blocked).count
        let unread = sessions.filter(\.unread).count
        let working = sessions.filter { $0.phase == .working }.count
        var parts: [String] = []
        if blocked > 0 { parts.append(tr("\(blocked) bloquée\(blocked > 1 ? "s" : "")")) }
        if unread > 0 { parts.append(tr("\(unread) à lire")) }
        if working > 0 { parts.append(tr("\(working) en travail")) }
        return HStack(alignment: .firstTextBaseline, spacing: 6 * s) {
            Text("Sessions")
                .font(.system(size: 13.5 * s, weight: .semibold))
                .foregroundStyle(.white)
            // Peu de place (boutons de l'en-tête) : le plus urgent seul, jamais un résumé coupé.
            ViewThatFits(in: .horizontal) {
                Text(parts.joined(separator: " · ")).fixedSize()
                Text(parts.prefix(2).joined(separator: " · ")).fixedSize()
                Text(parts.first ?? "").fixedSize()
                Text(parts.first ?? "").lineLimit(1)
            }
            .font(.system(size: 11 * s, weight: .medium))
            .foregroundStyle(inkSecondary)
            Spacer(minLength: 0)
            if pinned {
                Button(action: onUnpin) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10 * s, weight: .semibold))
                        .foregroundStyle(inkSecondary)
                        .frame(width: 20 * s, height: 20 * s)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Fermer la liste épinglée")
                .accessibilityLabel("Fermer la liste")
                .transition(.opacity.combined(with: .scale(scale: 0.7)))
            }
        }
        .animation(Motion.spring(0.3, 0.8), value: pinned)
    }

    @ViewBuilder private func row(_ x: AgentSession) -> some View {
        // Tour fini, pas encore lu ou finissant sur une question : sa pastille se clique à part, pour l'éteindre sans l'ouvrir.
        let markable = x.dismissable
        let content = HStack(alignment: .top, spacing: 10 * s) {
            if !markable { leading(x) }
            VStack(alignment: .leading, spacing: 2 * s) {
                HStack(alignment: .firstTextBaseline, spacing: 6 * s) {
                    Text(hideNames ? x.tool.name : x.name)
                        .font(.system(size: 12 * s, weight: .semibold))
                        .foregroundStyle(x.phase == .idle ? Color.white.opacity(0.72) : .white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    Text(phaseText(x))
                        .font(.system(size: 10 * s, weight: .medium).monospacedDigit())
                        .foregroundStyle(x.blocked ? SessionInk.blocked : x.unread ? SessionInk.waiting : inkSecondary)
                        .lineLimit(1)
                        .fixedSize()
                }
                if let issue = openIssues[x.id] {
                    Label(issue.why, systemImage: "exclamationmark.triangle.fill")
                        .labelStyle(TightLabel(spacing: 4 * s))
                        .font(.system(size: 10.5 * s, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.trailing, issue.automation ? 58 * s : 0)
                        .help("Ouverture ratée : \(issue.why)")
                } else {
                    Text(opening.contains(x.id) ? tr("Ouverture…") : detail(x))
                        .font(.system(size: 10.5 * s))
                        .foregroundStyle(inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
        .contentShape(Rectangle())

        let isPinned = pinnedIDs.contains(x.id)
        let refused = openIssues[x.id]?.automation == true
        HStack(spacing: 0) {
            if markable {
                Button { onMarkSeen(x) } label: {
                    leading(x, check: hoveredRow == x.id)
                        .padding(.trailing, 10 * s)
                        .frame(maxHeight: .infinity, alignment: .center)
                        .contentShape(Rectangle())
                }
                .buttonStyle(RowPress())
                .onHover { if $0 { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
                .help(x.blocked ? "Ignorer la question, sans l'ouvrir" : "Marquer comme vue, sans l'ouvrir")
                .accessibilityLabel(x.blocked ? "Ignorer la question de \(hideNames ? x.tool.name : x.name)" : "Marquer \(hideNames ? x.tool.name : x.name) comme vue")
            }
            if x.canOpen {
                Button { onOpen(x) } label: { content }
                    .buttonStyle(RowPress())
                    .onHover { if $0 { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
                    .help("Ouvrir dans \(x.host.label)")
                    .accessibilityLabel(Self.spoken(x, hideNames: hideNames))
                    .accessibilityHint("Ouvre la session")
                    .accessibilityActions {
                        if markable { Button(x.blocked ? "Ignorer la question" : "Marquer comme vue") { onMarkSeen(x) } }
                        Button(isPinned ? "Désépingler" : "Épingler en tête de liste") { onPin(x) }
                    }
                    // Autorisation refusée : le réglage de macOS qui la rend, à part du clic d'ouverture.
                    .overlay(alignment: .bottomTrailing) {
                        if refused {
                            Button { NSWorkspace.shared.open(OpenIssue.automationSettings) } label: {
                                Text("Autoriser")
                                    .font(.system(size: 10.5 * s, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .underline()
                                    .fixedSize()
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Réglages Système, Confidentialité et sécurité, Automatisation")
                        }
                    }
            } else {
                content
                    .help("Ouverte dans \(x.host.label) : pas de lien direct vers cette session.")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Self.spoken(x, hideNames: hideNames))
            }
            // Zone d'épingle, à part du clic d'ouverture : visible au survol, ou toujours si épinglée.
            Button { onPin(x) } label: {
                Image(systemName: isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 10 * s, weight: .semibold))
                    .foregroundStyle(isPinned ? inkSecondary : Color.white.opacity(0.6))
                    .frame(width: 24 * s, height: 38 * s)
                    .contentShape(Rectangle())
            }
            .buttonStyle(RowPress())
            .opacity(isPinned || hoveredRow == x.id ? 1 : 0)
            .animation(Motion.hover, value: hoveredRow == x.id)
            .onHover { if $0 { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
            .help(isPinned ? "Désépingler" : "Épingler en tête de liste")
            .accessibilityLabel((isPinned ? tr("Désépingler ") : tr("Épingler ")) + (hideNames ? x.tool.name : x.name))
        }
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { onRowHover(x.id) } else if hoveredRow == x.id { onRowHover(nil) }
        }
        // La ligne peut disparaître sous le pointeur (liste fermée) : rendre le curseur posé par ses boutons.
        .onDisappear { if hoveredRow == x.id { NSCursor.pop(); onRowHover(nil) } }
    }

    /// Un seul surlignage qui glisse d'une ligne à l'autre, comme dans un menu macOS.
    private func highlight(_ lay: Plan) -> some View {
        let top = (keyRow ?? highlightRow).flatMap(lay.top)
        let on = (keyRow ?? hoveredRow) != nil && top != nil
        return RoundedRectangle(cornerRadius: 9 * s, style: .continuous)
            .fill(Color.white.opacity(keyRow == nil ? 0.07 : 0.13))
            .overlay(RoundedRectangle(cornerRadius: 9 * s, style: .continuous)
                .strokeBorder(Color.white.opacity(keyRow == nil ? 0 : 0.55), lineWidth: 1.5))
            .frame(height: 38 * s)
            .padding(.horizontal, -7 * s)
            .offset(y: (top ?? 0) * 38 * s)
            .opacity(on ? 1 : 0)
            .animation(Motion.spring(0.3, 0.86), value: top)
            .animation(on ? Motion.hover : .easeOut(duration: 0.2), value: on)
            .allowsHitTesting(false)
    }

    /// Tête de ligne : icône du logiciel, point d'état en pastille dans son coin.
    private func leading(_ x: AgentSession, check: Bool = false) -> some View {
        HostIcon(host: x.host, appURL: HostLook.appURL(x.host, sessions: all), size: 26 * s)
            .overlay(alignment: .bottomTrailing) {
                dot(x, check: check)
                    .background(Circle().fill(panelInk).padding(-2 * s))
                    .offset(x: 2 * s, y: 2 * s)
            }
            .padding(.top, 2 * s)
    }

    /// `check` : au survol d'une session qui t'attend, la pastille montre l'action « marquer vue ».
    private func dot(_ x: AgentSession, check: Bool = false) -> some View {
        ZStack {
            switch x.phase {
            case .waiting:
                WaitMark(blocked: x.blocked, size: check ? 11 * s : 8 * s)
                Image(systemName: "checkmark")
                    .font(.system(size: 6 * s, weight: .heavy))
                    .foregroundStyle(panelInk)
                    .opacity(check ? 1 : 0)
            case .working:
                // « Différencier sans couleur » : un triangle, pour ne pas ressembler au disque « à lire ».
                if Access.shapes {
                    Image(systemName: "play.fill").font(.system(size: 9 * s)).foregroundStyle(SessionInk.working)
                } else {
                    Circle().fill(SessionInk.working).modifier(SlowPulse(active: true, low: 0.3))
                }
            case .idle: Circle().stroke(SessionInk.idle, lineWidth: 1.4 * s)
            }
        }
        .frame(width: check ? 11 * s : 8 * s, height: check ? 11 * s : 8 * s)
        .animation(Motion.hover, value: check)
    }

    private func phaseText(_ x: AgentSession) -> String {
        switch x.phase {
        case .waiting: return x.asks ?? Self.short(x.since)
        // Claude Code et Codex datent le début du tour ; ailleurs, `since` est la dernière écriture.
        case .working: return Self.turn(x).map { Self.short($0) } ?? tr("travaille")
        case .idle: return Self.short(x.since)
        }
    }

    /// Début du tour en cours, s'il est connu et date d'au moins une minute.
    private static func turn(_ x: AgentSession) -> Date? {
        [.claude, .codex].contains(x.tool) && Date().timeIntervalSince(x.since) >= 60 ? x.since : nil
    }

    /// La ligne entière, à voix haute.
    static func spoken(_ x: AgentSession, hideNames: Bool) -> String {
        let state: String
        switch x.phase {
        case .waiting: state = x.asks.map { tr("bloquée, \($0)") } ?? tr("à lire, \(Fmt.age(of: x.since))")
        case .working: state = turn(x).map { tr("travaille depuis \(short($0))") } ?? tr("travaille")
        case .idle: state = tr("inactive, \(Fmt.age(of: x.since))")
        }
        var parts = [hideNames ? x.tool.name : x.name, state, x.host.label]
        if x.background { parts.append(tr("tâche de fond")) }
        if !hideNames, let f = SessionScanner.folderName(x.folder) { parts.append(tr("dossier \(f)")) }
        return Fmt.aloud(parts.joined(separator: ", "))
    }

    /// Nom court de l'agent, après le logiciel qui l'héberge.
    static func agent(_ t: SessionAgent) -> String {
        switch t {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .antigravity: return "Gemini"
        default: return t.name
        }
    }

    private func detail(_ x: AgentSession) -> String {
        // Le logiciel (harness) d'abord ; l'agent seulement s'il diffère (Claude Code dans PhpStorm Air).
        var parts = [x.host.label]
        if x.host.label != x.tool.name { parts.append(Self.agent(x.tool)) }
        if x.background { parts.append(tr("tâche de fond")) }
        if !hideNames, let f = SessionScanner.folderName(x.folder) { parts.append(f) }
        return parts.joined(separator: " · ")
    }

    /// « 5 min », « 2 h », « 3 j ».
    static func short(_ d: Date, now: Date = Date()) -> String {
        let t = max(0, Int(now.timeIntervalSince(d)))
        if t < 60 { return tr("à l'instant") }
        if t < 3600 { return tr("\(t / 60) min") }
        if t < 86400 { return tr("\(t / 3600) h") }
        return tr("\(t / 86400) j")
    }
}

/// Marque d'attente : carré corail pour une session bloquée, disque orange pour une session à lire.
struct WaitMark: View {
    let blocked: Bool
    let size: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: blocked ? size * 0.2 : size / 2)
            .fill(blocked ? SessionInk.blocked : SessionInk.waiting)
            .frame(width: size, height: size)
    }
}

/// Couleur de la part d'une session dans l'anneau.
private func phaseColor(_ x: AgentSession) -> Color {
    switch x.phase {
    case .waiting: return x.blocked ? SessionInk.blocked : SessionInk.waiting
    case .working: return SessionInk.working
    case .idle: return Color.white.opacity(0.22)
    }
}

/// Anneau des sessions en tête de colonne : segmenté, une part par session ; au centre, ce qu'attend
/// la session bloquée (main levée : permission ; « ? » : question), avec leur nombre à partir de deux, sinon le nombre à lire.
struct SessionRingMark: View {
    let sessions: [AgentSession]
    let layout: EdgeLayout

    var body: some View {
        let L = layout
        let parts = Array(sessions.prefix(24))
        let n = max(parts.count, 1)
        let gap = parts.count > 1 ? min(0.03, 0.3 / Double(n)) : 0
        let blocked = sessions.filter(\.blocked).count
        let unread = sessions.filter(\.unread).count
        let count = blocked > 0 ? blocked : unread
        // Plusieurs bloquées : le motif de la plus récente.
        let ask = sessions.filter(\.blocked).max { $0.since < $1.since }
        VStack(spacing: 7 * L.s) {
            ZStack {
                if parts.isEmpty {
                    Circle().inset(by: L.ringStroke / 2).stroke(Color.white.opacity(Access.track), lineWidth: L.ringStroke)
                }
                // Deux couches : une seule respiration pour toutes les sessions en travail, sous les autres parts.
                arcs(parts, gap) { $0.phase == .working }
                    .modifier(SlowPulse(active: parts.contains { $0.phase == .working }, low: 0.5, outset: 1))
                arcs(parts, gap) { $0.phase != .working }
                HStack(spacing: 2.5 * L.s) {
                    if let ask {
                        Image(systemName: ask.asksPermission ? "hand.raised" : "questionmark")
                            .font(.system(size: (blocked > 1 ? 14 : 20) * L.s, weight: .semibold))
                    }
                    if blocked != 1 {
                        // Chiffres proportionnels : à largeur fixe, le « 1 » paraît décalé dans l'anneau.
                        Text("\(count)")
                            .font(.system(size: (blocked > 1 ? 17 : 21) * L.s, weight: .semibold))
                            .contentTransition(.numericText(value: Double(count)))
                            .animation(Motion.value, value: count)
                    }
                }
                .foregroundStyle(blocked > 0 ? SessionInk.blocked : unread > 0 ? SessionInk.waiting : inkSecondary)
            }
            .frame(width: L.ringD, height: L.ringD)
        }
        .frame(width: L.itemW)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sessions : \(blocked) bloquée\(blocked > 1 ? "s" : ""), \(unread) à lire")
    }

    private func arcs(_ parts: [AgentSession], _ gap: Double, _ shown: @escaping (AgentSession) -> Bool) -> some View {
        let n = Double(max(parts.count, 1))
        // Une session bloquée : les autres parts s'effacent.
        let rest = parts.contains(where: \.blocked) ? (Access.highContrast ? 0.7 : 0.45) : 1
        return ZStack {
            ForEach(Array(parts.enumerated()), id: \.element.id) { i, x in
                let a = Double(i) / n
                Circle().inset(by: layout.ringStroke / 2)
                    .trim(from: a + gap / 2, to: a + 1 / n - gap / 2)
                    .stroke(phaseColor(x), style: StrokeStyle(lineWidth: layout.ringStroke, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
                    .opacity(shown(x) ? (x.blocked ? 1 : rest) : 0)
                    .animation(.easeOut(duration: 0.35), value: x.phase)
            }
        }
    }
}

/// Icône et texte serrés sur une ligne.
private struct TightLabel: LabelStyle {
    let spacing: CGFloat
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: spacing) { configuration.icon.imageScale(.small); configuration.title }
    }
}

/// Appui sur une ligne de session : bref assombrissement, sans déplacement.
private struct RowPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.easeOut(duration: configuration.isPressed ? 0.06 : 0.2), value: configuration.isPressed)
    }
}

/// Respiration très lente (3 s) d'un élément en travail, comme Claude Code : on voit que ça
/// avance sans que l'œil soit attiré. Coupée par « Réduire les animations ».
struct SlowPulse: ViewModifier {
    let active: Bool
    /// Opacité au creux de la respiration.
    let low: Double
    /// Débord du dessin hors de son cadre (trait d'un anneau).
    var outset: CGFloat = 0
    /// Vrai dans le panneau : macOS anime seul un voile d'encre, sans réveiller l'app. Les images rendues hors
    /// écran (`ImageRenderer`) ne savent pas dessiner ce voile et gardent la version SwiftUI.
    @MainActor static var layered = false

    func body(content: Content) -> some View {
        if active && !Motion.reduced && Self.layered {
            content.overlay(InkVeil(depth: 1 - low).padding(-outset).allowsHitTesting(false).accessibilityHidden(true))
        } else if active && !Motion.reduced {
            // Dix images par seconde suffisent à un mouvement de trois secondes, et ménagent la batterie.
            TimelineView(.periodic(from: .distantPast, by: 0.1)) { t in
                let phase = t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3) / 3
                let depth = 0.5 - 0.5 * cos(phase * 2 * .pi)
                content.opacity(1 - (1 - low) * depth)
            }
        } else {
            content
        }
    }
}

/// Disque d'encre dont l'opacité respire : posé sur un dessin, il l'assombrit sans toucher au fond, de la même encre.
private struct InkVeil: NSViewRepresentable {
    let depth: Double

    func makeNSView(context: Context) -> VeilView { VeilView() }
    func updateNSView(_ v: VeilView, context: Context) { v.depth = depth }

    final class VeilView: NSView {
        var depth = 0.5 { didSet { if depth != oldValue { breathe() } } }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.backgroundColor = NSColor(panelInk).cgColor
            layer?.opacity = 0
        }
        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() {
            super.layout()
            layer?.cornerRadius = min(bounds.width, bounds.height) / 2
        }
        // Une couche retirée de l'écran perd son animation : la reposer à chaque retour.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { breathe() }
        }

        private func breathe() {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 0
            a.toValue = depth
            a.duration = 1.5
            a.autoreverses = true
            a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            a.isRemovedOnCompletion = false
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 30, preferred: 15)
            // Même départ pour tous les voiles : ils respirent ensemble.
            a.beginTime = (CACurrentMediaTime() / 3).rounded(.down) * 3
            layer?.add(a, forKey: "breathe")
        }
    }
}
