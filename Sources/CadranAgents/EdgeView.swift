import AppKit
import SwiftUI

/// Géométrie du panneau, partagée entre le dessin et le test de survol.
/// Coordonnées locales SwiftUI (origine en haut à gauche). On calcule tout
/// comme si le panneau était collé au bord droit, puis `mx` miroite pour le bord gauche.
struct EdgeLayout {
    /// Échelle du dessin à 100 % : les dimensions ci-dessous sont écrites pour 1, le panneau se montre à 0,9.
    static let base: CGFloat = 0.9

    let s: CGFloat
    let n: Int
    let edge: DockEdge
    /// Anneau des sessions en tête de colonne.
    var sessions: Bool = false

    var isTop: Bool { edge == .top }

    /// Au point près : à toute échelle, anneaux, colonne et rangées tombent sur des pixels entiers.
    private func r(_ v: CGFloat) -> CGFloat { (v * s).rounded() }
    /// Au point près et pair : le centre tombe lui aussi sur un point entier.
    private func even(_ v: CGFloat) -> CGFloat { (v * s / 2).rounded() * 2 }

    /// Géométrie du panneau à l'écran : la taille réglée, réduite si le panneau ne tient pas dans `room`.
    /// Une fenêtre plus petite que son dessin le rognerait et décalerait le survol.
    static func fitted(s: CGFloat, n: Int, edge: DockEdge, sessions: Bool, room: CGSize?) -> EdgeLayout {
        guard let room, room.width > 0, room.height > 0 else { return EdgeLayout(s: s, n: n, edge: edge, sessions: sessions) }
        func at(_ s: CGFloat) -> EdgeLayout { EdgeLayout(s: s, n: n, edge: edge, sessions: sessions) }
        func fits(_ L: EdgeLayout) -> Bool { L.width <= room.width && L.height <= room.height }
        if fits(at(s)) { return at(s) }
        guard fits(at(0.4)) else {
            // Écran minuscule : tout réduire, textes compris.
            var unit = at(1); unit.textFloor = 0
            var k = min(s, room.width / unit.width, room.height / unit.height)
            while true {
                var L = at(k); L.textFloor = 0
                if fits(L) || k < 0.05 { return L }
                k *= 0.98   // les arrondis peuvent dépasser d'un point ou deux
            }
        }
        var lo: CGFloat = 0.4, hi = s
        for _ in 0..<12 { let mid = (lo + hi) / 2; if fits(at(mid)) { lo = mid } else { hi = mid } }
        return at(lo)
    }

    /// Échelle de la bulle et de la liste : jamais sous 90 %, où leurs plus petits textes font 9 pt.
    /// La colonne, elle, suit la taille réglée.
    var textFloor: CGFloat = 0.9
    var t: CGFloat { max(s, textFloor) }

    var colW: CGFloat { even(88) }
    var ringD: CGFloat { even(56) }
    var ringStroke: CGFloat { (10 * s).rounded() / 2 }
    var rowH: CGFloat { r(90) }
    var padV: CGFloat { r(14) }
    /// Glyphe du service, au centre de l'anneau.
    var markD: CGFloat { (ringD * 0.44 / 2).rounded() * 2 }
    var lip: CGFloat { r(56) }          // longueur de la lèvre qui longe le bord
    var lipW: CGFloat { r(14) }
    var bubbleW: CGFloat { 272 * t }
    var bubbleH: CGFloat { 154 * t }
    /// Rayons dessinés avant la fusion (flou `goo` puis seuil) : le flou arrondit les angles bien au-delà.
    var columnRadius: CGFloat { 24 * s }
    var bubbleRadius: CGFloat { 12 * t }
    /// Rayons des angles nets posés par-dessus la fusion : ce sont ceux qu'on voit.
    var columnCrispRadius: CGFloat { 20 * s }
    var bubbleVisibleRadius: CGFloat { 14 * t }
    var overlap: CGFloat { r(34) }
    var bleed: CGFloat { 44 * s }        // dessin au-delà du bord de l'écran
    var goo: CGFloat { 14 * s }
    /// Marges transparentes de la fenêtre pour que l'ombre portée (rayon 18, 10 vers le bas)
    /// ne soit pas coupée : côté intérieur, haut, bas.
    var shadowSide: CGFloat { r(48) }
    var shadowTop: CGFloat { r(30) }
    var shadowBottom: CGFloat { r(50) }

    /// Réglages : petite roue discrète au pied de la colonne.
    var gearRowH: CGFloat { even(34) }
    var gearD: CGFloat { even(30) }

    // Sessions
    var listW: CGFloat { 326 * t }
    var listRowH: CGFloat { 38 * t }
    /// Titre puis filtre par logiciel.
    var listHeaderH: CGFloat { 26 * t + 34 * t }
    var listPad: CGFloat { 16 * t }
    /// Rangée de l'anneau des sessions et filet sous elle.
    var topBlock: CGFloat { sessions ? rowH + r(12) : 0 }

    var colTop: CGFloat { shadowTop + lip }
    /// Rangées de services : aucune si seules les sessions sont affichées.
    var slots: CGFloat { CGFloat(sessions ? n : max(n, 1)) }
    var colH: CGFloat { padV * 2 + topBlock + slots * rowH + gearRowH }
    var width: CGFloat {
        if isTop {
            return max(barLen + 2 * (endMargin + lip), bubbleW + 2 * endMargin, sessions ? listW + 2 * endMargin : 0).rounded(.up)
        }
        return max(bubbleW, sessions ? listW : 0).rounded(.up) - overlap + colW + shadowSide
    }
    var height: CGFloat {
        if isTop { return colW + max(bubbleH, sessions ? listH(rows: topListRows) : 0).rounded(.up) + shadowBottom }
        // Sessions seules : la colonne est trop courte pour la liste, la fenêtre descend plus bas qu'elle.
        return max(colTop + colH + lip + shadowBottom, slots == 0 ? shadowTop + listH(rows: 8).rounded(.up) + shadowBottom : 0)
    }
    /// Repos en colonne étroite : petits anneaux et chiffres restent visibles.
    var narrow = false
    /// Épaisseur visible au repos.
    var restW: CGFloat { narrow ? (isTop ? max(r(52), 47) : max(r(44), 40)) : r(14) }
    var miniD: CGFloat { 27 * t }
    var retractDistance: CGFloat { colW - restW }
    /// Déplacement du panneau rentré : vers le bord.
    var retractOffset: CGSize {
        switch edge {
        case .right: return CGSize(width: retractDistance, height: 0)
        case .left: return CGSize(width: -retractDistance, height: 0)
        case .top: return CGSize(width: 0, height: -retractDistance)
        }
    }

    // Barre du haut : anneaux en ligne sous la barre des menus, bulle et liste descendent dessous.
    // L'épaisseur de la barre est colW ; anneau et chiffre y tiennent l'un sous l'autre.
    /// Pas entre deux anneaux le long de la barre.
    var pitch: CGFloat { even(80) }
    var gearSlot: CGFloat { even(40) }
    /// Pastille « 5 h / 7 j » à droite de la roue : taille, et place qu'elle prend dans la barre du haut.
    var metricSize: CGSize { CGSize(width: 32 * s, height: 20 * s) }
    var metricSlot: CGFloat { even(38) }
    /// Marge de la fenêtre aux deux bouts (ombre).
    var endMargin: CGFloat { r(40) }
    /// Hauteur du centre des anneaux sous le bord.
    var ringY: CGFloat { r(33) }
    /// Lignes de sessions que la liste peut montrer sous la barre.
    var topListRows: Double { 10 }
    var sessSlot: CGFloat { sessions ? pitch + r(12) : 0 }
    var barLen: CGFloat { padV * 2 + sessSlot + slots * pitch + gearSlot + metricSlot }
    var barX: CGFloat { ((width - barLen) / 2).rounded() }
    private func alongTop(_ row: Double) -> CGFloat { barX + padV + sessSlot + pitch * CGFloat(row) + pitch / 2 }
    /// Largeur de la case d'un anneau (cible de clic, cadre du chiffre).
    var itemW: CGFloat { isTop ? pitch : colW }

