import SwiftUI

/// Les sessions de la sélection. Une ligne filtre la page sur elle ; le bouton au bout l'ouvre, ou copie de quoi la reprendre.
struct SessionTable: View {
    let lines: [SessionLine]
    let open: Int
    /// Nil tant que les journaux ne sont pas lus.
    let total: Int?
    let openOnly: Bool
    @ObservedObject var prefs: Prefs
    @ObservedObject var activity: ActivityStore
    @ObservedObject var live: SessionStore
    @ObservedObject var pick: ActivityPick

    /// Largeurs des colonnes, partagées par les titres et les lignes.
    enum Col { static let state: CGFloat = 78, context: CGFloat = 60, cost: CGFloat = 76, action: CGFloat = 28, gap: CGFloat = 12 }

    var body: some View {
        // Le choix reste visible, même loin dans la liste.
        let head = lines.enumerated().filter { $0.offset < pick.sessionsShown || $0.element.id == pick.filter.session }.map(\.element)
        let rest = lines.count - head.count
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("Sessions").font(.headline).accessibilityAddTraits(.isHeader)
                HelpTip(text: Text("Clique une session pour ne voir qu'elle : son rythme, ses modèles, ce qu'elle coûte. Le bouton au bout de la ligne l'ouvre là où elle tourne ; fermée, il la rouvre dans son app ou copie la commande qui la reprend.\n\nContexte : la taille de la conversation à sa dernière réponse. Elle est relue à chaque réponse suivante."))
                Spacer(minLength: 0)
                if let total {
                    Segments(name: tr("Sessions affichées"), selection: Binding(get: { openOnly }, set: { pick.openOnly = $0; pick.sessionsShown = ActivityPick.sessionStep }), choices: [
                        Choice(true, tr("Ouvertes \(open)")), Choice(false, tr("Toutes \(total)")),
                    ])
                }
            }
            .frame(height: 32)
            titles
            if lines.isEmpty {
                Text(openOnly ? "Aucune session ouverte dans cette sélection." : "Aucune session dans cette sélection.")
                    .foregroundStyle(.secondary).frame(height: 42)
            }
            ForEach(head) { l in
                SessionRow(line: l, way: SessionWay.of(l.id, l.info, live: l.live, book: activity.book), on: pick.filter.session == l.id,
                           dim: pick.filter.session != nil && pick.filter.session != l.id, opening: live.opening.contains(l.id),
                           issue: live.openIssues[l.id], copied: pick.copied == l.id, icon: icon(l), hide: prefs.hideSessionNames,
                           select: { pick.toggle(\.session, l.id) }, activity: activity, live: live)
            }
            if rest > 0 {
                MoreRow(title: rest == 1 ? tr("1 autre session") : tr("\(rest) autres sessions")) { pick.sessionsShown += ActivityPick.moreStep }
            } else if lines.count > ActivityPick.sessionStep {
                MoreRow(title: tr("Réduire"), up: true) { pick.sessionsShown = ActivityPick.sessionStep }
            }
        }
    }

    private var titles: some View {
        HStack(spacing: Col.gap) {
            Spacer(minLength: 0)
            title(tr("État"), .state, Col.state, .leading)
            title(tr("Contexte"), .context, Col.context, .trailing)
            title(pick.filter.period.isQuota ? tr("Quota") : tr("Coût"), .cost, Col.cost, .trailing)
            Color.clear.frame(width: Col.action, height: 1)
        }
        .frame(height: 24)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func title(_ name: String, _ s: SessionSort, _ width: CGFloat, _ side: Alignment) -> some View {
        let on = (pick.sort ?? .usual(openOnly)) == s
        return Button { pick.sort = s } label: {
            HStack(spacing: 3) {
                if side == .trailing, on { Image(systemName: "arrow.down").font(.system(size: 8, weight: .bold)) }
                Text(name).fontWeight(on ? .semibold : .regular)
                if side == .leading, on { Image(systemName: "arrow.down").font(.system(size: 8, weight: .bold)) }
            }
            .font(.system(size: 11))
            .foregroundStyle(on ? .primary : .secondary)
            .frame(width: width, height: 24, alignment: side)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Trier par \(name)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Ouverte : le logiciel où elle tourne. Fermée : son service.
    private func icon(_ l: SessionLine) -> AnyView {
        if let x = l.live { return AnyView(HostIcon(host: x.host, appURL: HostLook.appURL(x.host, sessions: live.all), size: 26)) }
        return AnyView(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(panelInk).frame(width: 22, height: 22)
            .overlay { if let s = l.info?.service { ProviderMark(id: s).frame(width: 13, height: 13).opacity(0.8) } }
            .frame(width: 26, height: 26))
    }
}

private struct SessionRow: View {
    typealias Col = SessionTable.Col
    @StateObject private var hover = Flag()
    let line: SessionLine
    let way: SessionWay
    let on: Bool
    let dim: Bool
    let opening: Bool
    let issue: OpenIssue?
    let copied: Bool
    let icon: AnyView
    let hide: Bool
    let select: () -> Void
    let activity: ActivityStore
    let live: SessionStore

    var body: some View {
        HStack(spacing: Col.gap) {
            Button(action: select) { cells }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
                .accessibilityHint("Ne montre qu'elle")
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                .accessibilityActions { menu }
            action
        }
        .padding(.horizontal, 8)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(on ? 0.12 : hover.on ? 0.05 : 0)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(on && Access.highContrast ? 0.7 : 0)))
        .padding(.horizontal, -8)
        .onHover { hover.on = $0 }
        .contextMenu { menu }
    }

    private var cells: some View {
        HStack(spacing: Col.gap) {
            icon.overlay(alignment: .bottomTrailing) { mark.offset(x: 2, y: 2) }.opacity(dim && !hover.on ? 0.6 : 1)
            pair(line.name, detail, .leading, bold: true).frame(maxWidth: .infinity, alignment: .leading)
            pair(state, line.since > .distantPast ? SessionList.short(line.since) : "", .leading, bold: line.live?.blocked == true)
                .frame(width: Col.state, alignment: .leading)
            pair(line.info?.context.map { Fmt.tokens(Int($0)) } ?? "—", line.info.flatMap { s in s.limit.flatMap { l in s.context.map { tr("\(Fmt.percent(min(100, $0 / l * 100))) plein") } } } ?? "", .trailing)
                .frame(width: Col.context, alignment: .trailing)
            pair(cost.0, cost.1, .trailing, bold: true).frame(width: Col.cost, alignment: .trailing)
        }
        .contentShape(Rectangle())
    }

    private func pair(_ top: String, _ under: String, _ side: HorizontalAlignment, bold: Bool = false) -> some View {
        VStack(alignment: side, spacing: 2) {
            Text(top).font(.system(size: 13, weight: bold ? .semibold : .regular)).foregroundStyle(dim && !hover.on ? .secondary : .primary)
            if !under.isEmpty { Text(under).font(.system(size: 11)).foregroundStyle(.secondary) }
        }
        .monospacedDigit()
        .lineLimit(1)
        .truncationMode(.tail)
    }

    /// Projet et modèle ; le temps d'une action, ce qu'elle donne.
    private var detail: String {
        if copied { return tr("Copiée : colle-la dans un terminal") }
        if let issue { return tr("Ouverture ratée : \(issue.why)") }
        if opening { return tr("Ouverture…") }
        var p = [line.project, line.info?.model.map(ModelName.short)].compactMap { $0 }
        if line.live?.background == true { p.append(tr("tâche de fond")) }
        // Sans modèle lu, l'agent dit au moins de quoi il s'agit.
        if line.info == nil, !hide { p.append(line.agent) }
        return p.joined(separator: " · ")
    }

    private var state: String {
        guard let x = line.live else { return tr("fermée") }
        switch x.phase {
        case .waiting: return x.asks ?? tr("à lire")
        case .working: return tr("travaille")
        case .idle: return tr("inactive")
        }
    }

    private var cost: (String, String) {
        guard let u = line.use, u.replies > 0 else { return ("—", "") }
        if u.dollars == 0, u.unpriced { return (tr("sans tarif"), "") }
        if let p = u.points { return (QuotaFocus.share(p, some: true), Fmt.roughDollars(u.dollars)) }
        return (Fmt.roughDollars(u.dollars), tr("\(Fmt.unitDollars(u.dollars / Double(u.replies))) / rép."))
    }

    /// Même code que la liste du panneau : carré bloquée, disque à lire, disque ou triangle en travail, cercle inactive.
    @ViewBuilder private var mark: some View {
        if let x = line.live {
            Group {
                switch x.phase {
                case .waiting: WaitMark(blocked: x.blocked, size: 8)
                case .working:
                    if Access.shapes { Image(systemName: "play.fill").font(.system(size: 9)).foregroundStyle(SessionInk.working) } else { Circle().fill(SessionInk.working) }
                case .idle: Circle().stroke(SessionInk.idle, lineWidth: 1.4)
                }
            }
            .frame(width: 8, height: 8)
            .padding(2)
            .background(Circle().fill(settingsPage))
        }
    }

    @ViewBuilder private var action: some View {
        let look: (symbol: String, help: String)? = switch way {
        case .open(let x): ("arrow.up.forward.app", tr("Ouvrir dans \(x.host.label)"))
        case .reopen(_, let app): ("arrow.up.forward.app", tr("Rouvrir dans \(app)"))
        case .app(_, let app): ("arrow.up.forward.app", tr("Ouvrir \(app) : pas de lien direct vers cette session"))
        case .command: (copied ? "checkmark" : "terminal", tr("Copier la commande qui la reprend dans un terminal"))
        case .none: nil
        }
        if issue?.automation == true {
            Button("Autoriser") { NSWorkspace.shared.open(OpenIssue.automationSettings) }.controlSize(.small).fixedSize()
                .help("Réglages Système, Confidentialité et sécurité, Automatisation")
        } else if let look {
            RowAction(symbol: look.symbol, help: look.help, name: line.name) { activity.perform(way, id: line.id) }
        } else {
            Color.clear.frame(width: Col.action, height: Col.action).contentShape(Rectangle()).help(reason)
        }
    }

    private var reason: String { if case .none(let r) = way { return r }; return "" }

    @ViewBuilder private var menu: some View {
        switch way {
        case .open(let x): Button("Ouvrir dans \(x.host.label)") { activity.perform(way, id: line.id) }
        case .reopen(_, let app): Button("Rouvrir dans \(app)") { activity.perform(way, id: line.id) }
        case .app(_, let app): Button("Ouvrir \(app)") { activity.perform(way, id: line.id) }
        case .command: Button("Copier la commande de reprise") { activity.perform(way, id: line.id) }
        case .none(let why): Text(why)
        }
        if let x = line.live, x.unread { Button("Marquer comme vue") { live.markSeen(x) } }
        if let f = line.info?.folder ?? line.live?.folder, !hide {
            Button("Afficher le dossier dans le Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: f) }
        }
    }

    private var spoken: String {
        var p = [line.name]
        if let x = line.live { p = [SessionList.spoken(x, hideNames: hide)] } else { p += [tr("fermée"), line.project ?? ""] }
        if let m = line.info?.model { p.append(ModelName.short(m)) }
        if let c = line.info?.context { p.append(tr("contexte de \(Int(c / 1000)) mille tokens")) }
        if line.use != nil { p.append(cost.0) }
        return Fmt.aloud(p.filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

private struct RowAction: View {
    @StateObject private var hover = Flag()
    let symbol: String
    let help: String
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                .foregroundStyle(hover.on ? .primary : .secondary)
                .frame(width: SessionTable.Col.action, height: SessionTable.Col.action)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(hover.on ? 0.12 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
        .help(help)
        .accessibilityLabel("\(help) : \(name)")
    }
}
