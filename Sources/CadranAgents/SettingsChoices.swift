import SwiftUI

// Pièces communes des réglages : lignes sans boîte, choix en segments, explications dépliables,
// écran miniature. Pas de @State sans les macros SwiftUI : l'état local passe par `Flag`.

final class Flag: ObservableObject { @Published var on = false }

/// Fond des pages, et de l'onglet qui s'y ouvre.
let settingsPage = Color(nsColor: .textBackgroundColor)

// MARK: - Lignes

/// Groupe de lignes, titré ou non. Un filet sépare les lignes : ni cadre, ni fond.
struct SettingGroup<Content: View>: View {
    var title: Text? = nil
    var help: Text? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                HStack(spacing: 6) {
                    title.font(.headline).accessibilityAddTraits(.isHeader)
                    if let help { HelpTip(text: help) }
                }
                .padding(.bottom, 8)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingRow<Control: View>: View {
    @Environment(\.isEnabled) private var isEnabled
    let title: Text
    var detail: Text? = nil
    var help: Text? = nil
    @ViewBuilder let control: Control

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        title
                        if let help { HelpTip(text: help) }
                    }
                    detail?.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .opacity(isEnabled ? 1 : 0.5)
                Spacer(minLength: 12)
                control
            }
            .padding(.vertical, 7)
            .frame(minHeight: 44)
        }
    }
}

struct SwitchRow: View {
    let title: Text
    var detail: Text? = nil
    var help: Text? = nil
    let isOn: Binding<Bool>

    var body: some View {
        SettingRow(title: title, detail: detail, help: help) {
            Toggle(isOn: isOn) { title }.labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
}

/// Nombre libre : pris en compte à la frappe, remis au propre en quittant le champ.
struct NumberField: View {
    final class Draft: ObservableObject { @Published var text: String? = nil }
    let name: Text
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int
    @StateObject private var draft = Draft()
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            TextField(text: Binding(get: { draft.text ?? String(value) }, set: { t in
                let digits = String(t.filter(\.isNumber).prefix(4))
                if draft.text != digits { draft.text = digits }
                if let n = Int(digits), n >= range.lowerBound { set(n) }
            })) { name }
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(width: 60)
            .focused($focused)
            .onSubmit { draft.text = nil }
            .onChange(of: focused) { _, on in if !on { draft.text = nil } }
            Stepper(value: Binding(get: { value }, set: { draft.text = nil; set($0) }), in: range, step: step) { name }
                .labelsHidden()
        }
    }

    private func set(_ n: Int) {
        let n = min(max(n, range.lowerBound), range.upperBound)
        if n != value { value = n }
    }
}

/// Phrase sous un groupe ; `alert` : un problème à régler, signalé par un triangle.
struct SettingNote: View {
    let text: Text
    var alert = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if alert { Image(systemName: "exclamationmark.triangle").accessibilityHidden(true) }
            text.fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
        .foregroundStyle(alert ? .primary : .secondary)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }
}

/// « ? » discret : l'explication longue s'ouvre à la demande.
struct HelpTip: View {
    let text: Text
    @StateObject private var tip = Flag()

    var body: some View {
        Button { tip.on.toggle() } label: {
            Image(systemName: "questionmark.circle").font(.system(size: 12)).foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Explication")
        .popover(isPresented: $tip.on, arrowEdge: .bottom) {
            text.font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 280, alignment: .leading)
                .padding(14)
        }
    }
}

// MARK: - Choix

struct Choice<T: Hashable>: Identifiable {
    let id: T
    let label: String
    /// Lu par VoiceOver, quand le libellé visible est abrégé.
    let spoken: String
    let glyph: AnyView?

    init(_ id: T, _ label: String, spoken: String? = nil, glyph: AnyView? = nil) {
        self.id = id
        self.label = label
        self.spoken = spoken ?? label
        self.glyph = glyph
    }
}