    func mx(_ x: CGFloat) -> CGFloat { edge == .right ? x : width - x }
    func mr(_ r: CGRect) -> CGRect {
        edge == .right ? r : CGRect(x: width - r.maxX, y: r.minY, width: r.width, height: r.height)
    }

    // Formes, en repère « bord droit » avant miroir.
    var colX: CGFloat { width - colW / 2 }
    var columnR: CGRect { CGRect(x: width - colW, y: colTop, width: colW + bleed, height: colH) }
    var lipR: CGRect { CGRect(x: width - lipW, y: colTop - lip, width: lipW + bleed, height: colH + lip * 2) }
    var gearCenterR: CGPoint { CGPoint(x: colX, y: colTop + colH - padV - gearRowH / 2 + r(4)) }
    /// Centre de l'anneau des sessions : ancre de la liste et zone de survol.
    var sessCenterR: CGPoint { CGPoint(x: colX, y: colTop + padV + ringD / 2 + r(4)) }
    /// L'anneau se dessine un peu sous son centre de référence : celui des services, au-dessus de son chiffre,
    /// et celui des sessions, seul dans sa rangée.
    var ringDrop: CGFloat { r(1) }
    var sessDrop: CGFloat { r(13) }
    /// Sous l'anneau : écart, puis hauteur du chiffre.
    var labelGap: CGFloat { r(4.5) }
    var labelH: CGFloat { r(17) }
    /// Milieu du bloc anneau et chiffre, sous le centre de référence.
    var itemDrop: CGFloat { ringDrop + (labelGap + labelH) / 2 }
    var sessHitR: CGFloat { ringD / 2 + 8 * s }
    /// Milieu d'un filet de 1 point : à mi-point, il couvre un point entier.
    var dividerY: CGFloat { colTop + padV + rowH + r(2) + 0.5 }
    /// Lignes que la liste peut montrer dans la hauteur du panneau.
    var maxListRows: Double { isTop ? topListRows : max(1, (height - shadowTop - shadowBottom - listHeaderH - listPad * 2) / listRowH) }
    func listH(rows: Double) -> CGFloat { listPad * 2 + listHeaderH + max(rows, 1) * listRowH }
    func listR(rows: Double, progress: Double) -> CGRect {
        let h = listH(rows: rows)
        let y = min(max(sessCenterR.y - 40 * s, shadowTop), height - h - shadowBottom)
        let w = listW * CGFloat(progress)
        let maxX = width - colW + overlap
        return CGRect(x: maxX - w, y: y, width: w, height: h)
    }
    func ringCenterR(_ i: Int) -> CGPoint {
        CGPoint(x: colX, y: colTop + padV + topBlock + rowH * CGFloat(i) + ringD / 2 + r(4))
    }
    func bubbleR(row: Double, progress: Double) -> CGRect {
        let cy = colTop + padV + topBlock + rowH * CGFloat(row) + ringD / 2 + 4 * s
        let y = min(max(cy - bubbleH / 2, shadowTop), height - bubbleH - shadowBottom)
        let w = bubbleW * CGFloat(progress)
        let maxX = width - colW + overlap
        return CGRect(x: maxX - w, y: y, width: w, height: bubbleH)
    }

    // Formes prêtes à dessiner : miroir pour la gauche, barre pour le haut.
    var column: CGRect {
        isTop ? CGRect(x: barX, y: -bleed, width: barLen, height: colW + bleed) : mr(columnR)
    }
    var lipRect: CGRect {
        isTop ? CGRect(x: barX - lip, y: -bleed, width: barLen + lip * 2, height: lipW + bleed) : mr(lipR)
    }
    /// La roue et la pastille se partagent le pied de la colonne, roue à gauche, quel que soit le bord.
    var gearCenter: CGPoint {
        isTop ? CGPoint(x: barX + barLen - padV - metricSlot - gearSlot / 2, y: ringY + ringDrop)
            : CGPoint(x: mx(gearCenterR.x) - (slots == 0 ? 0 : r(17)), y: gearCenterR.y)   // seule, elle se centre
    }
    var metricCenter: CGPoint {
        isTop ? CGPoint(x: barX + barLen - padV - metricSlot / 2 - r(2), y: ringY + ringDrop)
            : CGPoint(x: mx(gearCenterR.x) + r(17), y: gearCenterR.y)
    }
    /// Zone de clic de la pastille.
    var metricHit: CGRect {
        CGRect(x: metricCenter.x - metricSize.width / 2 - 4 * s, y: metricCenter.y - metricSize.height / 2 - 4 * s,
               width: metricSize.width + 8 * s, height: metricSize.height + 8 * s)
    }
    /// L'anneau des sessions se dessine sous ce centre (`sessDrop`), à la hauteur des autres.
    var sessCenter: CGPoint {
        isTop ? CGPoint(x: barX + padV + pitch / 2, y: ringY + ringDrop - sessDrop) : CGPoint(x: mx(sessCenterR.x), y: sessCenterR.y)
    }
    /// Centre dessiné de l'anneau des sessions.
    var sessRing: CGPoint { CGPoint(x: sessCenter.x, y: sessCenter.y + sessDrop) }
    func list(rows: Double, progress: Double) -> CGRect {
        guard isTop else { return mr(listR(rows: rows, progress: progress)) }
        let w = listW - overlap
        let x = min(max(sessCenter.x - 44 * s, endMargin), width - endMargin - w)
        return CGRect(x: x, y: colW - overlap, width: w, height: (listH(rows: rows) + overlap) * CGFloat(progress))
    }
    func ringCenter(_ i: Int) -> CGPoint {
        if isTop { return CGPoint(x: alongTop(Double(i)), y: ringY) }
        let p = ringCenterR(i); return CGPoint(x: mx(p.x), y: p.y)
    }
    /// Cible du clic qui ouvre l'app : l'anneau et son chiffre, pas la bande noire à côté, qui se glisse.
    var itemHitW: CGFloat { min(ringD + 12 * s, itemW) }
    func itemRect(_ i: Int) -> CGRect {
        let c = ringCenter(i), h = ringD + labelGap + labelH
        return CGRect(x: c.x - itemHitW / 2, y: c.y + itemDrop - h / 2, width: itemHitW, height: h)
    }
    func bubble(row: Double, progress: Double) -> CGRect {
        guard isTop else { return mr(bubbleR(row: row, progress: progress)) }
        let w = bubbleW - overlap
        let x = min(max(alongTop(row) - w / 2, endMargin), width - endMargin - w)
        return CGRect(x: x, y: colW - overlap, width: w, height: (bubbleH + overlap) * CGFloat(progress))
    }
    var retractSign: CGFloat { edge == .right ? 1 : -1 }

    /// Coin haut-gauche du contenu d'une bulle ou de la liste : la forme déborde de `overlap` sur la colonne.
    func contentOrigin(_ b: CGRect) -> CGPoint {
        switch edge {
        case .right: return CGPoint(x: b.minX, y: b.minY)
        case .left: return CGPoint(x: b.minX + overlap, y: b.minY)
        case .top: return CGPoint(x: b.minX, y: b.minY + overlap)
        }
    }
    var listAnchor: UnitPoint { edge == .right ? .topTrailing : edge == .left ? .topLeading : .top }
    var bubbleAnchor: UnitPoint { edge == .right ? .trailing : edge == .left ? .leading : .top }

    var dividerCenter: CGPoint {
        isTop ? CGPoint(x: barX + padV + pitch + r(6) + 0.5, y: ringY + ringDrop) : CGPoint(x: sessCenter.x, y: dividerY)
    }
    var dividerSize: CGSize { isTop ? CGSize(width: 1, height: 36 * s) : CGSize(width: 36 * s, height: 1) }

    /// Repère du panneau rentré pour l'anneau centré en `c`, dans la bande restée visible.
    func marker(at c: CGPoint) -> CGPoint {
        isTop ? CGPoint(x: c.x, y: colW - restW / 2) : CGPoint(x: mx(width - colW + restW / 2), y: c.y + 13 * s)
    }
    var markerSize: CGSize { isTop ? CGSize(width: 25 * s, height: 3 * s) : CGSize(width: 3 * s, height: 25 * s) }

