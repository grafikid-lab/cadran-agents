import Combine
import SwiftUI
import ServiceManagement
import UniformTypeIdentifiers

/// Zones de la fenêtre des réglages, dans l'ordre de la colonne : le tableau de bord d'abord, puis ce qui se règle.
enum SettingsTab: String, CaseIterable, Identifiable {
    case activity, services, sessions, panel, alerts, general
    var id: String { rawValue }

    var label: String {
        switch self {
        case .services: tr("Services")
        case .sessions: tr("Sessions")
        case .activity: tr("Activité")
        case .panel: tr("Panneau")
        case .alerts: tr("Alertes")
        case .general: tr("Général")
        }
    }

    var symbol: String {
        switch self {
        case .services: "gauge.medium"
        case .sessions: "list.bullet"
        case .activity: "chart.bar"
        case .panel: "rectangle.righthalf.inset.filled"
        case .alerts: "bell"
        case .general: "gearshape"
        }
    }

    /// Le tableau d'Activité a deux colonnes ; les autres pages, une.
    @MainActor var width: CGFloat {
        guard self == .activity else { return 520 }
        let room = (NSScreen.main?.visibleFrame.width ?? 1440) - InkColumn.width
        return min(880, max(760, room))
    }

    /// La page seule, sans la colonne.
    @MainActor
    func view(prefs: Prefs, store: UsageStore) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(label).font(.system(size: 22, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    if self == .activity { Spacer(minLength: 0); ActivityPeriods(store: store) }
                }
                .frame(height: 26)
                .padding(.bottom, -8)
                switch self {
                case .services: ServicesSettings(prefs: prefs, store: store)
                case .sessions: SessionsSettings(prefs: prefs)
                case .activity: ActivitySettings(prefs: prefs, store: store)
                case .panel: PanelSettings(prefs: prefs)
                case .alerts: AlertSettings()
                case .general: GeneralSettings(prefs: prefs, store: store)
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 2)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: width)
        .background(settingsPage.ignoresSafeArea())
    }
}

/// Zone affichée, gardée hors de la vue pour que l'app puisse en ouvrir une.
final class SettingsNav: ObservableObject {
    @Published var tab: SettingsTab = .activity
    /// Hauteur laissée par l'utilisateur, pour les pages étroites et pour le tableau d'Activité.
    fileprivate var heights: [Bool: CGFloat] = [:]
    fileprivate var bag = Set<AnyCancellable>()
}

private struct SettingsRoot: View {
    @ObservedObject var nav: SettingsNav
    let prefs: Prefs
    let store: UsageStore

    var body: some View {
        HStack(spacing: 0) {
            InkColumn(nav: nav)
            // Une page neuve par zone : le défilement repart du haut.
            nav.tab.view(prefs: prefs, store: store).id(nav.tab)
        }
        .frame(minHeight: 380, maxHeight: .infinity)
    }
}

/// La navigation reprend le panneau : une colonne d'encre, où la zone choisie s'ouvre sur la page comme la bulle.
private struct InkColumn: View {
    static let width: CGFloat = 172
    private static let row: CGFloat = 40
    @Environment(\.accessibilityReduceMotion) private var still
    @ObservedObject var nav: SettingsNav