/// Un seul choix parmi quelques-uns, avec un petit dessin si la différence se voit.
struct Segments<T: Hashable>: View {
    let name: String
    @Binding var selection: T
    let choices: [Choice<T>]
    /// Occupe toute la largeur, en parts égales.
    var wide = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(choices) { c in
                SegmentButton(choice: c, on: c.id == selection, wide: wide) { selection = c.id }
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.07)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }
}

private struct SegmentButton<T: Hashable>: View {
    @Environment(\.colorScheme) private var scheme
    @StateObject private var hover = Flag()
    let choice: Choice<T>
    let on: Bool
    let wide: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        Button(action: action) {
            HStack(spacing: 7) {
                choice.glyph
                // Le gras réserve sa place : rien ne bouge quand le choix change.
                Text(choice.label).fontWeight(.semibold).hidden()
                    .overlay(Text(choice.label).fontWeight(on ? .semibold : .regular))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(on || hover.on ? .primary : .secondary)
            .padding(.horizontal, 10)
            .frame(maxWidth: wide ? .infinity : nil)
            .frame(height: 26)
            .background {
                if on {
                    shape.fill(scheme == .dark ? Color.white.opacity(0.2) : .white).shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
        .accessibilityLabel(choice.spoken)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Fenêtre suivie par l'anneau : un arc court, un long, ou les deux.
struct RingGlyph: View {
    let metric: RingMetric
    let color: Color

    var body: some View {
        ZStack {
            Circle().fill(panelInk)
            switch metric {
            case .short: arc(0.3, inset: 4)
            case .long: arc(0.7, inset: 4)
            case .highest: arc(0.7, inset: 3); arc(0.3, inset: 6.5)
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }

    private func arc(_ f: Double, inset: CGFloat) -> some View {
        ZStack {
            Circle().stroke(.white.opacity(0.22), lineWidth: 2)
            Circle().trim(from: 0, to: f).stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
        }
        .padding(inset)
    }
}

/// Place que garde le panneau au repos, sur le bord choisi.
struct RestGlyph: View {
    let rest: RestStyle
    let edge: DockEdge

    var body: some View {
        let t: CGFloat = rest == .full ? 7 : rest == .narrow ? 4 : 1.5
        RoundedRectangle(cornerRadius: 2.5).strokeBorder(.secondary, lineWidth: 1)
            .overlay(alignment: edge == .top ? .top : edge == .left ? .leading : .trailing) {
                Rectangle().fill(.primary)
                    .frame(width: edge == .top ? 11 : t, height: edge == .top ? min(t, 5.5) : 9)
            }
            .frame(width: 21, height: 15)
            .accessibilityHidden(true)
    }
}

// MARK: - Encre

/// Forme du panneau : coins arrondis vers l'intérieur, congés concaves contre le bord où il s'accroche.
/// Sert au panneau miniature et à l'onglet ouvert de la colonne.
struct InkShape: Shape {
    var edge: DockEdge = .right
    var radius: CGFloat = 12
    var fillet: CGFloat = 12

    func path(in rect: CGRect) -> Path {
        let top = edge == .top
        let T = top ? rect.height : rect.width, L = top ? rect.width : rect.height
        let r = min(radius, T / 2, L / 2), f = min(fillet, T - r)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            switch edge {
            case .right: CGPoint(x: rect.minX + x, y: rect.minY + y)
            case .left: CGPoint(x: rect.maxX - x, y: rect.minY + y)
            case .top: CGPoint(x: rect.minX + y, y: rect.maxY - x)
            }
        }
        var s = Path()
        s.move(to: p(T, -f))
        s.addQuadCurve(to: p(T - f, 0), control: p(T, 0))
        s.addLine(to: p(r, 0))
        s.addQuadCurve(to: p(0, r), control: p(0, 0))
        s.addLine(to: p(0, L - r))
        s.addQuadCurve(to: p(r, L), control: p(0, L))
        s.addLine(to: p(T - f, L))
        s.addQuadCurve(to: p(T, L + f), control: p(T, L))
        s.closeSubpath()
        return s
    }
}

// MARK: - Écran miniature

/// Place du panneau dans l'écran miniature. Proportions grossies : à l'échelle réelle, on ne verrait rien.
struct MiniLayout {
    let size: CGSize
    let edge: DockEdge
    var rest: RestStyle = .full
    /// 0 à 1 le long du bord, comme le réglage.
    var position: Double = 0.5
    var scale: Double = 0.9
    let count: Int

    /// Barre des menus.
    var bar: CGFloat { size.height * 0.05 }
    var top: Bool { edge == .top }
    /// Congés compris, le panneau garde cette marge aux deux bouts.
    private var margin: CGFloat { 10 }
    private var long: CGFloat { (top ? size.width : size.height - bar) - 2 * margin }
    var pitch: CGFloat {
        let n = CGFloat(max(count, 1)) + 0.5
        return min(size.height * 0.125 * CGFloat(scale) * (rest == .full ? 1 : 0.72), long / n)
    }
    var length: CGFloat { pitch * (CGFloat(max(count, 1)) + 0.5) }
    var thick: CGFloat { rest == .hidden ? 5 : pitch * (rest == .narrow ? 0.95 : 1.4) }
    /// Course du panneau le long de son bord.
    var travel: CGFloat { max(long - length, 1) }

    var column: CGRect {
        let start = (top ? 0 : bar) + margin + travel * CGFloat(min(max(position, 0), 1))
        return switch edge {
        case .top: CGRect(x: start, y: bar, width: length, height: thick)
        case .left: CGRect(x: 0, y: start, width: thick, height: length)
        case .right: CGRect(x: size.width - thick, y: start, width: thick, height: length)
        }
    }

    /// Bord le plus proche d'un point, et position qui centre le panneau sur lui.
    static func nearest(to p: CGPoint, in size: CGSize) -> DockEdge {
        let d: [(DockEdge, CGFloat)] = [(.left, p.x), (.right, size.width - p.x), (.top, p.y)]
        return d.min { $0.1 < $1.1 }!.0
    }

    func position(centeredOn p: CGPoint) -> Double {
        let along = top ? p.x : p.y - bar
        return Double(min(max((along - margin - length / 2) / travel, 0), 1))
    }
}

/// L'écran sert de réglage : un clic sur un emplacement libre y met le panneau, qui se glisse aussi à la main.
struct ScreenPicker: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var prefs: Prefs
    let colors: [Color]
    /// Taille affichée, réduite si l'écran est trop petit.
    let scale: Double

    var body: some View {
        GeometryReader { g in
            let now = layout(prefs.edge, g.size)
            ZStack(alignment: .topLeading) {
                desk(g.size, bar: now.bar)
                ForEach([DockEdge.left, .top, .right].filter { $0 != prefs.edge }) { e in
                    FreeSpot(edge: e, layout: MiniLayout(size: g.size, edge: e, scale: scale, count: colors.count)) { prefs.edge = e }
                }
                panel(now)
                    .accessibilityElement()
                    .accessibilityLabel("Panneau : \(prefs.edge.label)")
                    .offset(x: now.column.minX, y: now.column.minY)
                PanelGrab(hot: now.column.insetBy(dx: -8, dy: -8)) { at in
                    let e = MiniLayout.nearest(to: at, in: g.size)
                    if prefs.edge != e { prefs.edge = e }
                    let p = layout(e, g.size).position(centeredOn: at)
                    if e == .top { prefs.horizontalPosition = p } else { prefs.verticalPosition = p }
                }
                .accessibilityHidden(true)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Bord de l'écran")
    }

    private func layout(_ e: DockEdge, _ size: CGSize) -> MiniLayout {
        MiniLayout(size: size, edge: e, rest: prefs.rest, position: e == .top ? prefs.horizontalPosition : prefs.verticalPosition,
                   scale: scale, count: colors.count)
    }

    private func desk(_ size: CGSize, bar: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Color(hex: scheme == .dark ? "#234750" : "#2F6470")
            Rectangle().fill(.black.opacity(0.22)).frame(height: bar)
            // Une fausse fenêtre, pour lire l'image comme un écran.
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white.opacity(0.1))
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 4) { ForEach(0..<3) { _ in Circle().fill(.white.opacity(0.3)).frame(width: 5, height: 5) } }.padding(8)
                }
                .frame(width: size.width * 0.44, height: size.height * 0.42)
                .offset(x: size.width * 0.28, y: size.height * 0.38)
        }
        .accessibilityHidden(true)
    }

    private func panel(_ m: MiniLayout) -> some View {
        let c = m.column, r = m.rest == .hidden ? 2.5 : m.pitch * 0.34
        return ZStack(alignment: .topLeading) {
            InkShape(edge: m.edge, radius: r, fillet: min(r, 8)).fill(panelInk)
            ForEach(Array(colors.enumerated()), id: \.offset) { i, color in
                let along = m.pitch * (CGFloat(i) + 0.75), across = m.thick / 2
                Group {
                    if m.rest == .hidden {
                        Capsule().fill(color).frame(width: m.top ? m.pitch * 0.6 : 2.5, height: m.top ? 2.5 : m.pitch * 0.6)
                    } else {
                        ZStack {
                            Circle().stroke(.white.opacity(0.2), lineWidth: m.pitch * 0.12)
                            Circle().trim(from: 0, to: 0.65).stroke(color, style: StrokeStyle(lineWidth: m.pitch * 0.12, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        .frame(width: m.pitch * 0.58, height: m.pitch * 0.58)
                    }
                }
                .position(x: m.top ? along : across, y: m.top ? across : along)
            }
        }
        .frame(width: c.width, height: c.height)
    }
}

/// Prise du panneau miniature. En AppKit : dans une page qui défile, un DragGesture ne répond pas à coup sûr.
/// Couvre tout l'écran miniature mais ne prend la souris que sur le panneau.
private struct PanelGrab: NSViewRepresentable {
    let hot: CGRect
    let move: (CGPoint) -> Void

    final class Grab: NSView {
        var hot = CGRect.zero { didSet { if hot != oldValue { window?.invalidateCursorRects(for: self) } } }
        var move: (CGPoint) -> Void = { _ in }
        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { hot.contains(convert(point, from: superview)) ? self : nil }
        override func resetCursorRects() { addCursorRect(hot.intersection(bounds), cursor: .openHand) }
        override func mouseDown(with event: NSEvent) {}
        override func mouseDragged(with event: NSEvent) { move(convert(event.locationInWindow, from: nil)) }
    }

    func makeNSView(context: Context) -> Grab { Grab() }
    func updateNSView(_ v: Grab, context: Context) {
        v.move = move
        v.hot = hot
    }
}

/// Emplacement libre : pointillé et nommé, plus clair au survol.
private struct FreeSpot: View {
    @StateObject private var hover = Flag()
    let edge: DockEdge
    let layout: MiniLayout
    let action: () -> Void

    var body: some View {
        let c = layout.column
        let shape = InkShape(edge: edge, radius: layout.pitch * 0.34, fillet: 8)
        let name = Text(edge.label).font(.callout.weight(.medium)).foregroundStyle(.white).fixedSize()
        Button(action: action) {
            let spot = shape.fill(.white.opacity(hover.on ? 0.34 : 0.14))
                .overlay(shape.stroke(.white.opacity(hover.on ? 1 : 0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                .frame(width: c.width, height: c.height)
            Group {
                switch edge {
                case .left: HStack(spacing: 8) { spot; name }
                case .right: HStack(spacing: 8) { name; spot }
                case .top: VStack(spacing: 4) { spot; name }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
        .accessibilityLabel("Placer le panneau : \(edge.label)")
        // Le nom dépasse vers l'intérieur : l'emplacement garde sa place exacte contre le bord.
        .frame(width: layout.size.width, height: layout.size.height, alignment: edge == .left ? .leading : edge == .right ? .trailing : .top)
        .offset(y: edge == .top ? layout.bar : c.midY - layout.size.height / 2)
    }
}