    // Survol
    /// Distance du point au bord de l'écran.
    func edgeDistance(_ p: CGPoint) -> CGFloat {
        switch edge {
        case .right: return abs(width - p.x)
        case .left: return abs(p.x)
        case .top: return abs(p.y)
        }
    }
    /// Le point est-il dans l'étendue de `r` le long du bord ?
    func alongInside(_ r: CGRect, _ p: CGPoint) -> Bool {
        isTop ? (p.x > r.minX && p.x < r.maxX) : (p.y > r.minY && p.y < r.maxY)
    }
    /// Le point est-il dans la case de l'anneau `i` ?
    func inRow(_ i: Int, _ p: CGPoint) -> Bool {
        let c = ringCenter(i)
        return isTop ? abs(p.x - c.x) < pitch / 2 : abs(p.y - (c.y + 13 * s)) < rowH / 2
    }
}

/// État d'interaction du panneau (survol, rétraction, glisser).
@MainActor
final class PanelState: ObservableObject {
    @Published var hovered: ProviderID?
    @Published var retracted = false
    @Published var openHover = false
    /// Glisser vertical en cours : la bulle reste ouverte et suit le panneau.
    @Published var dragging = false
    /// Survol de la pastille des sessions : la liste s'ouvre.
    @Published var sessionsHovered = false
    @Published var hoveredSessionRow: String?
    /// Dernière ligne survolée : le surlignage s'efface sur place au lieu de remonter en haut.
    @Published var lastSessionRow: String?
    @Published var gearHovered = false
    @Published var metricHovered = false
    /// « + N autres » déplié : la liste défile, jusqu'au maximum choisi.
    @Published var sessionsExpanded = false
    /// Le panneau a le clavier : la souris au loin ne referme plus rien.
    @Published var keyboard = false
    /// Session choisie au clavier ; un service choisi est simplement `hovered`.
    @Published var keySession: String?
    /// Change quand macOS modifie ses réglages d'affichage (contraste, formes) : tout se redessine.
    @Published var displayOptions = 0
    /// « Afficher le détail » de VoiceOver.
    var showDetail: (ProviderID) -> Void = { _ in }
    /// Liste des sessions épinglée (clic sur l'anneau des sessions) : reste ouverte, panneau compris.
    @Published var sessionsPinned = UserDefaults.standard.bool(forKey: "sessionsPinned") {
        didSet { UserDefaults.standard.set(sessionsPinned, forKey: "sessionsPinned") }
    }
    /// Vrai juste après un glisser, pour que le relâchement n'ouvre pas l'app de l'anneau.
    var suppressTap = false
    var shown: ProviderID? { hovered }
}

// MARK: - Mouvement

/// Langage de mouvement : ressorts amortis façon système, retours de survol courts, sorties plus
/// rapides que les entrées. « Réduire les animations » (Accessibilité) : fondus courts, sans
/// déplacement, ni échelle, ni flou.
enum Motion {
    static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static func spring(_ response: Double, _ damping: Double) -> Animation {
        reduced ? .easeOut(duration: 0.15) : .spring(response: response, dampingFraction: damping)
    }
    /// Retour de survol : immédiat, sans rebond.
    static let hover: Animation = .easeOut(duration: 0.16)
    /// Contenu qui arrive une fois la forme sortie.
    static var contentIn: Animation { reduced ? .easeOut(duration: 0.15) : .easeOut(duration: 0.26).delay(0.1) }
    static let contentOut: Animation = .easeOut(duration: 0.08)
    /// Chiffres qui changent.
    static var value: Animation { spring(0.5, 0.9) }
}

/// Le contenu se pose : léger flou qui se dissipe et échelle 0,97 vers 1, ancrée côté colonne.
private struct Settle: ViewModifier {
    let active: Bool
    let anchor: UnitPoint
    func body(content: Content) -> some View {
        content
            .opacity(active ? 0 : 1)
            .blur(radius: active ? 4 : 0)
            .scaleEffect(active ? 0.97 : 1, anchor: anchor)
    }
}

extension AnyTransition {
    static func settle(from anchor: UnitPoint) -> AnyTransition {
        let arrive: AnyTransition = Motion.reduced ? .opacity
            : .modifier(active: Settle(active: true, anchor: anchor), identity: Settle(active: false, anchor: anchor))
        return .asymmetric(insertion: arrive.animation(Motion.contentIn),
                           removal: .opacity.animation(Motion.contentOut))
    }
}

let panelInk = Color(.sRGB, red: 0.035, green: 0.035, blue: 0.04)
let panelInkRaised = Color(.sRGB, red: 0.10, green: 0.10, blue: 0.11)
var inkSecondary: Color { Access.highContrast ? Color(.sRGB, red: 0.86, green: 0.86, blue: 0.89) : Color(.sRGB, red: 0.62, green: 0.62, blue: 0.66) }

// MARK: - Fond organique

/// Formes noires fusionnées par flou + seuil : les jonctions deviennent des congés concaves,
/// et la bulle sort de la colonne comme une goutte.
struct GooBackground: View, Animatable {
    var layout: EdgeLayout
    var bubbleRow: Double
    var bubbleProgress: Double
    var listRows: Double = 0
    var listProgress: Double = 0

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, Double> {
        get { AnimatablePair(AnimatablePair(bubbleRow, bubbleProgress), listProgress) }
        set { bubbleRow = newValue.first.first; bubbleProgress = newValue.first.second; listProgress = newValue.second }
    }

    /// Angles nets : visibles seulement quand la forme est sortie, la goutte reste organique pendant le geste.
    private static func crisp(_ p: Double) -> Double { min(1, max(0, (p - 0.75) / 0.25)) }

    var body: some View {
        let L = layout
        ZStack(alignment: .topLeading) {
        Canvas { ctx, _ in
            ctx.translateBy(x: L.edge == .left ? L.bleed : 0, y: L.isTop ? L.bleed : 0)
            ctx.addFilter(.alphaThreshold(min: 0.5, color: panelInk))
            ctx.addFilter(.blur(radius: L.goo))
            ctx.drawLayer { l in
                let fill = GraphicsContext.Shading.color(.black)
                l.fill(Path(roundedRect: L.column, cornerRadius: L.columnRadius), with: fill)
                l.fill(Path(roundedRect: L.lipRect, cornerRadius: L.lipW), with: fill)
                if L.sessions {
                    if listProgress > 0.01 {
                        let b = L.list(rows: listRows, progress: listProgress)
                        l.fill(Path(roundedRect: b, cornerRadius: min(L.bubbleRadius, min(b.width, b.height) / 2)), with: fill)
                    }
                }
                if bubbleProgress > 0.01 {
                    let b = L.bubble(row: bubbleRow, progress: bubbleProgress)
                    l.fill(Path(roundedRect: b, cornerRadius: min(L.bubbleRadius, min(b.width, b.height) / 2)), with: fill)
                }
            }
        }
        // La fusion garde les congés concaves des jonctions ; ces formes nettes, de même encre,
        // resserrent les angles extérieurs que le flou aurait trop arrondis.
        Canvas { ctx, _ in
            ctx.translateBy(x: L.edge == .left ? L.bleed : 0, y: L.isTop ? L.bleed : 0)
            let ink = GraphicsContext.Shading.color(panelInk)
            func card(_ r: CGRect, _ radius: CGFloat) -> Path {
                Path(roundedRect: r, cornerRadius: min(radius, min(r.width, r.height) / 2), style: .continuous)
            }
            ctx.fill(card(L.column, L.columnCrispRadius), with: ink)
            if L.sessions, Self.crisp(listProgress) > 0 {
                var c = ctx
                c.opacity = Self.crisp(listProgress)
                c.fill(card(L.list(rows: listRows, progress: listProgress), L.bubbleVisibleRadius), with: ink)
            }
            if Self.crisp(bubbleProgress) > 0 {
                var c = ctx
                c.opacity = Self.crisp(bubbleProgress)
                c.fill(card(L.bubble(row: bubbleRow, progress: bubbleProgress), L.bubbleVisibleRadius), with: ink)
            }
        }
        }
        .frame(width: L.width + (L.isTop ? 0 : L.bleed), height: L.height + (L.isTop ? L.bleed : 0))
        .offset(x: L.edge == .left ? -L.bleed : 0, y: L.isTop ? -L.bleed : 0)
        .compositingGroup()
        .modifier(Outline(on: Access.highContrast))
        .shadow(color: .black.opacity(0.45), radius: 18 * L.s, x: L.isTop ? 0 : -4 * L.s * L.retractSign, y: 10 * L.s)
        .allowsHitTesting(false)
    }
}

