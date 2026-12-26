import AppKit
import SwiftUI
import Carbon.HIToolbox
import Combine

/// Panneau sans bordure, collé au bord de l'écran. Il ne prend le clavier que sur demande
/// (raccourci, menu, VoiceOver), jamais au survol ni au clic.
final class EdgeNSPanel: NSPanel {
    var allowsKey = false
    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }
}

private final class FirstMouseHostingView<V: View>: NSHostingView<V> {
    /// Curseur imposé par le contrôleur (main ouverte ou fermée). AppKit et SwiftUI
    /// remettent la flèche en traitant chaque événement souris : on le réapplique après eux.
    var forcedCursor: NSCursor?

    /// Menu du clic droit, selon l'endroit visé.
    var contextMenu: () -> NSMenu? = { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func rightMouseDown(with event: NSEvent) {
        if let m = contextMenu() { NSMenu.popUpContextMenu(m, with: event, for: self) }
    }
    override func mouseMoved(with event: NSEvent) { super.mouseMoved(with: event); forcedCursor?.set() }
    override func mouseDown(with event: NSEvent) { super.mouseDown(with: event); forcedCursor?.set() }
    override func mouseDragged(with event: NSEvent) { super.mouseDragged(with: event); forcedCursor?.set() }
    override func mouseUp(with event: NSEvent) { super.mouseUp(with: event); forcedCursor?.set() }
    override func cursorUpdate(with event: NSEvent) {
        if let c = forcedCursor { c.set() } else { super.cursorUpdate(with: event) }
    }
}

@MainActor
final class EdgePanelController {
    let panel: EdgeNSPanel
    let state = PanelState()
    private let prefs = Prefs.shared
    private let store = UsageStore.shared
    private var host: FirstMouseHostingView<EdgeView>!
    private var monitors: [Any] = []
    private var bag = Set<AnyCancellable>()
    private var leaveWork: DispatchWorkItem?
    private var retractWork: DispatchWorkItem?
    /// Panneau rentré : il attend un court arrêt de la souris avant de sortir.
    private var openWork: DispatchWorkItem?
    /// Glisser le long du bord : position de la souris et du panneau au moment du clic
    /// (y et haut du panneau sur un bord latéral, x et gauche du panneau en haut).
    private var dragStart: (mouse: CGFloat, panel: CGFloat)?
    /// Vrai quand CadranAgents a mis une main (ouverte ou fermée) comme curseur.
    private var handCursor = false

    /// CadranAgents n'est jamais l'app active : sans ce réglage de la session WindowServer,
    /// le système remet la flèche dès que la souris bouge. API privée (CoreGraphics),
    /// cherchée à l'exécution : si elle manque, on garde simplement la flèche.
    private static func allowCursorInBackground() {
        typealias DefConn = @convention(c) () -> Int32
        typealias SetProp = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        let h = dlopen(nil, RTLD_NOW)
        guard let c = dlsym(h, "_CGSDefaultConnection"), let p = dlsym(h, "CGSSetConnectionProperty") else { return }
        let conn = unsafeBitCast(c, to: DefConn.self)()
        _ = unsafeBitCast(p, to: SetProp.self)(conn, conn, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }

    init(openSettings: @escaping () -> Void) {
        Self.allowCursorInBackground()
        SlowPulse.layered = true
        panel = EdgeNSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.ignoresMouseEvents = true
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = Self.spaces(fullScreen: !prefs.hideInFullScreen)

        let root = EdgeView(prefs: prefs, store: store, panel: state, openSettings: openSettings)
        host = FirstMouseHostingView(rootView: root)
        host.sizingOptions = []
        host.contextMenu = { [weak self] in self?.menu(openSettings: openSettings) }
        panel.contentView = host

        // Repositionne à chaque réglage qui change la géométrie.
        Publishers.MergeMany(
            prefs.$edge.map { _ in () }.eraseToAnyPublisher(),
            prefs.$verticalPosition.map { _ in () }.eraseToAnyPublisher(),
            prefs.$horizontalPosition.map { _ in () }.eraseToAnyPublisher(),
            prefs.$scale.map { _ in () }.eraseToAnyPublisher(),
            prefs.$screenID.map { _ in () }.eraseToAnyPublisher(),
            prefs.$enabled.map { _ in () }.eraseToAnyPublisher(),
            prefs.$showSessions.map { _ in () }.eraseToAnyPublisher()
        )
        // La file principale, pas la boucle d'événements : celle-ci attend la fin du glisser d'un curseur.
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in self?.place() }
        .store(in: &bag)

        prefs.$panelVisible.receive(on: RunLoop.main).sink { [weak self] v in
            guard let self else { return }
            if v { self.show() } else { self.panel.orderOut(nil) }
        }.store(in: &bag)

        prefs.$hideInFullScreen.receive(on: RunLoop.main).sink { [weak self] _ in self?.updateSpaces() }.store(in: &bag)

        prefs.$showSessions.receive(on: RunLoop.main).sink { [weak self] on in
            if on { SessionStore.shared.start(); return }
            SessionStore.shared.stop()
            self?.state.sessionsHovered = false
            // Sans son anneau, rien ne pourrait plus libérer une liste épinglée, et le panneau ne rentrerait plus.
            self?.state.sessionsPinned = false
        }.store(in: &bag)

        prefs.$autoRetract.receive(on: RunLoop.main).sink { [weak self] on in
            guard let self else { return }
            self.state.retracted = on && !(self.state.sessionsPinned && self.prefs.showSessions)
        }.store(in: &bag)

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }

        let handler: (NSEvent) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.track() }
        }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: handler) {
            monitors.append(g)
        }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { e in handler(e); return e }) {
            monitors.append(l)
        }
        if let d = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp], handler: { [weak self] e in
            let type = e.type, window = e.windowNumber, clicks = e.clickCount
            let pass = MainActor.assumeIsolated { self?.handleDrag(type, window: window, clicks: clicks) ?? true }
            return pass ? e : nil
        }) {
            monitors.append(d)
        }
        if let k = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            let code = Int(e.keyCode), flags = e.modifierFlags.intersection([.command, .option, .control]), window = e.windowNumber
            let eaten = MainActor.assumeIsolated { self?.handleKey(code, flags, window: window) ?? false }
            return eaten ? nil : e
        }) {
            monitors.append(k)
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeKeyboard() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.state.displayOptions += 1 }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self, self.prefs.hideInFullScreen, !self.state.keyboard { self.show() } }
        }
        state.showDetail = { [weak self] id in self?.openByKeyboard(at: .service(id)) }
        place()
    }

    /// Bureaux où le panneau se montre : tous, avec ou sans ceux en plein écran.
    static func spaces(fullScreen: Bool) -> NSWindow.CollectionBehavior {
        [.canJoinAllSpaces, .stationary, .ignoresCycle, fullScreen ? .fullScreenAuxiliary : .fullScreenNone]
    }

    /// Appelé au clavier, le panneau se montre même par-dessus une app en plein écran.
    private func updateSpaces() {
        // Un bureau en plein écran déjà ouvert n'accepte pas une fenêtre dont on change juste l'option :
        // le temps du clavier, elle suit le bureau actif.
        let b: NSWindow.CollectionBehavior = prefs.hideInFullScreen && state.keyboard
            ? [.moveToActiveSpace, .ignoresCycle, .fullScreenAuxiliary] : Self.spaces(fullScreen: !prefs.hideInFullScreen)
        guard panel.collectionBehavior != b else { return }
        // macOS ne réexamine pas une fenêtre déjà posée : la sortir d'abord.
        panel.orderOut(nil)
        panel.collectionBehavior = b
        show()
    }

    /// Montre le panneau si le réglage et le bureau le permettent. Un bureau en plein écran prendrait
    /// une fenêtre posée pendant qu'il est actif : on attend d'en sortir (`activeSpaceDidChange`).
    private func show() {
        guard prefs.panelVisible || state.keyboard else { return }
        if prefs.hideInFullScreen, !state.keyboard, Self.fullScreenSpace(on: screen) { return panel.orderOut(nil) }
        panel.orderFrontRegardless()
    }

    /// Le bureau actif de cet écran est-il celui d'une app en plein écran ? API privée (CoreGraphics),
    /// cherchée à l'exécution : absente, on répond non et seule l'option de la fenêtre joue.
    static func fullScreenSpace(on screen: NSScreen) -> Bool {
        typealias DefConn = @convention(c) () -> Int32
        typealias Spaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
        let h = dlopen(nil, RTLD_NOW)
        guard let c = dlsym(h, "_CGSDefaultConnection"), let f = dlsym(h, "CGSCopyManagedDisplaySpaces"),
              let list = unsafeBitCast(f, to: Spaces.self)(unsafeBitCast(c, to: DefConn.self)())?.takeRetainedValue() as? [[String: Any]] else { return false }
        let uuid = screen.uuid
        // « Main » : les écrans partagent leurs bureaux.
        let mine = list.first { $0["Display Identifier"] as? String == uuid } ?? list.first { $0["Display Identifier"] as? String == "Main" }
        return (mine?["Current Space"] as? [String: Any])?["type"] as? Int == 4
    }

    var layout: EdgeLayout { prefs.panelLayout }

    /// Lignes de la liste des sessions, comme EdgeView les calcule.
    private var listRows: Double {
        SessionList.layout(SessionStore.shared.sessions, maxRows: layout.maxListRows,
                           pinned: prefs.pinnedSessions, expanded: state.sessionsExpanded,
                           note: !SessionStore.shared.maskedWaiting.isEmpty,
                           folded: prefs.foldedGroups, cap: prefs.sessionMax).totalRows
    }

    var screen: NSScreen {
        // Écran choisi débranché : l'écran principal, jamais celui de la fenêtre active, qui change sans cesse.
        NSScreen.screens.first { $0.uuid == prefs.screenID } ?? NSScreen.screens.first ?? NSScreen.main ?? NSScreen()
    }

    func place() {
        // Écrans tous éteints ou en cours de changement : macOS prévient à nouveau quand l'un revient.
        guard !NSScreen.screens.isEmpty else { return }
        let vf = screen.visibleFrame
        let full = screen.frame
        // En haut : sous la barre des menus ; si elle est masquée, sous l'encoche.
        let top = min(vf.maxY, full.maxY - screen.safeAreaInsets.top)
        let room = CGSize(width: vf.width, height: prefs.edge == .top ? top - vf.minY : vf.height)
        if prefs.panelRoom != room { prefs.panelRoom = room }
        let L = layout
        if L.isTop {
            let w = min(L.width, vf.width), h = min(L.height, top - vf.minY)
            // horizontalPosition 0 = gauche, 1 = droite
            let x = vf.minX + (vf.width - w) * prefs.horizontalPosition
            panel.setFrame(NSRect(x: x, y: top - h, width: w, height: h), display: true)
            if prefs.panelVisible { show() }
            return
        }
        let h = min(L.height, vf.height)
        let free = vf.height - h
        // verticalPosition 0 = haut, 1 = bas
        let y = vf.maxY - h - free * prefs.verticalPosition
        // Dock du même côté : à côté de lui, pas dessous.
        let x = prefs.edge == .right ? vf.maxX - L.width : vf.minX
        panel.setFrame(NSRect(x: x, y: y, width: L.width, height: h), display: true)
        if prefs.panelVisible { show() }
    }

    // MARK: Clavier

    private var stops: [PanelStop] {
        let rows = prefs.showSessions
            ? SessionList.layout(SessionStore.shared.sessions, maxRows: layout.maxListRows, pinned: prefs.pinnedSessions, expanded: true,
                                 note: !SessionStore.shared.maskedWaiting.isEmpty, folded: prefs.foldedGroups, cap: prefs.sessionMax).rows : []
        return KeyNav.stops(sessions: rows.map(\.id), services: prefs.activeProviders)
    }

    private var currentStop: PanelStop? { state.hovered.map { .service($0) } ?? state.keySession.map { .session($0) } }

    /// Sort le panneau et lui donne le clavier. Déjà ouvert : passe à la session en attente suivante, ou ferme s'il n'y en a pas.
    func openByKeyboard(at stop: PanelStop? = nil) {
        // Seulement celles que la liste peut montrer : groupes repliés compris, mais pas au-delà du maximum.
        let list = SessionList.layout(SessionStore.shared.sessions, maxRows: layout.maxListRows, pinned: prefs.pinnedSessions,
                                      expanded: true, cap: prefs.sessionMax).rows
        let waiting = prefs.showSessions ? KeyNav.nextWaiting(list, after: state.keyboard ? state.keySession : nil) : nil
        if state.keyboard, stop == nil, waiting == nil { return closeKeyboard() }
        leaveWork?.cancel(); leaveWork = nil
        retractWork?.cancel(); retractWork = nil
        state.retracted = false
        if !state.keyboard {
            state.keyboard = true
            updateSpaces()
            panel.allowsKey = true
            SessionStore.shared.refresh()
        }
        // `nonactivatingPanel` : l'app en cours reste active, seule la frappe vient ici.
        panel.makeKeyAndOrderFront(nil)
        select(stop ?? waiting.map { .session($0) } ?? stops.first)
    }

    func closeKeyboard() {
        guard state.keyboard else { return }
        state.keyboard = false
        state.keySession = nil
        state.hovered = nil
        state.sessionsHovered = false
        if !state.sessionsPinned { state.sessionsExpanded = false }
        panel.allowsKey = false
        updateSpaces()
        // Sortir puis revenir : le seul moyen de rendre la frappe à la fenêtre précédente.
        if panel.isKeyWindow || !prefs.panelVisible { panel.orderOut(nil) }
        if prefs.panelVisible { show() }
        if prefs.autoRetract && !state.sessionsPinned { state.retracted = true }
        track()
    }

    private func select(_ stop: PanelStop?) {
        switch stop {
        case .service(let id):
            state.keySession = nil
            state.sessionsHovered = false
            state.hovered = id
            announce(store.spokenDetail(id))
        case .session(let id):
            state.hovered = nil
            state.sessionsHovered = true
            // Une session d'un groupe replié (raccourci « suivante en attente ») : le groupe s'ouvre pour la montrer.
            if let x = SessionStore.shared.sessions.first(where: { $0.id == id }) {
                let g = SessionGroup.of(x, pinned: prefs.pinnedSessions)
                if prefs.foldedGroups.contains(g) { prefs.foldedGroups.remove(g) }
            }
            let shown = SessionList.layout(SessionStore.shared.sessions, maxRows: layout.maxListRows, pinned: prefs.pinnedSessions,
                                           expanded: state.sessionsExpanded, note: !SessionStore.shared.maskedWaiting.isEmpty,
                                           folded: prefs.foldedGroups, cap: prefs.sessionMax).rows
            if !shown.contains(where: { $0.id == id }) { state.sessionsExpanded = true }
            state.keySession = id
            if let x = SessionStore.shared.sessions.first(where: { $0.id == id }) { announce(SessionList.spoken(x, hideNames: prefs.hideSessionNames)) }
        case nil: break
        }
    }

    /// La sélection n'est pas le curseur de VoiceOver : on lui dit ce qu'elle montre.
    private func announce(_ text: String) {
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// Vrai si la touche est utilisée. ⌘, ⌥ et ⌃ passent : VoiceOver et les raccourcis de l'app s'en servent.
    func handleKey(_ code: Int, _ flags: NSEvent.ModifierFlags, window: Int) -> Bool {
        guard state.keyboard, window == panel.windowNumber, flags.isEmpty else { return false }
        let now = currentStop
        var service: ProviderID?, session: AgentSession?
        switch now {
        case .service(let id): service = id
        case .session(let id): session = SessionStore.shared.sessions.first { $0.id == id }
        case nil: break
        }
        switch code {
        case kVK_Escape: closeKeyboard()
        case kVK_DownArrow: select(KeyNav.move(now, by: 1, in: stops))
        case kVK_UpArrow: select(KeyNav.move(now, by: -1, in: stops))
        case kVK_RightArrow where service != nil: select(KeyNav.move(now, by: 1, in: stops))
        case kVK_LeftArrow where service != nil: select(KeyNav.move(now, by: -1, in: stops))
        case kVK_Tab: select(KeyNav.otherGroup(now, in: stops))
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if let service {
                if store.activate(service) { closeKeyboard() } else { announce(tr("Commande copiée, colle-la dans le Terminal")) }
            } else if let session, session.canOpen {
                SessionStore.shared.open(session) { [weak self] ok in
                    if ok { self?.closeKeyboard() }
                    else if let why = SessionStore.shared.openIssues[session.id]?.why { self?.announce(tr("Ouverture ratée : \(why)")) }
                }
            } else { NSSound.beep() }
        case kVK_Space:
            if let service, store.isStale(service) || store.state(service).usage == nil {
                store.retry(service)
                announce(tr("Nouvelle lecture"))
            } else if let session, session.dismissable {
                let i = stops.firstIndex(of: .session(session.id)) ?? 0
                SessionStore.shared.markSeen(session)
                announce(session.blocked ? tr("Question ignorée") : tr("Marquée comme vue"))
                // Partie dans un groupe replié ou hors de la liste : la sélection reste à la même hauteur.
                let left = stops
                if !left.isEmpty, !left.contains(.session(session.id)) { select(left[min(i, left.count - 1)]) }
            } else { NSSound.beep() }
        case kVK_ANSI_P where session != nil:
            if let session {
                prefs.togglePin(session.id)
                announce(prefs.pinnedSessions.contains(session.id) ? tr("Épinglée") : tr("Désépinglée"))
            }
        default: break   // une lettre tapée ici n'a pas de sens : avalée, sans bip
        }
        return true
    }

    // MARK: Glisser vertical

    /// Seuil avant de déplacer : en dessous, le clic reste un clic (ouvrir l'app de l'anneau).
    private var dragThreshold: CGFloat { 4 }

    /// Renvoie faux pour avaler l'événement (le glisser ne doit pas atteindre SwiftUI).
    private func handleDrag(_ type: NSEvent.EventType, window: Int, clicks: Int = 1) -> Bool {
        guard window == panel.windowNumber else { return true }
        let m = NSEvent.mouseLocation
        switch type {
        case .leftMouseDown:
            // Double-clic sur la bande du bord : active ou coupe la rentrée automatique.
            if clicks == 2, isEdgeStrip(localMouse()) {
                dragStart = nil
                prefs.autoRetract.toggle()
                return false
            }
            let top = prefs.edge == .top
            dragStart = isDragHandle(localMouse()) ? (top ? m.x : m.y, top ? panel.frame.minX : panel.frame.maxY) : nil
            if dragStart != nil { setHand(.closedHand) }
            return true
        case .leftMouseDragged:
            guard let start = dragStart else { return true }
            // Remis à chaque mouvement : l'app au premier plan peut réimposer sa flèche.
            setHand(.closedHand)
            let top = prefs.edge == .top
            let dy = (top ? m.x : m.y) - start.mouse
            if !state.dragging {
                guard abs(dy) >= dragThreshold else { return true }
                state.dragging = true
                state.hovered = nil
            }
            let vf = screen.visibleFrame
            if top {
                let w = panel.frame.width
                let free = vf.width - w
                guard free > 0 else { return false }
                let left = min(max(start.panel + dy, vf.minX), vf.maxX - w)
                prefs.horizontalPosition = Double((left - vf.minX) / free)
                return false
            }
            let h = panel.frame.height
            let free = vf.height - h
            guard free > 0 else { return false }
            let panelTop = min(max(start.panel + dy, vf.minY + h), vf.maxY)
            prefs.verticalPosition = Double((vf.maxY - panelTop) / free)
            return false
        case .leftMouseUp:
            let grabbed = dragStart != nil
            dragStart = nil
            if grabbed { setHand(hoverCursor(localMouse())) }
            guard state.dragging else { return true }
            state.dragging = false
            // Le relâchement passe encore par SwiftUI : on neutralise le tap qui suit.
            state.suppressTap = true
            DispatchQueue.main.async { [weak self] in self?.state.suppressTap = false }
            return true
        default:
            return true
        }
    }

    /// nil rend la flèche, seulement si c'est CadranAgents qui avait mis la main.
    private func setHand(_ cursor: NSCursor?) {
        if let cursor {
            host.forcedCursor = cursor
            cursor.set()
            // Filet : après le traitement de l'événement en cours.
            DispatchQueue.main.async { [weak self] in
                if self?.host.forcedCursor === cursor { cursor.set() }
            }
            handCursor = true
        } else if handCursor {
            host.forcedCursor = nil
            NSCursor.arrow.set()
            handCursor = false
        }
    }

    /// Zone de prise : tout le noir de la colonne (anneaux compris) et la lèvre de bord,
    /// hors bouton réglages et bulle.
    /// Anneau sous le pointeur : un clic ouvre l'app du service.
    private func isOverRing(_ p: CGPoint) -> Bool {
        ring(at: p) != nil
    }

    private func ring(at p: CGPoint) -> ProviderID? {
        let L = layout
        guard !state.retracted else { return nil }
        let ids = prefs.activeProviders
        return ids.indices.first { L.itemRect($0).contains(p) }.map { ids[$0] }
    }

    /// Anneau des sessions sous le pointeur.
    private func isOverSessions(_ p: CGPoint, pad: CGFloat = 0) -> Bool {
        let L = layout, c = L.sessRing
        return L.sessions && hypot(p.x - c.x, p.y - c.y) < L.sessHitR + pad
    }

    /// Clic droit : ce qu'on fait d'un service, puis du panneau, sans passer par les réglages.
    private func menu(openSettings: @escaping () -> Void) -> NSMenu? {
        let m = NSMenu()
        func add(_ title: String, enabled: Bool = true, _ run: @escaping () -> Void) {
            m.addItem(ActionItem(title, enabled: enabled, run))
        }
        if let id = ring(at: localMouse()) {
            m.addItem(NSMenuItem.sectionHeader(title: id.name))
            add(tr("Ouvrir \(prefs.openTargetName(id))")) { [store] in store.activate(id) }
            add(tr("Relire le quota")) { [store] in store.retry(id) }
            add(tr("Retirer du panneau"), enabled: store.canHide(id)) { [store] in store.show(id, false) }
            m.addItem(.separator())
        }
        add(tr("Actualiser maintenant")) { [store] in store.refresh(force: true) }
        add(tr("Masquer le panneau")) { [prefs] in prefs.panelVisible = false }
        m.addItem(.separator())
        add(tr("Réglages…"), openSettings)
        return m
    }

    /// Main pointée sur un anneau (clic = ouvrir l'app), main ouverte sur le reste du noir (glisser).
    private func hoverCursor(_ p: CGPoint) -> NSCursor? {
        if isOverRing(p) { return .pointingHand }
        if !state.retracted, isOverSessions(p) { return .pointingHand }
        return isDragHandle(p) ? .openHand : nil
    }

    private func isDragHandle(_ p: CGPoint) -> Bool {
        let L = layout
        if state.retracted { return false }
        let g = L.gearCenter
        if hypot(p.x - g.x, p.y - g.y) < L.gearD / 2 + 4 * L.s { return false }
        if L.metricHit.contains(p) { return false }
        if isOverSessions(p) { return false }
        let distEdge = L.edgeDistance(p)
        let inCol = L.column.contains(p) && distEdge <= L.colW
        let inLip = L.lipRect.contains(p) && distEdge < L.lipW + 6 * L.s
        return inCol || inLip
    }

    /// Bande noire le long du bord de l'écran, hors anneaux et boutons : cible du double-clic
    /// qui bascule « Rentrer dans le bord quand la souris s'éloigne ».
    private func isEdgeStrip(_ p: CGPoint) -> Bool {
        let L = layout
        return L.edgeDistance(p) < 22 * L.s && isDragHandle(p) && !isOverRing(p)
    }

    // MARK: Survol

    /// Point souris en coordonnées locales SwiftUI (haut-gauche).
    private func localMouse() -> CGPoint {
        let m = NSEvent.mouseLocation
        let f = panel.frame
        return CGPoint(x: m.x - f.minX, y: f.maxY - m.y)
    }

    /// Derniers points de la souris, du plus ancien au plus récent.
    private var trail: [CGPoint] = []
    /// Réexamen de l'anneau traversé, quand la souris s'y arrête.
    private var aimWork: DispatchWorkItem?

    /// Carte ouverte : la bulle du service survolé, sinon la liste des sessions.
    private var openCard: CGRect? {
        if let id = state.hovered { return prefs.activeProviders.firstIndex(of: id).map { layout.bubble(row: Double($0), progress: 1) } }
        return state.sessionsHovered ? layout.list(rows: listRows, progress: 1) : nil
    }

    /// La souris va-t-elle vers cette carte ? Oui tant qu'elle reste dans le triangle qui part de sa position
    /// d'il y a un instant et s'ouvre sur les deux coins de la carte, au bord intérieur de la colonne.
    private func heading(to r: CGRect, _ p: CGPoint) -> Bool {
        if r.contains(p) { return true }
        guard let a = trail.first, hypot(p.x - a.x, p.y - a.y) > 1 else { return false }
        let col = layout.column, b: CGPoint, c: CGPoint
        switch layout.edge {
        case .right: b = CGPoint(x: col.minX, y: r.minY); c = CGPoint(x: col.minX, y: r.maxY)
        case .left: b = CGPoint(x: col.maxX, y: r.minY); c = CGPoint(x: col.maxX, y: r.maxY)
        case .top: b = CGPoint(x: r.minX, y: col.maxY); c = CGPoint(x: r.maxX, y: col.maxY)
        }
        func side(_ u: CGPoint, _ v: CGPoint) -> CGFloat { (v.x - u.x) * (p.y - u.y) - (v.y - u.y) * (p.x - u.x) }
        let s = [side(a, b), side(b, c), side(c, a)]
        return s.allSatisfy { $0 >= 0 } || s.allSatisfy { $0 <= 0 }
    }

    /// `dwelled` : la souris s'est arrêtée au bord, panneau rentré. `settled` : elle s'est arrêtée en route vers la carte ouverte.
    private func track(dwelled: Bool = false, settled: Bool = false) {
        guard panel.isVisible, panel.isOnActiveSpace, !state.dragging else { return }
        let L = layout
        let p = localMouse()
        let pad = 6 * L.s
        let ids = prefs.activeProviders

        let distEdge = L.edgeDistance(p)

        var inside = false
        var row: Int?
        var overBadge = false
        var inList = false
        // Sur l'engrenage ou la pastille.
        var onFoot = false
        let moved = trail.last != p
        if moved { trail.append(p); if trail.count > 4 { trail.removeFirst() } }

        // Au-delà du bord : la barre des menus au-dessus du panneau, le Dock ou l'écran voisin. Le dessin
        // y déborde pour la fusion, pas le survol.
        let onWindow = CGRect(x: 0, y: 0, width: panel.frame.width, height: panel.frame.height).insetBy(dx: -1, dy: -1).contains(p)
        if !onWindow {
            // hors du panneau
        } else if state.retracted {
            // Étroit : seule la colonne se montre, la lèvre qui la dépasse n'est qu'un trait le long du bord.
            inside = L.narrow ? (distEdge < L.restW + 4 * L.s && L.alongInside(L.column, p)) || (distEdge < L.lipW && L.alongInside(L.lipRect, p))
                              : distEdge < L.restW + 4 * L.s && L.alongInside(L.lipRect, p)
        } else {
            let col = L.column.insetBy(dx: -pad, dy: -pad)
            let g = L.gearCenter
            let inGear = hypot(p.x - g.x, p.y - g.y) < L.gearD / 2 + pad || L.metricHit.contains(p)
            var inBubble = false
            if let shown = state.shown, let i = ids.firstIndex(of: shown) {
                inBubble = L.bubble(row: Double(i), progress: 1).insetBy(dx: -pad, dy: -pad).contains(p)
            }
            let inCol = col.contains(p) && distEdge <= L.colW + pad
            if L.sessions {
                overBadge = isOverSessions(p, pad: pad)
                if state.sessionsPinned || (state.sessionsHovered && state.hovered == nil) {
                    inList = L.list(rows: listRows, progress: 1).insetBy(dx: -pad, dy: -pad).contains(p)
                }
                // Liste épinglée : la bulle se ferme dès que le pointeur repasse sur la liste.
                if state.sessionsPinned, state.hovered != nil, inList, !inBubble, !col.contains(p) { state.hovered = nil }
            }
            inside = inCol || inGear || inBubble || overBadge || inList || (L.lipRect.contains(p) && distEdge < L.lipW + pad)
            if inCol && !inGear {
                for i in ids.indices where L.inRow(i, p) { row = i }
            }
            onFoot = inGear
        }

        if moved || !inList { SessionStore.shared.hold(inList) }
        // En route vers la carte ouverte, la souris traverse d'autres anneaux : ils attendent qu'elle s'y arrête.
        if moved || settled { aimWork?.cancel(); aimWork = nil }
        if !settled, onFoot || row.map({ ids[$0] != state.hovered }) ?? false, let card = openCard, aimWork != nil || heading(to: card, p) {
            row = nil
            onFoot = false
            if aimWork == nil {
                let w = DispatchWorkItem { [weak self] in self?.aimWork = nil; self?.track(settled: true) }
                aimWork = w
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: w)
            }
        }

        if !inside { openWork?.cancel(); openWork = nil }
        // Rentré : effleurer le bord ne le sort pas, s'y arrêter si. Les clics passent dessous en attendant.
        if inside, state.retracted, !dwelled {
            guard openWork == nil else { return }
            let w = DispatchWorkItem { [weak self] in self?.openWork = nil; self?.track(dwelled: true) }
            openWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: w)
            return
        }

        panel.ignoresMouseEvents = !inside
        // Main pointée sur les anneaux, ouverte sur la zone de prise ; le bouton de la bulle garde la sienne.
        if !state.openHover {
            setHand(inside ? hoverCursor(p) : nil)
        }

        if inside {
            leaveWork?.cancel(); leaveWork = nil
            retractWork?.cancel(); retractWork = nil
            if state.retracted { state.retracted = false }
            if let r = row, ids.indices.contains(r), state.hovered != ids[r] {
                state.hovered = ids[r]
                state.sessionsHovered = false
                state.keySession = nil
            }
            // L'engrenage ouvre la fenêtre : la bulle ou la liste restée ouverte la couvrirait.
            if onFoot, state.hovered != nil { state.hovered = nil }
            if onFoot, state.sessionsHovered { state.sessionsHovered = false }
            if overBadge && !state.sessionsHovered {
                state.sessionsHovered = true
                state.hovered = nil
                SessionStore.shared.refresh()
            }
        } else if !state.keyboard, leaveWork == nil && (state.hovered != nil || state.sessionsHovered || (prefs.autoRetract && !state.retracted && !state.sessionsPinned)) {
            let w = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.state.hovered = nil
                self.state.sessionsHovered = false
                if !self.state.sessionsPinned { self.state.sessionsExpanded = false }
                self.leaveWork = nil
                // Liste épinglée : le panneau reste sorti.
                if self.prefs.autoRetract && !self.state.sessionsPinned {
                    self.retractWork?.cancel()
                    let r = DispatchWorkItem { [weak self] in
                        // « Complet » choisi ou liste épinglée entre-temps : le panneau reste sorti.
                        guard let self, self.prefs.autoRetract, !self.state.sessionsPinned else { return }
                        self.state.retracted = true
                    }
                    self.retractWork = r
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: r)
                }
            }
            leaveWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
        }
    }
}

/// Ligne de menu qui porte son action.
final class ActionItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, enabled: Bool = true, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: enabled ? #selector(fire) : nil, keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("non utilisé") }
    @objc private func fire() { run() }
}

extension NSScreen {
    /// Identité de l'écran, gardée d'un branchement à l'autre ; son rang, lui, change avec l'écran principal.
    var uuid: String {
        let n = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
        return CGDisplayCreateUUIDFromDisplayID(n).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String } ?? "\(n)"
    }
}