    var body: some View {
        let all = SettingsTab.allCases
        let i = all.firstIndex(of: nav.tab) ?? 0
        ZStack(alignment: .topTrailing) {
            InkShape(edge: .right, radius: 11, fillet: 11)
                .fill(settingsPage)
                .frame(width: Self.width - 12, height: Self.row)
                .offset(y: CGFloat(i) * Self.row)
                .animation(still ? nil : .easeOut(duration: 0.2), value: nav.tab)
            VStack(spacing: 0) {
                ForEach(all) { tab in
                    InkTab(tab: tab, on: tab == nav.tab) { nav.tab = tab }
                        .frame(width: Self.width - 12, height: Self.row)
                }
            }
        }
        .padding(.top, 20)
        .frame(width: Self.width, alignment: .topTrailing)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(panelInk.ignoresSafeArea())
        // Flèches du clavier, comme dans une barre latérale native.
        .focusable()
        .focusEffectDisabled()
        .onMoveCommand { d in
            if d == .down, i + 1 < all.count { nav.tab = all[i + 1] }
            if d == .up, i > 0 { nav.tab = all[i - 1] }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Réglages")
    }
}

private struct InkTab: View {
    @StateObject private var hover = Flag()
    let tab: SettingsTab
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: tab.symbol).font(.system(size: 15, weight: .medium)).frame(width: 22)
                Text(tab.label).font(.system(size: 13.5, weight: on ? .semibold : .medium))
                Spacer(minLength: 0)
            }
            .padding(.leading, 12)
            .frame(maxHeight: .infinity)
            .foregroundStyle(on ? Color.primary : .white.opacity(hover.on ? 1 : 0.7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Fenêtre des réglages : la colonne à gauche, la page à droite. Hauteur modifiable, largeur fixée par la page.
@MainActor
func makeSettingsWindow(prefs: Prefs, store: UsageStore, nav: SettingsNav = SettingsNav()) -> NSWindow {
    let hc = NSHostingController(rootView: SettingsRoot(nav: nav, prefs: prefs, store: store))
    hc.sizingOptions = [.minSize, .maxSize]
    let w = NSWindow(contentViewController: hc)
    w.title = tr("Réglages")
    w.titleVisibility = .hidden
    w.titlebarAppearsTransparent = true
    w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
    w.isReleasedWhenClosed = false
    w.setContentSize(settingsSize(nav.tab, nav))
    // La page change de largeur : la fenêtre suit, coin haut gauche fixe, sans sortir de l'écran.
    nav.$tab.removeDuplicates().dropFirst().sink { [weak w, unowned nav] tab in
        guard let w, let now = w.contentView?.bounds.size else { return }
        let wide = tab == .activity, was = nav.tab == .activity
        guard wide != was else { return }
        nav.heights[was] = now.height
        let size = settingsSize(tab, nav)
        DispatchQueue.main.async {
            var f = w.frame
            f.origin.y += f.height - size.height
            f.size = size
            if let s = w.screen?.visibleFrame {
                f.origin.x = max(s.minX, min(f.origin.x, s.maxX - f.width))
                f.origin.y = max(s.minY, f.origin.y)
            }
            // D'un coup : animée, la fenêtre gardait parfois l'ancienne largeur, menu et colonne de droite coupés.
            w.setFrame(f, display: true)
        }
    }.store(in: &nav.bag)
    return w
}

/// Taille de la fenêtre pour une page : sa largeur, et la dernière hauteur choisie pour ce genre de page.
@MainActor private func settingsSize(_ tab: SettingsTab, _ nav: SettingsNav) -> NSSize {
    let room = (NSScreen.main?.visibleFrame.height ?? 800) - 40, wide = tab == .activity
    return NSSize(width: InkColumn.width + tab.width, height: min(nav.heights[wide] ?? (wide ? 860 : 720), room))
}

private struct ServicesSettings: View {
    @ObservedObject var prefs: Prefs
    @ObservedObject var store: UsageStore

    var body: some View {
        let on = prefs.activeProviders
        // Ceux de ce Mac d'abord.
        let off = ProviderID.allCases.filter { !on.contains($0) }
        let sorted = off.filter(ServiceFinder.found) + off.filter { !ServiceFinder.found($0) }

        SettingGroup {
            ForEach(on) { ServiceRow(id: $0, prefs: prefs, store: store) }
            if !sorted.isEmpty {
                SettingRow(title: Text("Ajouter").foregroundColor(.secondary)) {
                    // Trois par ligne au plus : cinq noms d'affilée dépassent la page.
                    VStack(alignment: .trailing, spacing: 8) {
                        ForEach(Array(stride(from: 0, to: sorted.count, by: 3)), id: \.self) { i in
                            HStack(spacing: 8) {
                                ForEach(sorted[i..<min(i + 3, sorted.count)]) { id in
                                    Button { store.show(id, true) } label: { Label(id.name, systemImage: "plus") }
                                        .help(ServiceFinder.found(id) ? "Trouvé sur ce Mac, non affiché" : "Non trouvé sur ce Mac")
                                        .accessibilityLabel("Afficher \(id.name)")
                                }
                            }
                        }
                    }
                }
            }
        }

        SettingGroup(title: Text("L'anneau montre"), help: Text("Le trait blanc marque le temps écoulé : tant que la couleur s'arrête avant lui, tu as de la marge. Un point à côté du chiffre prévient qu'une autre limite est épuisée, ou que la semaine ne tiendra pas jusqu'à sa remise à zéro. La bulle affiche toujours les deux fenêtres, et le coût de la semaine en équivalent API (tarifs publics ; ton forfait ne facture pas ce montant).")) {
            Segments(name: tr("L'anneau montre"), selection: $prefs.ringMetric, choices: [
                ring(.short, tr("5 heures")), ring(.long, tr("La semaine")), ring(.highest, tr("La plus consommée")),
            ], wide: true)
        }

        SettingGroup(title: Text("Lecture des quotas")) {
            SettingRow(title: Text("Rythme"), help: Text(prefs.economy
                       ? "Économe : chaque service toutes les 10 minutes, pour ménager la batterie."
                       : "Automatique : Antigravity toutes les 2 minutes, Codex et Claude Code toutes les 3, les autres toutes les 5.")) {
                Segments(name: tr("Rythme"), selection: $prefs.economy, choices: [Choice(false, tr("Automatique")), Choice(true, tr("Économe"))])
            }
            SettingRow(title: Text("Tout relire")) {
                Button("Actualiser maintenant") { store.refresh(force: true) }
            }
        }
    }

    private func ring(_ m: RingMetric, _ label: String) -> Choice<RingMetric> {
        Choice(m, label, glyph: AnyView(RingGlyph(metric: m, color: prefs.color(prefs.activeProviders.first ?? .claude))))
    }
}

/// Un service sur une ligne ; un clic déplie sa couleur, l'app qu'il ouvre et l'état du relevé.
private struct ServiceRow: View {
    let id: ProviderID
    @ObservedObject var prefs: Prefs
    @ObservedObject var store: UsageStore
    @StateObject private var open = Flag()
    @StateObject private var hover = Flag()

    /// Quelque chose à dire tout de suite : illisible, ancien ou à réparer.
    private var trouble: Bool {
        if case .unavailable = store.state(id) { return true }
        return store.fix(id) != nil || store.isStale(id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                Button { open.on.toggle() } label: {
                    HStack(spacing: 12) {
                        disc
                        HStack(spacing: 6) {
                            Text(id.name).fontWeight(.semibold)
                            Text(store.plan(id)).foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                        Spacer(minLength: 8)
                        figures
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                            .rotationEffect(.degrees(open.on ? 90 : 0))
                            .foregroundStyle(hover.on ? .primary : .secondary)
                            .frame(width: 14)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hover.on = $0 }
                .accessibilityHint("Couleur, application et état")
                .accessibilityValue(open.on ? "Déplié" : "Replié")
                Button { store.show(id, false) } label: { Image(systemName: "minus").frame(width: 14, height: 14) }
                    .disabled(!store.canHide(id))
                    .help(store.canHide(id) ? "Retirer l'anneau. Ses sessions restent listées." : "Le panneau garde au moins un service ou les sessions.")
                    .accessibilityLabel("Retirer \(id.name)")
            }
            .frame(minHeight: 54)
            if trouble || open.on {
                ServiceStatus(id: id, prefs: prefs, store: store, figures: false).padding(.leading, 48).padding(.bottom, 10)
            }
            if open.on { details.padding(.leading, 48).padding(.bottom, 12) }
        }
    }

    private var disc: some View {
        ZStack {
            Circle().fill(panelInk)
            let unlimited = store.state(id).isNoLimits
            let percent = store.ringPercent(id)
            let f = unlimited ? 1 : (percent ?? 0) / 100
            if !unlimited { Circle().stroke(.white.opacity(0.16), lineWidth: 2.5).padding(3) }
            // Sans plafond lisible : contour pointillé, comme dans le panneau.
            // Rien de lu : pas d'arc du tout, le minimum visible passerait pour un début de consommation.
            Circle().trim(from: 0, to: unlimited || percent != nil ? max(0.02, f) : 0)
                .stroke(prefs.ringStyle(id, fraction: f),
                        style: StrokeStyle(lineWidth: unlimited ? 1.5 : 2.5, lineCap: .round, dash: unlimited ? [0.1, 4] : []))
                .rotationEffect(.degrees(-90))
                .padding(3)
            ProviderMark(id: id).padding(10)
        }
        .frame(width: 36, height: 36)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var figures: some View {
        switch store.state(id) {
        case .ok(let u):
            HStack(spacing: 14) {
                ForEach([u.short, u.long].compactMap { $0 }, id: \.label) { w in
                    HStack(spacing: 5) {
                        Text(w.label).foregroundStyle(.secondary)
                        Text(Fmt.used(w.effectivePercent)).fontWeight(.semibold).monospacedDigit()
                            .foregroundStyle(store.isStale(id) ? .secondary : .primary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
            }
        case .loading: Text("Lecture…").foregroundStyle(.secondary)
        case .noLimits: Text("Sans plafond lisible").foregroundStyle(.secondary)
        case .unavailable: EmptyView()
        }
    }

    private var details: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
            GridRow {
                Text("Un clic ouvre").foregroundStyle(.secondary)
                OpenTargetMenu(id: id, prefs: prefs)
            }
            GridRow {
                Text("Couleur").foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    ColorPicker("Couleur de \(id.name)", selection: Binding(get: { prefs.color(id) }, set: {
                        prefs.colors[id] = $0.hexString
                        if id == .antigravity { prefs.antigravityGradient = false }
                    }), supportsOpacity: false)
                    .labelsHidden()
                    .help(id == .antigravity && prefs.antigravityGradient
                          ? "Choisir une couleur unie remplace le dégradé" : "Couleur de l'anneau")
                    if id == .antigravity && !prefs.antigravityGradient {
                        Button("Dégradé") { prefs.antigravityGradient = true }
                            .controlSize(.small)
                            .help("Revenir au dégradé du logo Antigravity")
                    }
                }
            }
            if id == .antigravity {
                GridRow {
                    Text("Groupe suivi").foregroundStyle(.secondary)
                    Picker("Groupe suivi", selection: $prefs.antigravityModel) {
                        Text("Le plus consommé").tag("")
                        ForEach(store.antigravityGroups) { g in
                            Text(AntigravityProvider.shortName(g.name)).tag(g.name)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(store.antigravityGroups.isEmpty)
                }
            }
        }
    }
}

private struct SessionsSettings: View {
    @ObservedObject var prefs: Prefs

    var body: some View {
        SettingGroup {
            // Sans aucun anneau, les sessions sont tout ce que montre le panneau.
            SwitchRow(title: Text("Afficher les sessions ouvertes"),
                      help: Text("L'anneau en tête de colonne compte les sessions qui t'attendent ; survolé, il ouvre la liste, cliqué, il l'épingle ouverte. Un clic sur une session l'ouvre dans son logiciel. Lu en local, sans rien envoyer."),
                      isOn: Binding(get: { prefs.showSessions }, set: { if $0 || !prefs.activeProviders.isEmpty { prefs.showSessions = $0 } }))
                .disabled(prefs.showSessions && prefs.activeProviders.isEmpty)
            if prefs.showSessions, prefs.activeProviders.isEmpty {
                SettingNote(text: Text("Aucun service affiché : les sessions sont tout ce que montre le panneau."))
            }
            Group {
                SwitchRow(title: Text("Masquer les noms et les dossiers"),
                          help: Text("Pour un partage d'écran : la liste ne montre que le service et l'état."),
                          isOn: $prefs.hideSessionNames)
                SwitchRow(title: Text("Seulement en travail et en attente"),
                          help: Text("Cache les sessions inactives, sauf celles épinglées dans la liste."),
                          isOn: $prefs.sessionsActiveOnly)
            }
            .disabled(!prefs.showSessions)
        }

        SettingGroup(title: Text("Garder les inactives depuis moins de"),
                     help: Text("Au-delà, une session inactive quitte la liste. Celles en travail, en attente ou épinglées restent.")) {
            Segments(name: tr("Garder les inactives depuis moins de"), selection: $prefs.sessionWindowHours, choices: [
                Choice(2, tr("2 heures")), Choice(12, tr("12 heures")), Choice(24, tr("24 heures")), Choice(72, tr("3 jours")),
            ], wide: true)
            .disabled(!prefs.showSessions || prefs.sessionsActiveOnly)
        }

        SettingGroup {
            SettingRow(title: Text("Maximum de sessions"), detail: Text("La liste dépliée défile jusqu'à ce nombre.")) {
                NumberField(name: Text("Maximum de sessions"), value: $prefs.sessionMax, range: 1...999, step: 10)
            }
            .disabled(!prefs.showSessions)
        }

        if prefs.showSessions {
            SettingGroup(title: Text("Logiciels"), help: Text("Tous les agents reconnus sont suivis, même sans anneau : Codex, Claude Code, Antigravity, Copilot, Vibe, opencode et Hermes. Pour masquer les sessions d'un logiciel, sers-toi du filtre en tête de la liste. Cursor ne dit pas où en sont ses sessions.")) {
                SettingRow(title: Text("Règles personnelles"),
                           detail: Text("Nomme un logiciel que l'app ne reconnaît pas et dis comment l'ouvrir : l'app, le dossier ou un lien.")) {
                    Button("Modifier…") { HostRule.reveal() }
                }
            }
        }
    }
}

private struct PanelSettings: View {
    @ObservedObject var prefs: Prefs
    /// Taille affichée : celle du réglage, sauf si l'écran est trop petit.
    private var shownScale: Double { Double(prefs.panelLayout.s / EdgeLayout.base) }

    /// Une couleur par anneau du panneau, sessions en tête.
    private var colors: [Color] {
        (prefs.showSessions ? [Color(white: 0.8)] : []) + prefs.activeProviders.map { prefs.color($0) }
    }

    var body: some View {
        SettingGroup {
            ScreenPicker(prefs: prefs, colors: colors, scale: Double(prefs.panelLayout.s)).frame(height: 236)
            SettingNote(text: Text("Clique un emplacement, ou glisse le panneau le long d'un bord.")).padding(.bottom, 8)
            if NSScreen.screens.count > 1 {
                SettingRow(title: Text("Écran")) {
                    // Écran choisi débranché : le panneau est sur le principal, le menu le dit aussi.
                    let known = NSScreen.screens.contains { $0.uuid == prefs.screenID }
                    Picker("Écran", selection: Binding(get: { known ? prefs.screenID : NSScreen.screens[0].uuid }, set: { prefs.screenID = $0 })) {
                        ForEach(NSScreen.screens, id: \.uuid) { Text($0.localizedName).tag($0.uuid) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            SettingRow(title: Text("Taille"), detail: shownScale < prefs.scale - 0.005
                       ? Text("Affiché à \(Fmt.percent(shownScale * 100)) : à la taille choisie, le panneau ne tient pas sur cet écran.") : nil) {
                HStack {
                    // En points entiers : par pas de 0,05, l'arrondi arrêtait le curseur avant le maximum.
                    Slider(value: Binding(get: { (prefs.scale * 100).rounded() }, set: { prefs.scale = $0 / 100 }),
                           in: (Prefs.scaleRange.lowerBound * 100).rounded()...(Prefs.scaleRange.upperBound * 100).rounded(), step: 5) { Text("Taille") }
                        .labelsHidden()
                    Text(Fmt.percent(prefs.scale * 100))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 48, alignment: .trailing)
                }
                .frame(width: 250)
            }
        }

        SettingGroup(title: Text("Quand la souris est ailleurs")) {
            Segments(name: tr("Quand la souris est ailleurs"), selection: Binding(get: { prefs.rest }, set: { prefs.rest = $0 }),
                     choices: RestStyle.allCases.map { Choice($0, $0.label, glyph: AnyView(RestGlyph(rest: $0, edge: prefs.edge))) }, wide: true)
            RestNote(rest: prefs.rest).padding(.top, 8)
        }

        SettingGroup(title: Text("Affichage")) {
            SwitchRow(title: Text("Masquer pendant une app en plein écran"), isOn: $prefs.hideInFullScreen)
            ShortcutSettings()
        }
    }
}

/// Ce que devient le panneau au repos, en une phrase.
private struct RestNote: View {
    let rest: RestStyle

    var body: some View {
        Text(rest == .full ? "Le panneau reste entier."
             : rest == .narrow ? "Petits anneaux et chiffres. Le panneau entier revient au survol."
             : "Un trait par service, plus long quand le quota se remplit. Le panneau entier revient au survol.")
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}

/// Au repos : complet, étroit ou rentré (page d'accueil).
struct RestPicker: View {
    @ObservedObject var prefs: Prefs

    var body: some View {
        Picker(selection: Binding(get: { prefs.rest }, set: { prefs.rest = $0 })) {
            ForEach(RestStyle.allCases) { Text($0.label).tag($0) }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Quand la souris est ailleurs")
                RestNote(rest: prefs.rest)
            }
        }
        .pickerStyle(.segmented)
    }
}

private struct GeneralSettings: View {
    @ObservedObject var prefs: Prefs
    @ObservedObject var store: UsageStore
    @ObservedObject var login = LoginItem.shared
    @ObservedObject var updater = Updater.shared
    @ObservedObject var prices = PriceList.shared

    var body: some View {
        SettingGroup {
            SwitchRow(title: Text("Ouvrir à l'ouverture de session"), isOn: Binding(get: { login.enabled }, set: { login.set($0) }))
            if let e = login.error { SettingNote(text: Text(e), alert: true) }
            if login.waiting {
                SettingRow(title: Text("macOS attend ton accord pour l'ouvrir à la connexion.")) {
                    Button("Ouvrir les réglages") { SMAppService.openSystemSettingsLoginItems() }
                }
            }
        }
        .onAppear { login.read() }

        SettingGroup(title: Text("Mises à jour")) {
            UpdateStatusRow(updater: updater)
            SwitchRow(title: Text("Rechercher automatiquement chaque jour"), isOn: $updater.autoCheck)
            SwitchRow(title: Text("Garder les prix à jour"),
                      detail: Text("Liste du \(prices.updated.isEmpty ? "—" : prices.updated)"),
                      help: Text("Télécharge une fois par jour la liste publique des tarifs API depuis GitHub, pour chiffrer les nouveaux modèles sans attendre une version de l'app. Rien sur ton usage n'est envoyé."),
                      isOn: $prices.keepUpdated)
            SettingRow(title: Text("Version installée")) {
                Text(updater.build.isEmpty ? updater.current : "\(updater.current) (build \(updater.build))")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }

        SettingGroup(title: Text("Application")) {
            SettingRow(title: Text("Apparence par défaut"),
                       detail: Text("Remet les couleurs, le bord, la position, la taille et le repos d'origine")) {
                Button("Rétablir") { prefs.resetAppearance() }
            }
            SettingRow(title: Text("Revoir l'accueil")) {
                Button("Ouvrir") { WelcomeWindow.shared.show() }
            }
            SettingRow(title: Text("Quitter Cadran Agents")) {
                Button("Quitter") { NSApp.terminate(nil) }
            }
        }
    }
}

/// Notifications de macOS : coupées d'office, l'accord se demande ici.
private struct AlertSettings: View {
    @ObservedObject var notifier = Notifier.shared

    var body: some View {
        SettingGroup {
            SwitchRow(title: Text("Me prévenir"), detail: Text("Une seule alerte par situation, sans son. Un tour simplement fini n'en donne jamais."),
                      isOn: Binding(get: { notifier.on }, set: { notifier.set($0) }))
            if notifier.on, notifier.denied {
                SettingRow(title: Text("macOS bloque les notifications de Cadran Agents.")) {
                    Button("Ouvrir les réglages") { NSWorkspace.shared.open(Notifier.systemSettings) }
                }
            }
            if let e = notifier.error { SettingNote(text: Text(e), alert: true) }
        }
        .onAppear { if notifier.on { notifier.check() } }

        SettingGroup(title: Text("M'alerter quand")) {
            SwitchRow(title: Text("Une session est bloquée"), isOn: $notifier.sessions)
            SwitchRow(title: Text("Un quota épuisé revient"), isOn: $notifier.quotaBack)
            SettingRow(title: Text("Un quota dépasse")) {
                Segments(name: tr("Un quota dépasse"), selection: $notifier.threshold,
                         choices: [Choice(0, tr("Jamais")), Choice(80, Fmt.percent(80)), Choice(95, Fmt.percent(95))])
            }
        }
        .disabled(!notifier.on)
    }
}

/// `missing` : l'app prévue n'a pas pu s'ouvrir, on le dit dans le panneau de choix. Vrai si une app est choisie.
@MainActor @discardableResult
func chooseApp(for id: ProviderID, missing: String? = nil) -> Bool {
    let panel = NSOpenPanel()
    if let missing {
        panel.message = tr("\(missing) est introuvable. Choisis l'application à ouvrir pour \(id.name).")
        NSApp.activate(ignoringOtherApps: true)
    }
    panel.title = tr("Application à ouvrir pour \(id.name)")
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    panel.allowedContentTypes = [.applicationBundle]
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    guard panel.runModal() == .OK, let url = panel.url else { return false }
    Prefs.shared.openTargets[id] = url.path
    return true
}

/// Ouverture à la connexion (SMAppService ; exige l'app empaquetée).
@MainActor
final class LoginItem: ObservableObject {
    static let shared = LoginItem()
    @Published private(set) var enabled = SMAppService.mainApp.status == .enabled
    /// Inscrite, mais désactivée dans Réglages Système, Ouverture.
    @Published private(set) var waiting = SMAppService.mainApp.status == .requiresApproval
    @Published private(set) var error: String?

    /// Le réglage se change aussi dans macOS.
    func read() {
        enabled = SMAppService.mainApp.status == .enabled
        waiting = SMAppService.mainApp.status == .requiresApproval
    }

    func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            error = nil
        } catch {
            // Refus déjà connu de macOS : `waiting` propose le bon réglage, l'erreur n'ajouterait rien.
            self.error = SMAppService.mainApp.status == .requiresApproval ? nil
                : tr("Impossible : \(error.localizedDescription). Lance Cadran Agents depuis /Applications.")
        }
        read()
    }
}

/// Ce qu'ouvre un clic sur l'anneau, modifiable sur place.
private struct OpenTargetMenu: View {
    let id: ProviderID
    @ObservedObject var prefs: Prefs

    var body: some View {
        Menu {
            Button("Choisir une application…") { chooseApp(for: id) }
            if prefs.openTargets[id] != id.defaultOpenTarget {
                Button("Revenir à \(((id.defaultOpenTarget as NSString).lastPathComponent as NSString).deletingPathExtension)") { prefs.openTargets[id] = id.defaultOpenTarget }
            }
        } label: {
            HStack(spacing: 3) {
                Text(prefs.openTargetName(id))
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Application ouverte par un clic sur l'anneau : \(prefs.openTargetPath(id))")
        .accessibilityLabel("\(id.name) : application à ouvrir, \(prefs.openTargetName(id))")
    }
}

/// État de la mise à jour et action correspondante.
private struct UpdateStatusRow: View {
    @ObservedObject var updater: Updater

    var body: some View {
        switch updater.phase {
        case .available(let r):
            SettingRow(title: Text("Version \(r.version) disponible"),
                       detail: Text(r.installable
                 ? "Télécharge la version sur GitHub, vérifie son empreinte SHA-256, remplace l'app et la relance. Tes réglages sont conservés."
                 : "Cette version ne s'installe pas d'un clic : le bouton ouvre sa page GitHub.")) {
                VStack(alignment: .trailing, spacing: 6) {
                    Button(r.installable ? "Mettre à jour et relancer" : "Télécharger") { updater.install() }
                        .buttonStyle(.borderedProminent)
                    Link("Nouveautés", destination: r.page)
                }
                .fixedSize()
            }
        case .checking:
            SettingRow(title: Text("Recherche en cours…")) { ProgressView().controlSize(.small) }
        case .installing(let step):
            SettingRow(title: Text(step)) { ProgressView().controlSize(.small) }
        case .failed(let message):
            SettingRow(title: Text(message).foregroundColor(.red)) { Button("Réessayer") { updater.check() } }
        case .upToDate, .idle:
            SettingRow(title: Text(updater.phase == .upToDate ? "Cadran Agents est à jour" : "Dernière vérification")) {
                HStack(spacing: 10) {
                    if let d = updater.lastCheck {
                        Text(d.formatted(date: Calendar.current.isDateInToday(d) ? .omitted : .abbreviated, time: .shortened))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Button("Rechercher") { updater.check() }
                }
            }
        }
    }
}