/// « Augmenter le contraste » : un filet clair autour de la forme, sur un fond d'écran sombre elle disparaîtrait.
private struct Outline: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on {
            let c = Color.white.opacity(0.75)
            content
                .shadow(color: c, radius: 0, x: 1).shadow(color: c, radius: 0, x: -1)
                .shadow(color: c, radius: 0, y: 1).shadow(color: c, radius: 0, y: -1)
                .compositingGroup()
        } else { content }
    }
}

// MARK: - Anneau

/// Repère du temps écoulé, sur l'anneau et sur les barres de la bulle.
struct PaceTick: View {
    let s: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: 1 * s)
            .fill(.white)
            .frame(width: 2 * s, height: 10 * s)
            // Liseré d'encre : le trait reste lisible sur la couleur.
            .background(Rectangle().fill(panelInk).padding(.horizontal, -1.5 * s))
    }
}

struct UsageRing: View {
    let id: ProviderID
    let percent: Double?
    let available: Bool
    var look: RingLook = .normal
    /// Part du temps écoulé. Arc au-delà du trait : la consommation va plus vite que le temps.
    var pace: Double? = nil
    let style: AnyShapeStyle
    let layout: EdgeLayout

    var body: some View {
        let L = layout
        ZStack {
            if look == .noLimits {
                // Pointillé fin, sans piste : ni quota plein, ni quota vide.
                Circle().inset(by: L.ringStroke / 2)   // le trait reste dans le cadre, qui fait `ringD` : bords nets
                    .stroke(style, style: StrokeStyle(lineWidth: 2 * L.s, lineCap: .round, dash: [0.1, 5.2 * L.s]))
            } else {
                Circle().inset(by: L.ringStroke / 2)
                    .stroke(Color.white.opacity(Access.track), lineWidth: L.ringStroke)
            }
            if look != .noLimits, look != .off, let p = percent {
                // Relevé ancien : hachures, donc bouts francs.
                let old = look == .stale
                Circle().inset(by: L.ringStroke / 2)
                    .trim(from: 0, to: max(0.012, p / 100))
                    .stroke(style, style: StrokeStyle(lineWidth: L.ringStroke, lineCap: old ? .butt : .round,
                                                      dash: old ? [2.6 * L.s, 2.6 * L.s] : []))
                    .rotationEffect(.degrees(-90))
                    .animation(Motion.spring(0.7, 0.85), value: p)
            }
            if let pace {
                PaceTick(s: L.s)
                    .offset(y: -(L.ringD - L.ringStroke) / 2)
                    .rotationEffect(.degrees(360 * pace))
                    .animation(Motion.value, value: pace)
            }
            ProviderMark(id: id)
                .frame(width: L.markD, height: L.markD)
                .opacity(look == .exhausted ? 0.45 : look == .off || !available ? 0.35 : 1)
        }
        .frame(width: L.ringD, height: L.ringD)
    }
}

/// Sous l'anneau : le chiffre, et au besoin une petite précision (âge d'un relevé ancien, fenêtre montrée).
struct RingLabel: View {
    let face: RingFace
    /// Une limite que l'anneau ne montre pas est épuisée, ou la semaine ne tiendra pas.
    let dot: Bool
    let layout: EdgeLayout

    var body: some View {
        let s = layout.s
        // « Installer », « Connecter » : un mot cliquable, plus clair que le tiret.
        let word = face.look == .off && face.text.count > 1
        HStack(alignment: .firstTextBaseline, spacing: 4 * s) {
            Text(face.text)
                .font(.system(size: Access.pt((face.look == .noLimits || face.look == .stale || word ? 12 : 14) * s), weight: .semibold).monospacedDigit())
                .foregroundStyle((face.look == .off && !word) || face.look == .stale ? inkSecondary
                                 : Color.white.opacity(face.look == .noLimits || word ? 0.8 : 1))
                .contentTransition(.numericText(value: face.percent ?? 0))
                .animation(Motion.value, value: face.percent)
            if let note = face.note {
                HStack(spacing: 2 * s) {
                    if face.look == .stale { Image(systemName: "clock").font(.system(size: 8 * s, weight: .semibold)) }
                    Text(note).font(.system(size: Access.pt(10 * s), weight: .medium).monospacedDigit())
                }
                .foregroundStyle(inkSecondary)
            }
        }
        .lineLimit(1)
        .fixedSize()
        .frame(height: layout.labelH)
        .overlay(alignment: .topTrailing) {
            if dot {
                Circle()
                    .fill(Color.white.opacity(0.5))
                    .frame(width: 4 * s, height: 4 * s)
                    .offset(x: 6 * s, y: 1 * s)
            }
        }
    }
}

// MARK: - Bulle de détail

