import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var edge: EdgePanelController!
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var visibleItem: NSMenuItem!
    private var updateItem: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot"), args.indices.contains(i + 1) {
            Task { @MainActor in
                await Snapshot.run(to: args[i + 1])
                NSApp.terminate(nil)
            }
            return
        }
        if args.contains("--limits") {
            // Diagnostic : lit les limites en direct et les affiche.
            Task.detached {
                for (name, r) in [("Claude Code", LiveLimits.shared.claude(force: true)), ("Codex", LiveLimits.shared.codex(force: true))] {
                    if let u = r.0 {
                        let w = [u.short, u.long].compactMap { $0 }.map { "\($0.label) \(Int($0.usedPercent.rounded())) %" }
                        print("\(name) (\(u.plan ?? "?")) : \(w.joined(separator: ", "))")
                    } else {
                        print("\(name) : \(r.1?.message(name) ?? "aucune donnée")")
                    }
                }
                let week = Date().addingTimeInterval(-7 * 86400)
                var a = Activity()
                for (name, c) in [("Claude Code", ClaudeCostScanner.shared.estimate(since: week, activity: &a)),
                                  ("Codex", CodexCostScanner.shared.estimate(since: week, activity: &a)),
                                  ("Cursor", CursorCostScanner.shared.estimate(since: week, activity: &a)),
                                  ("Antigravity", AntigravityCostScanner.shared.estimate(since: week, activity: &a))] {
                    let missing = c.unpriced.isEmpty ? "" : " (sans tarif : \(c.unpriced.sorted().joined(separator: ", ")))"
                    print("Coût \(name) sur 7 jours : \(Fmt.dollars(c.dollars))\(missing)")
                }
                await MainActor.run { NSApp.terminate(nil) }
            }
            return
        }
        if args.contains("--sessions") {
            // Diagnostic : liste les sessions vues par la pastille.
            Task.detached {
                let t0 = Date()
                let all = SessionScanner.scan()
                let label: [AgentSession.Phase: String] = [.waiting: "t'attend", .working: "travaille", .idle: "inactive"]
                for s in all {
                    print("\(label[s.phase] ?? "?") · \(s.tool.name) · \(s.name.prefix(40)) · \(SessionScanner.folderName(s.folder) ?? "-") · \(s.host.label) · \(Fmt.age(of: s.since))\(s.background ? " · tâche de fond" : "")\(s.asks.map { " · " + $0 } ?? "") · \(SessionScanner.describe(s.action))")
                }
                print("\(all.count) sessions lues en \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
                await MainActor.run { NSApp.terminate(nil) }
            }
            return
        }
        if args.contains("--update") {
            // Mise à jour en ligne de commande : vérifie, installe si une version plus récente existe.
            Task { @MainActor in
                let u = Updater.shared
                u.check()
                while u.phase == .checking { try? await Task.sleep(nanoseconds: 200_000_000) }
                switch u.phase {
                case .available(let r):
                    print("Version \(r.version) disponible, installation…")
                    u.install()
                    while case .installing = u.phase { try? await Task.sleep(nanoseconds: 200_000_000) }
                    if case .failed(let m) = u.phase { print("Échec : \(m)") }
                case .failed(let m): print("Échec : \(m)")
                default: print("Cadran Agents \(u.current) est à jour.")
                }
                NSApp.terminate(nil)
            }
            return
        }
        if let i = args.firstIndex(of: "--icon"), args.indices.contains(i + 1) {
            AppIconRenderer.run(to: args[i + 1])
            NSApp.terminate(nil)
            return
        }
        if let i = args.firstIndex(of: "--promo"), args.indices.contains(i + 1) {
            Task { @MainActor in
                await Promo.run(to: args[i + 1])
                NSApp.terminate(nil)
            }
            return
        }
        edge = EdgePanelController(openSettings: { [weak self] in self?.openSettings() })
        HotKeyCenter.shared.onFire = { [weak self] in self?.edge.openByKeyboard() }
        HotKeyCenter.shared.start()
        Notifier.shared.showService = { [weak self] in self?.edge.openByKeyboard(at: .service($0)) }
        ActivityStore.shared.open = { [weak self] in self?.openSettings(.activity) }
        Notifier.shared.start()
        UsageStore.shared.refresh(force: true)
        buildStatusItem()
        NSApp.mainMenu = Self.mainMenu(self)
        Updater.shared.start()
        PriceList.shared.start()
        if CommandLine.arguments.contains("--settings") { openSettings() }
        if Prefs.shared.welcomePending { WelcomeWindow.shared.show() }
    }

    /// Sans barre de menus à elle, l'app doit quand même en avoir une : c'est elle qui porte ⌘W, ⌘C ou ⌘V dans ses fenêtres.
    static func mainMenu(_ target: AppDelegate) -> NSMenu {
        let bar = NSMenu()
        func sub(_ title: String, _ items: [NSMenuItem]) {
            let m = NSMenu(title: title), i = NSMenuItem()
            items.forEach(m.addItem)
            i.submenu = m
            bar.addItem(i)
        }
        let settings = NSMenuItem(title: tr("Réglages…"), action: #selector(openSettingsAction), keyEquivalent: ",")
        settings.target = target
        let redo = NSMenuItem(title: tr("Rétablir"), action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        sub("Cadran Agents", [settings, .separator(), NSMenuItem(title: tr("Quitter Cadran Agents"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")])
        sub(tr("Édition"), [
            NSMenuItem(title: tr("Annuler"), action: Selector(("undo:")), keyEquivalent: "z"), redo, .separator(),
            NSMenuItem(title: tr("Couper"), action: #selector(NSText.cut(_:)), keyEquivalent: "x"),
            NSMenuItem(title: tr("Copier"), action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
            NSMenuItem(title: tr("Coller"), action: #selector(NSText.paste(_:)), keyEquivalent: "v"),
            NSMenuItem(title: tr("Tout sélectionner"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"),
        ])
        sub(tr("Fenêtre"), [
            NSMenuItem(title: tr("Fermer"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"),
            NSMenuItem(title: tr("Placer dans le Dock"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"),
        ])
        return bar
    }

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "gauge.with.dots.needle.50percent",
                                           accessibilityDescription: "Cadran Agents")
        let menu = NSMenu()
        visibleItem = NSMenuItem(title: tr("Afficher le panneau"), action: #selector(toggleVisible), keyEquivalent: "")
        visibleItem.target = self
        menu.addItem(visibleItem)
        // Même accès que le raccourci, sans avoir à en choisir un (VoiceOver passe par la barre des menus).
        let browse = NSMenuItem(title: tr("Parcourir au clavier"), action: #selector(browsePanel), keyEquivalent: "")
        browse.target = self
        menu.addItem(browse)
        let refresh = NSMenuItem(title: tr("Actualiser maintenant"), action: #selector(refreshNow), keyEquivalent: "r")
        refresh.target = self
        menu.addItem(refresh)
        menu.addItem(.separator())
        updateItem = NSMenuItem(title: "", action: #selector(openSettingsAction), keyEquivalent: "")
        updateItem.target = self
        updateItem.isHidden = true
        menu.addItem(updateItem)
        let settings = NSMenuItem(title: tr("Réglages…"), action: #selector(openSettingsAction), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: tr("Quitter Cadran Agents"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        menu.delegate = self
        statusItem.menu = menu
    }

    @objc private func toggleVisible() { Prefs.shared.panelVisible.toggle() }
    @objc private func browsePanel() { edge.openByKeyboard() }
    @objc private func refreshNow() { UsageStore.shared.refresh(force: true) }
    @objc private func openSettingsAction() { openSettings() }

    private let settingsNav = SettingsNav()

    /// `tab` : zone à montrer ; sinon celle laissée ouverte.
    func openSettings(_ tab: SettingsTab? = nil) {
        if let tab { settingsNav.tab = tab }
        if settingsWindow == nil {
            let w = makeSettingsWindow(prefs: .shared, store: .shared, nav: settingsNav)
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

extension AppDelegate: NSMenuDelegate {
    private static let quotaTag = 77
    func menuWillOpen(_ menu: NSMenu) {
        // Les quotas en tête : lisibles même panneau masqué. Un clic ouvre le détail.
        while menu.items.first?.tag == Self.quotaTag { menu.removeItem(at: 0) }
        let store = UsageStore.shared
        var lines: [NSMenuItem] = Prefs.shared.activeProviders.map { id in
            let i = ActionItem("\(id.name)\u{2003}\(store.menuLine(id))") { [weak self] in self?.edge.openByKeyboard(at: .service(id)) }
            i.toolTip = store.state(id).usage?.measuredAt.map { tr("Mesuré ") + Fmt.age(of: $0) }
            return i
        }
        if !lines.isEmpty { lines.append(.separator()) }
        for (i, line) in lines.enumerated() { line.tag = Self.quotaTag; menu.insertItem(line, at: i) }
        visibleItem.state = Prefs.shared.panelVisible ? .on : .off
        if let r = Updater.shared.available {
            updateItem.title = tr("Mise à jour \(r.version) disponible…")
            updateItem.isHidden = false
        } else {
            updateItem.isHidden = true
        }
    }
}

// Un outil interrogé (claude, codex) qui se ferme avant notre écriture ne doit pas tuer l'app.
signal(SIGPIPE, SIG_IGN)

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