struct DetailBubble: View {
    let id: ProviderID
    let state: ProviderState
    let plan: String
    /// Précision affichée en pied de bulle (groupe de modèles suivi pour Antigravity).
    let detail: String?
    let color: Color
    let cost: CostEstimate?
    var tokens: TokenCount? = nil
    let openName: String
    let s: CGFloat
    let openHover: Bool
    let onOpen: () -> Void
    let onOpenHover: (Bool) -> Void
    /// Relevé ancien : la cause et « Réessayer » remplacent la ligne de coût.
    var stale = false
    var issue: ReadIssue? = nil
    var retrying = false
    var onRetry: (() -> Void)? = nil
    /// Action qui règle le problème ; `copied` : sa commande vient d'être copiée.
    var fix: ServiceFix? = nil
    var copied = false
    var onHide: (() -> Void)? = nil
    /// Épuisé : le service affiché qui a le plus de marge.
    var elsewhere: String? = nil
    @StateObject private var costHover = Flag()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            switch state {
            case .loading:
                VStack(spacing: 7 * s) { placeholder(tr("5 h")); placeholder(tr("7 j")) }
                    .padding(.top, 8 * s)
                Text("Lecture en cours…")
                    .font(.system(size: 10 * s))
                    .foregroundStyle(inkSecondary)
                    .padding(.top, 12 * s)
            case .unavailable(let why):
                Text(why + (fix?.advice ?? ""))
                    .font(.system(size: 11 * s))
                    .lineSpacing(2 * s)
                    .foregroundStyle(inkSecondary)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10 * s)
                if fix != nil || onHide != nil {
                    HStack(spacing: 6 * s) {
                        if let fix { capsule(copied ? tr("Copié, colle-la dans le Terminal") : fix.shortLabel) { fix.perform() } }
                        if let onHide, !copied { capsule(tr("Masquer"), onHide).help("Ne plus afficher \(id.name) ; les réglages le remettent") }
                    }
                    .padding(.top, 10 * s)
                }
            case .noLimits(let why):
                // Pas de pourcentage : la consommation de la semaine prend la place des fenêtres.
                weekFigure.padding(.top, 12 * s)
                Text(why)
                    .font(.system(size: 10 * s))
                    .lineSpacing(1.5 * s)
                    .foregroundStyle(inkSecondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8 * s)
            case .ok(let u):
                VStack(spacing: (stale ? 5 : 7) * s) {
                    if let w = u.short { bar(w) }
                    if let w = u.long { bar(w) }
                }
                .opacity(stale ? 0.6 : 1)
                .padding(.top, (stale ? 5 : 8) * s)
                if stale, let m = u.measuredAt {
                    staleLines(m).padding(.top, 7 * s)
                } else {
                    if let elsewhere {
                        // Épuisé : la question devient « lequel prendre à la place ».
                        Text(elsewhere)
                            .font(.system(size: 11 * s, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(.top, 8 * s)
                            .help("Le service affiché qui a le plus de marge, sur sa fenêtre la plus entamée.")
                    } else if let warning = u.paceWarning {
                        // Prend la place du coût, qui passe au pied : rien à dire quand la semaine tient.
                        // 11 pt : « vers dimanche », le cas le plus long, tient à toutes les tailles.
                        Text(warning)
                            .font(.system(size: 11 * s, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(.top, 8 * s)
                            .help("Projection de ta consommation depuis le début de la fenêtre : un ordre de grandeur, qui change si tu ralentis ou accélères.")
                    } else {
                        costLine
                            .padding(.top, 8 * s)
                    }
                    // Trop long : une information secondaire part à chaque cran. Jamais plus petit.
                    ViewThatFits(in: .horizontal) {
                        ForEach(0..<5, id: \.self) { footer(u, trim: $0) }
                    }
                    .font(.system(size: 10 * s))
                    .foregroundStyle(inkSecondary)
                    .lineLimit(1)
                    .padding(.top, 2 * s)
                    .help(u.reserve.map { tr("L'anneau suit \(detail ?? tr("un seul quota")) ; \($0.label) est l'autre quota de ton forfait, ici sa fenêtre la plus entamée.") }
                          ?? (u.paceWarning == nil && elsewhere == nil ? "" : costHelp))
                }
            }
        }
        .padding(.horizontal, 20 * s)
        .padding(.vertical, 16 * s)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 6 * s) {
            Button(action: onOpen) {
                HStack(alignment: .firstTextBaseline, spacing: 5 * s) {
                    Text(id.name)
                        .font(.system(size: 13.5 * s, weight: .semibold))
                        .foregroundStyle(.white)
                        .underline(openHover, color: color.opacity(0.7))
                        .fixedSize()
                        .layoutPriority(1)
                    // « Réessayer » prend sa place : mieux vaut pas de forfait qu'un forfait coupé.
                    if !plan.isEmpty, !needsRetry {
                        Text(plan)
                            .font(.system(size: 11 * s, weight: .medium))
                            .foregroundStyle(inkSecondary)
                            .lineLimit(1)
                    }
                    Image(systemName: openHover ? "arrow.up.forward.app.fill" : "arrow.up.forward.app")
                        .font(.system(size: 11 * s, weight: .semibold))
                        .foregroundStyle(color)
                        .contentTransition(.symbolEffect(.replace))
                        .offset(x: openHover && !Motion.reduced ? 1.5 * s : 0, y: openHover && !Motion.reduced ? -1.5 * s : 0)
                        .animation(Motion.spring(0.28, 0.8), value: openHover)
                        .fixedSize()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { inside in
                onOpenHover(inside)
                if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
            .onDisappear {
                // La bulle peut se fermer sous le pointeur : rendre le curseur normal.
                if openHover { NSCursor.pop(); onOpenHover(false) }
            }
            .help("Ouvrir \(openName)")
            .accessibilityLabel("Ouvrir \(openName)")
            Spacer(minLength: 4 * s)
            if let onRetry, needsRetry {
                Button(action: onRetry) {
                    Text(retrying ? "Lecture…" : "Réessayer")
                        .font(.system(size: 10.5 * s, weight: .semibold))
                        .foregroundStyle(.white.opacity(retrying ? 0.6 : 1))
                        .padding(.horizontal, 8 * s)
                        .frame(height: 20 * s)
                        .background(Capsule().fill(Color.white.opacity(0.13)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(retrying)
                .fixedSize()
                .help("Relire le quota maintenant")
            }
        }
        .frame(height: 20 * s)
    }

    /// Un relevé ancien ou absent peut se relire tout de suite.
    private var needsRetry: Bool {
        if case .unavailable = state { return true }
        return stale
    }

    /// Relevé ancien : son âge, l'heure du prochain essai et la cause de l'échec.
    private func staleLines(_ m: Date) -> some View {
        let next = issue?.next.map { $0 > Date() ? tr(" · nouvel essai dans \(Fmt.countdown(to: $0))") : "" } ?? ""
        return VStack(alignment: .leading, spacing: 2 * s) {
            ViewThatFits(in: .horizontal) {
                Text(tr("Relevé \(Fmt.age(of: m))") + next)
                Text(tr("Relevé \(Fmt.age(of: m))") + next.replacingOccurrences(of: tr("nouvel essai"), with: tr("essai")))
                Text("Relevé \(Fmt.age(of: m))")
            }
            .font(.system(size: 10 * s, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            // Deux lignes en tout : la cause, puis l'action quand on la connaît.
            Text(issue?.why ?? tr("Nouvelle lecture en attente."))
                .lineLimit(fix == nil ? 2 : 1)
                .fixedSize(horizontal: false, vertical: true)
                .font(.system(size: 10 * s))
                .foregroundStyle(inkSecondary)
            if let fix {
                Button { fix.perform() } label: {
                    Text(copied ? tr("Copié, colle-la dans le Terminal") : fix.label)
                        .underline(!copied)
                        .font(.system(size: 10 * s))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .help(issue?.why ?? "")
    }

    private func capsule(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5 * s, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 8 * s)
                .frame(height: 20 * s)
                .background(Capsule().fill(Color.white.opacity(0.13)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    /// Une fenêtre : chiffre, retour, et une barre où un trait marque le temps écoulé. Barre à gauche
    /// du trait : la consommation va moins vite que le temps, il reste de la marge.
    private func bar(_ w: QuotaWindow) -> some View {
        let p = w.effectivePercent
        // Relevé ancien : sa valeur date, la comparer au temps d'aujourd'hui serait faux.
        let pace = stale || p >= 100 ? nil : w.elapsed()
        return VStack(spacing: 4 * s) {
            HStack(alignment: .firstTextBaseline, spacing: 5 * s) {
                Text(Fmt.used(p))
                    .font(.system(size: 14 * s, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                Text(w.label).foregroundStyle(inkSecondary)
                Spacer(minLength: 4 * s)
                Text(w.isExpired ? "remis à zéro" : w.resetsAt.map { "retour dans \(Fmt.countdown(to: $0))" } ?? "")
                    .foregroundStyle(inkSecondary)
            }
            .font(.system(size: 10 * s, weight: .medium).monospacedDigit())
            .lineLimit(1)
            .frame(height: 16 * s)
            rail(fill: p / 100, pace: pace)
        }
        .help([paceHelp(p, pace), w.isExpired ? "" : w.resetsAt.map { tr("Remise à zéro : \(Fmt.resetMoment($0))") } ?? ""]
            .filter { !$0.isEmpty }.joined(separator: "\n"))
        .accessibilityElement(children: .combine)
        .accessibilityValue(paceHelp(p, pace))
    }

    private func rail(fill: Double, pace: Double?) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(Access.track))
                Capsule().fill(color).frame(width: fill > 0 ? max(g.size.height, g.size.width * fill) : 0)
            }
            // Par-dessus : le trait dépasse de la barre sans l'épaissir.
            .overlay(alignment: .leading) {
                if let pace {
                    PaceTick(s: s)
                        .offset(x: min(g.size.width - 2 * s, max(0, g.size.width * pace - 1 * s)))
                }
            }
        }
        .frame(height: 4 * s)
    }

    private func paceHelp(_ p: Double, _ pace: Double?) -> String {
        guard let pace else { return "" }
        let left = p <= pace * 100 ? tr("il te reste de la marge") : tr("tu consommes plus vite que le temps ne passe")
        return tr("\(Fmt.used(p)) utilisés, \(Fmt.percent(pace * 100)) du temps écoulé : \(left).")
    }

    /// Période du coût : la semaine du forfait quand sa fenêtre hebdomadaire est connue,
    /// sinon les 7 derniers jours (même règle que UsageStore.weekStart).
    private var period: String {
        if let w = state.usage?.long, w.resetsAt != nil, !w.isExpired { return tr("cette semaine") }
        return tr("sur 7 jours")
    }

    /// Paiement à l'usage : le coût affiché est facturé, ce n'est plus un équivalent.
    private var billed: Bool {
        guard case .noLimits = state else { return false }
        return id == .claude || id == .codex
    }

    /// Chiffre principal d'un service sans pourcentage : coût, sinon tokens.
    @ViewBuilder private var weekFigure: some View {
        VStack(alignment: .leading, spacing: 1 * s) {
            if let c = cost, c.dollars > 0 || c.unpriced.isEmpty {
                Text("≈ \(Fmt.dollars(c.dollars))")
                    .font(.system(size: 20 * s, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                Text(period + (c.unpriced.isEmpty ? "" : tr(", partiel")))
            } else if let t = tokens {
                Text("\(Fmt.tokens(t.tokens)) tokens")
                    .font(.system(size: 20 * s, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                Text(period + tr(", tarif non public"))
            } else {
                Text("—")
                    .font(.system(size: 20 * s, weight: .semibold))
                    .foregroundStyle(inkSecondary.opacity(0.5))
                Text(id.hasCostEstimate ? "coût en calcul…" : "consommation non lisible")
            }
        }
        .font(.system(size: 10 * s, weight: .medium))
        .foregroundStyle(inkSecondary)
        .help(tokens != nil && cost == nil
              ? tr("Tokens notés par \(id.name) dans ses sessions des 7 derniers jours. Le modèle peut varier : pas de tarif fiable pour un coût.")
              : costHelp)
    }

    /// Un clic montre où est passé ce montant : la page Activité, sur ce service et cette semaine de quota.
    @ViewBuilder private var costLine: some View {
        if let c = cost, c.dollars > 0 {
            Button { ActivityStore.shared.show(id) } label: {
                HStack(spacing: 5 * s) {
                    costText
                    Image(systemName: "chevron.right").font(.system(size: 7.5 * s, weight: .bold))
                        .foregroundStyle(costHover.on ? .white : inkSecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { costHover.on = $0 }
            .accessibilityHint("Ouvre le détail par session, projet et modèle")
        } else {
            costText
        }
    }

    private var costText: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5 * s) {
            if let c = cost, c.unpriced.isEmpty || c.dollars > 0 {
                Text("≈ \(Fmt.dollars(c.dollars))")
                    .font(.system(size: 13 * s, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                Text(period + (c.unpriced.isEmpty ? "" : tr(", partiel")))
                    .font(.system(size: 10 * s, weight: .medium))
                    .foregroundStyle(inkSecondary)
            } else {
                Text(cost == nil ? costUnavailable : tr("Coût : tarif inconnu"))
                    .font(.system(size: 10 * s, weight: .medium))
                    .foregroundStyle(inkSecondary)
            }
        }
        .lineLimit(1)
        .help(costHelp)
    }

    private var costUnavailable: String {
        id.hasCostEstimate ? tr("Coût en calcul…") : tr("Coût non disponible")
    }

    private var costHelp: String {
        guard let c = cost else {
            return id.hasCostEstimate
                ? tr("Estimation à partir des tokens enregistrés localement.")
                : tr("\(id.name) ne garde pas de compteur de tokens lisible sur ce Mac : pas d'estimation possible.")
        }
        var t = billed
            ? tr("Coût au tarif API public des tokens depuis le \(Fmt.resetMoment(c.since)) : c'est ce que ta clé API facture.")
            : tr("Équivalent API : tokens depuis le \(Fmt.resetMoment(c.since)), au tarif API public. Le forfait ne facture pas ce montant.")
        if !c.unpriced.isEmpty { t += tr(" Non comptés (tarif inconnu) : \(c.unpriced.sorted().joined(separator: ", ")).") }
        return t
    }

    private func placeholder(_ label: String) -> some View {
        VStack(spacing: 4 * s) {
            HStack(alignment: .firstTextBaseline, spacing: 5 * s) {
                Text("—").font(.system(size: 14 * s, weight: .semibold)).foregroundStyle(inkSecondary.opacity(0.5))
                Text(label).font(.system(size: 10 * s, weight: .medium)).foregroundStyle(inkSecondary)
                Spacer(minLength: 0)
            }
            .frame(height: 16 * s)
            rail(fill: 0, pace: nil)
        }
    }

    /// Pied : le coût quand la phrase du rythme a pris sa place, le quota d'un modèle (Fable) ou l'autre quota
    /// d'Antigravity, données secondaires, puis l'âge du relevé. Épuisé, le quota du modèle reprend le blanc
    /// plein : c'est lui qui bloque.
    /// `trim` retire, dans l'ordre : l'heure de retour de Fable, le mot « mesuré », l'âge, la période du coût.
    private func footer(_ u: Usage, trim: Int) -> Text {
        var parts: [Text] = []
        if u.paceWarning != nil, let c = cost, c.dollars > 0 {
            parts.append(Text("≈ \(Fmt.dollars(c.dollars))" + (trim < 4 ? " \(period)" + (c.unpriced.isEmpty ? "" : ",") : "")
                              + (c.unpriced.isEmpty ? "" : tr(" partiel"))))
        }
        if let w = u.scoped {
            let full = w.effectivePercent >= 100
            // Remis à zéro avec la semaine : inutile de répéter l'heure.
            let own = w.resetsAt.map { r in u.long?.resetsAt.map { abs(r.timeIntervalSince($0)) > 60 } ?? true } ?? false
            let back = trim < 1 && own && !w.isExpired ? w.resetsAt.map { " · \(Fmt.countdown(to: $0))" } ?? "" : ""
            parts.append(Text("\(w.label) \(Fmt.used(w.effectivePercent))\(back)")
                .fontWeight(full ? .semibold : .medium)
                .foregroundStyle(.white.opacity(full ? 1 : Access.highContrast ? 0.9 : 0.66)))
        }
        if let detail { parts.append(Text(detail)) }
        if let w = u.reserve { parts.append(Text("\(w.label) \(Fmt.used(w.effectivePercent))")) }
        if trim < 3 || parts.isEmpty, let m = u.measuredAt {
            parts.append(Text((parts.isEmpty ? tr("Mesuré ") : trim < 2 ? tr("mesuré ") : "") + Fmt.age(of: m)))
        }
        return parts.dropFirst().reduce(parts.first ?? Text("")) { $0 + Text(" · ") + $1 }
    }
}

// MARK: - Panneau complet

struct EdgeView: View {
    @ObservedObject var prefs: Prefs
    @ObservedObject var store: UsageStore
    @ObservedObject var panel: PanelState
    @ObservedObject var sessions: SessionStore = .shared
    let openSettings: () -> Void

    var body: some View {
        let ids = prefs.activeProviders
        let L = prefs.panelLayout
        let shownIndex = panel.shown.flatMap { ids.firstIndex(of: $0) }
        let progress: Double = (shownIndex != nil && !panel.retracted) ? 1 : 0
        // Liste épinglée : elle reste ouverte, la bulle d'un anneau survolé passe par-dessus.
        let listOpen = L.sessions && (panel.sessionsHovered || panel.sessionsPinned) && !panel.retracted
        let listRows = SessionList.layout(sessions.sessions, maxRows: L.maxListRows, pinned: prefs.pinnedSessions,
                                          expanded: panel.sessionsExpanded, note: !sessions.maskedWaiting.isEmpty,
                                          folded: prefs.foldedGroups, cap: prefs.sessionMax).totalRows
        // Au repos, étroit : les petits anneaux remplacent les grands. Barre du haut rentrée : seul son pied
        // reste visible, là où sont les chiffres ; on ne garde que les repères.
        let hideContent = (L.isTop || L.narrow) && panel.retracted

        ZStack(alignment: .topLeading) {
            // Liste ouverte : la bulle est une carte opaque posée dessus ; fusionnée, elle formerait
            // avec le bas de la liste un pont d'encre entre deux angles nets.
            GooBackground(layout: L, bubbleRow: Double(shownIndex ?? lastRow(ids)), bubbleProgress: listOpen ? 0 : progress,
                          listRows: listRows, listProgress: listOpen ? 1 : 0)
                .animation(Motion.spring(0.42, 0.8), value: progress)
                .animation(Motion.spring(0.38, 0.88), value: shownIndex)
                .animation(Motion.spring(0.42, 0.82), value: listOpen)

            // Liste des sessions
            if listOpen {
                let b = L.list(rows: listRows, progress: 1)
                SessionList(sessions: sessions.sessions, all: sessions.listable, hidden: prefs.hiddenHosts,
                            pinned: panel.sessionsPinned,
                            onToggleHost: { prefs.setHost($0.id, visible: prefs.hiddenHosts.contains($0.id)) },
                            onUnpin: { panel.sessionsPinned = false; panel.sessionsHovered = false; panel.sessionsExpanded = false },
                            pinnedIDs: prefs.pinnedSessions, expanded: panel.sessionsExpanded,
                            onPin: { prefs.togglePin($0.id) },
                            onToggleExpanded: { panel.sessionsExpanded.toggle() },
                            folded: prefs.foldedGroups, onToggleGroup: { prefs.toggleFold($0) }, cap: prefs.sessionMax,
                            maxRows: L.maxListRows, hideNames: prefs.hideSessionNames,
                            s: L.t, onOpen: { sessions.open($0) }, onMarkSeen: { sessions.markSeen($0) },
                            masked: sessions.maskedWaiting,
                            onShowMasked: { for h in Set(sessions.maskedWaiting.map(\.host.id)) { prefs.setHost(h, visible: true) } },
                            opening: sessions.opening, openIssues: sessions.openIssues,
                            hoveredRow: panel.hoveredSessionRow,
                            highlightRow: panel.lastSessionRow,
                            onRowHover: {
                                panel.hoveredSessionRow = $0
                                if let r = $0 { panel.lastSessionRow = r }
                                panel.openHover = $0 != nil
                            },
                            keyRow: panel.keySession)
                    .frame(width: L.listW - L.overlap, height: L.listH(rows: listRows), alignment: .topLeading)
                    // Une bulle ouverte par-dessus : la liste s'efface, on ne lit qu'une chose à la fois.
                    .opacity(shownIndex == nil ? 1 : 0.25)
                    .animation(Motion.hover, value: shownIndex == nil)
                    .offset(x: L.contentOrigin(b).x, y: L.contentOrigin(b).y)
                    .transition(.settle(from: L.listAnchor))
            }

            // Sessions : anneau en tête de colonne, filet avant les services
            if L.sessions {
                SessionRingMark(sessions: sessions.sessions, layout: L)
                    .contentShape(Rectangle())
                    .onTapGesture { if !panel.suppressTap { panel.sessionsPinned.toggle() } }
                    .help((panel.sessionsPinned ? tr("Désépingler la liste") : tr("Épingler la liste ouverte"))
                          + (HotKeyCenter.shared.shortcut.map { tr(". Au clavier : \($0.label)") } ?? ""))
                    .accessibilityAction { panel.sessionsPinned.toggle() }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint(panel.sessionsPinned ? "Désépingle la liste des sessions" : "Garde la liste des sessions ouverte")
                    .accessibilityHidden(hideContent)
                    .position(L.sessRing)
                    .opacity(hideContent ? 0 : 1)
                Rectangle().fill(Color.white.opacity(0.09))
                    .frame(width: L.dividerSize.width, height: L.dividerSize.height)
                    .position(L.dividerCenter)
                    .opacity(hideContent || ids.isEmpty ? 0 : 1)
            }

            // Bulle
            if let i = shownIndex, let id = panel.shown {
                let b = L.bubble(row: Double(i), progress: 1)
                DetailBubble(id: id, state: store.state(id),
                             plan: store.plan(id),
                             detail: id == .antigravity ? store.state(id).usage?.plan : nil,
                             color: prefs.color(id),
                             cost: store.costs[id], tokens: store.tokens[id], openName: prefs.openTargetName(id), s: L.t,
                             openHover: panel.openHover,
                             onOpen: { prefs.open(id) },
                             onOpenHover: { panel.openHover = $0 },
                             stale: store.isStale(id), issue: store.issues[id], retrying: store.retrying.contains(id),
                             onRetry: { store.retry(id) },
                             fix: store.fix(id), copied: store.copied != nil && store.copied == store.fix(id),
                             onHide: store.canHide(id) ? { store.show(id, false) } : nil,
                             elsewhere: store.elsewhere(id))
                    .frame(width: L.bubbleW - L.overlap, height: L.bubbleH, alignment: .topLeading)
                    // Au-dessus de la liste épinglée : carte plus claire que l'encre, pour s'en détacher, et arrêtée
                    // au bord de la colonne, sans mordre sur les anneaux.
                    .background {
                        if listOpen {
                            RoundedRectangle(cornerRadius: L.bubbleVisibleRadius, style: .continuous)
                                .fill(panelInkRaised)
                                .strokeBorder(.white.opacity(Access.highContrast ? 0.75 : 0), lineWidth: 1)
                                .shadow(color: .black.opacity(0.45), radius: 14 * L.s, x: 0, y: 6 * L.s)
                        }
                    }
                    .offset(x: L.contentOrigin(b).x, y: L.contentOrigin(b).y)
                    .transition(.settle(from: L.bubbleAnchor))
                    .id(id)
            }

            // Anneaux
            ForEach(Array(ids.enumerated()), id: \.element) { i, id in
                let c = L.ringCenter(i)
                let face = store.ringFace(id)
                // Survol : l'anneau visé grossit à peine, les autres s'effacent un peu (mise au point).
                let focused = panel.hovered == id && !panel.retracted
                let dimmed = panel.hovered != nil && !focused && !panel.retracted
                VStack(spacing: L.labelGap) {
                    UsageRing(id: id, percent: face.percent, available: face.look != .off, look: face.look, pace: face.pace,
                              style: prefs.ringStyle(id, fraction: face.look == .noLimits ? 1 : (face.percent ?? 0) / 100), layout: L)
                        .scaleEffect(focused && !Motion.reduced ? 1.06 : 1)
                    RingLabel(face: face, dot: store.otherLimit(id) != nil, layout: L)
                }
                .opacity(hideContent ? 0 : dimmed ? 0.62 : 1)
                .animation(Motion.spring(0.3, 0.86), value: panel.hovered)
                .frame(width: L.itemW)
                .contentShape(Rectangle().size(width: L.itemHitW, height: L.itemRect(i).height)
                    .offset(x: (L.itemW - L.itemHitW) / 2))
                .onTapGesture {
                    guard !panel.suppressTap else { return }
                    store.activate(id)
                }
                // Avant `position`, qui prend tout le panneau : VoiceOver cadre l'anneau, pas la colonne.
                .modifier(spoken(id, face))
                .accessibilityHidden(hideContent)
                .position(x: c.x, y: c.y + L.itemDrop)
            }

            // Réglages : petite roue au pied de la colonne, discrète
            Button(action: openSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 13 * L.s, weight: .medium))
                    .foregroundStyle(.white.opacity(panel.gearHovered || Access.highContrast ? 0.85 : 0.5))
                    .frame(width: L.gearD, height: L.gearD)
                    .background(Circle().fill(Color.white.opacity(panel.gearHovered ? 0.07 : 0)))
                    .contentShape(Circle())
                    .animation(Motion.hover, value: panel.gearHovered)
            }
            .buttonStyle(GearStyle())
            .onHover { panel.gearHovered = $0 }
            .position(L.gearCenter)
            .opacity(hideContent ? 0 : 1)
            .help("Réglages")
            .accessibilityLabel("Réglages")

            // Pastille : la fenêtre que montrent les anneaux ; un clic échange 5 h et 7 j
            Button { prefs.ringMetric = prefs.ringMetric.toggled } label: {
                RingMetricChip(metric: prefs.ringMetric, layout: L, hovered: panel.metricHovered)
                    .contentShape(Capsule())
                    .animation(Motion.hover, value: panel.metricHovered)
            }
            .buttonStyle(MetricStyle())
            .onHover { panel.metricHovered = $0 }
            .position(L.metricCenter)
            .opacity(hideContent || ids.isEmpty ? 0 : 1)   // sessions seules : aucun anneau à régler
            .accessibilityHidden(ids.isEmpty)
            .help("Les anneaux montrent : \(prefs.ringMetric.label). Cliquer pour passer à \(prefs.ringMetric.toggled.label).")
            .accessibilityLabel("Les anneaux montrent : \(prefs.ringMetric.label)")
            .accessibilityHint("Passe à \(prefs.ringMetric.toggled.label)")

            // Repères visibles quand le panneau est rentré
            ForEach(Array(ids.enumerated()), id: \.element) { i, id in
                let face = store.ringFace(id)
                Group {
                    if L.narrow {
                        MiniRing(face: face, style: prefs.ringStyle(id, fraction: face.look == .noLimits ? 1 : (face.percent ?? 0) / 100), layout: L)
                            .modifier(spoken(id, face))
                            .accessibilityHidden(!panel.retracted)
                    } else {
                        RestMarker(level: face.level, faded: face.look == .stale, style: prefs.ringStyle(id, fraction: 1), layout: L)
                    }
                }
                .position(L.marker(at: L.ringCenter(i)))
                .opacity(panel.retracted ? 1 : 0)
                .animation(Motion.hover.delay(panel.retracted ? 0.18 : 0), value: panel.retracted)
            }
            // Panneau rentré : repère orange tant qu'une session t'attend ; corail, plus long et plus épais si l'une est bloquée
            if L.sessions, L.narrow {
                MiniSessions(sessions: sessions.sessions, layout: L)
                    .position(L.marker(at: L.sessCenter))
                    .accessibilityAction { panel.sessionsPinned = true; panel.retracted = false }
                    .accessibilityHidden(!panel.retracted)
                    .opacity(panel.retracted ? 1 : 0)
                    .animation(Motion.hover.delay(panel.retracted ? 0.18 : 0), value: panel.retracted)
            } else if L.sessions {
                let blocked = sessions.waiting.contains(where: \.blocked)
                Capsule()
                    .fill(blocked ? SessionInk.blocked : SessionInk.waiting)
                    .frame(width: L.markerSize.width * (blocked ? (L.isTop ? 1.5 : 2) : 1), height: L.markerSize.height * (blocked ? (L.isTop ? 2 : 1.5) : 1))
                    .position(L.marker(at: L.sessCenter))
                    .opacity(panel.retracted && !sessions.waiting.isEmpty ? 1 : 0)
            }
        }
        .frame(width: L.width, height: L.height, alignment: .topLeading)
        .offset(panel.retracted ? L.retractOffset : .zero)
        .animation(Motion.reduced ? nil : Motion.spring(0.45, 0.88), value: panel.retracted)
        .environment(\.colorScheme, .dark)
        .id(panel.displayOptions)
    }

    private func lastRow(_ ids: [ProviderID]) -> Int { max(0, ids.count / 2) }

    /// Ce que VoiceOver dit et propose d'un anneau, grand ou petit.
    private func spoken(_ id: ProviderID, _ face: RingFace) -> RingAccess {
        let open = tr("Ouvre \(prefs.openTargetName(id))")
        return RingAccess(label: Fmt.aloud("\(id.name), \(face.spoken)") + (store.otherLimit(id).map { ". \($0)" } ?? ""),
                          hint: face.look == .off ? store.fix(id).flatMap { $0.word == nil ? nil : $0.label } ?? open : open,
                          activate: { store.activate(id) }, detail: { panel.showDetail(id) }, refresh: { store.retry(id) })
    }
}

private struct RingAccess: ViewModifier {
    let label: String, hint: String
    let activate: () -> Void, detail: () -> Void, refresh: () -> Void

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityHint(hint)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { activate() }
            .accessibilityAction(named: "Afficher le détail") { detail() }
            .accessibilityAction(named: "Actualiser") { refresh() }
    }
}

// MARK: - Au repos

/// Panneau rentré : une piste discrète, remplie par crans selon le quota. Sans quota lisible, un simple point.
struct RestMarker: View {
    let level: Double?
    let faded: Bool
    let style: AnyShapeStyle
    let layout: EdgeLayout

    var body: some View {
        let L = layout, size = L.markerSize, thick = min(size.width, size.height), long = max(size.width, size.height)
        // Le remplissage part du bas, ou de la gauche en haut de l'écran.
        ZStack(alignment: L.isTop ? .leading : .bottom) {
            if let level {
                Capsule().fill(Color.white.opacity(Access.highContrast ? 0.4 : 0.22))
                if level > 0 {
                    Capsule().fill(style).opacity(faded ? 0.55 : 1)
                        .frame(width: L.isTop ? long * level : thick, height: L.isTop ? thick : long * level)
                }
            } else {
                Circle().fill(style).opacity(0.7).frame(width: thick, height: thick)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: size.width, height: size.height)
    }
}

/// Colonne étroite : l'anneau sans glyphe, le chiffre dessous. L'ordre des services ne change pas ; le survol rend le glyphe.
struct MiniRing: View {
    let face: RingFace
    let style: AnyShapeStyle
    let layout: EdgeLayout

    var body: some View {
        let t = layout.t, d = layout.miniD, w = 3.4 * t, old = face.look == .stale
        VStack(spacing: 3 * t) {
            ZStack {
                if face.look == .noLimits {
                    Circle().stroke(style, style: StrokeStyle(lineWidth: 1.6 * t, lineCap: .round, dash: [0.1, 3.9 * t]))
                } else {
                    Circle().stroke(Color.white.opacity(Access.track), lineWidth: w)
                }
                if let p = face.percent, face.look != .off, face.look != .noLimits, p > 0 {
                    Circle()
                        .trim(from: 0, to: max(0.02, p / 100))
                        .stroke(style, style: StrokeStyle(lineWidth: w, lineCap: old ? .butt : .round, dash: old ? [2 * t, 2 * t] : []))
                        .rotationEffect(.degrees(-90))
                        .animation(Motion.value, value: p)
                }
            }
            .frame(width: d - w, height: d - w)
            // Un mot (« Installer ») ne tient pas ici : le point d'exclamation dit qu'il y a quelque chose à faire.
            let text = face.look == .off && face.text.count > 1 ? "!" : face.text
            // Trop long pour la colonne (« 6 j 23 h ») : la plus grande unité seule (« 6 j »).
            ViewThatFits(in: .horizontal) {
                Text(text).fixedSize()
                Text(text.split(separator: " ").prefix(2).joined(separator: " ")).fixedSize()
            }
            .font(.system(size: Access.pt(10 * t), weight: .semibold).monospacedDigit())
            .foregroundStyle(face.look == .off || old ? inkSecondary : .white)
            .frame(width: layout.isTop ? layout.pitch - 8 * t : layout.restW - 6)
        }
    }
}

/// Colonne étroite : combien de sessions t'attendent ; bloquées en carré corail, comme partout.
struct MiniSessions: View {
    let sessions: [AgentSession]
    let layout: EdgeLayout

    var body: some View {
        let t = layout.t, d = layout.miniD
        let blocked = sessions.filter(\.blocked).count, unread = sessions.filter(\.unread).count
        let count = blocked > 0 ? blocked : unread
        ZStack {
            if blocked > 0 {
                RoundedRectangle(cornerRadius: 6 * t, style: .continuous).fill(SessionInk.blocked)
            } else {
                Circle().strokeBorder(unread > 0 ? SessionInk.waiting : sessions.contains { $0.phase == .working } ? SessionInk.working : Color.white.opacity(Access.track), lineWidth: 2 * t)
            }
            Text("\(count)")
                .font(.system(size: 12 * t, weight: .semibold).monospacedDigit())
                .foregroundStyle(blocked > 0 ? panelInk : unread > 0 ? SessionInk.waiting : inkSecondary)
        }
        .frame(width: d - 2 * t, height: d - 2 * t)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sessions : \(blocked) bloquée\(blocked > 1 ? "s" : ""), \(unread) à lire")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Ouvre la liste des sessions")
    }
}

/// Pastille « 5 h / 7 j / max » : dit quelle fenêtre montrent les anneaux. Dessinée aussi, figée,
/// dans les vidéos de présentation.
struct RingMetricChip: View {
    let metric: RingMetric
    let layout: EdgeLayout
    var hovered = false

    var body: some View {
        let L = layout
        Text(metric.chip)
            .font(.system(size: Access.pt(11 * L.s), weight: .semibold).monospacedDigit())
            .foregroundStyle(.white.opacity(hovered || Access.highContrast ? 0.92 : 0.62))
            .frame(width: L.metricSize.width, height: L.metricSize.height)
            .background(Capsule().fill(Color.white.opacity(hovered ? 0.13 : 0.07)))
    }
}

private struct MetricStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !Motion.reduced ? 0.92 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

private struct GearStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Circle().fill(Color.white.opacity(configuration.isPressed ? 0.12 : 0)))
            .scaleEffect(configuration.isPressed && !Motion.reduced ? 0.92 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
