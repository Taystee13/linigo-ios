import SwiftUI

/* Couleurs des autocollants (stickers-linigo), les mêmes en thème clair et sombre */
private let sceneViolet = Color(hex: 0x9F80FA)
private let ink = Color(hex: 0x171A2C)
private let stickerYellow = Color(hex: 0xFCDC35)
private let confettiColors = [stickerYellow, .white, Color(hex: 0xFF8FB1), ink]

/// Ce que les mascottes montrent à l'étape en cours (SetupProps.kt d'Android).
enum SetupProp: Equatable {
    /// Drapeaux de la langue choisie
    case flags(String)
    /// Une étoile par favori ; une étoile vide tant qu'il n'y en a pas
    case stars(Int)
    /// Repère de position : « ! » tant qu'une autorisation manque, coche une fois accordée
    case pin(Bool)
    case none
}

/// Place d'une mascotte à chaque étape : décalage horizontal, ou nil quand elle attend sous le quai.
private struct Role {
    let mode: String
    let places: [CGFloat?]
}

private let cast = [
    Role(mode: Mode.train, places: [-88, nil, 0, -88]),
    Role(mode: Mode.bus, places: [88, nil, nil, 88]),
    Role(mode: Mode.tram, places: [0, 0, nil, 0]),
]

/// Fraction (0 à 1) d'une boucle de 6 s
private func loop(_ d: Date) -> Double { d.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 6) / 6 }

/// Scène de l'assistant, au-dessus des étapes (SetupScene.kt d'Android) : le train, le tram et le bus disent le titre dans
/// une bulle. Ils se relaient d'une étape à l'autre et sautent quand `cheer` change (langue choisie, favori ajouté,
/// autorisation accordée). Rien ne bouge si les animations sont réduites.
struct SetupScene: View {
    let step: Int
    let title: String
    let prop: SetupProp
    let cheer: String
    let height: CGFloat
    @State private var hopAt = Date.distantPast
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack(alignment: .bottom) {
            sceneViolet
            Confetti(falling: step == cast[0].places.count - 1, still: still)
            ForEach(Array(cast.enumerated()), id: \.offset) { i, role in
                Actor(role: role, step: step, index: i, hopAt: hopAt, still: still, worried: prop == .pin(false))
            }
            Props(prop: prop, still: still)
            // Le quai
            Rectangle().fill(ink).frame(height: 10)
        }
        .overlay(alignment: .top) {
            Bubble(title: title)
                .id(title)
                .transition(still ? .identity : .asymmetric(insertion: .scale(scale: 0.7, anchor: .bottom).combined(with: .opacity), removal: .opacity))
                .padding(.top, 14).padding(.horizontal, 16)
        }
        .animation(still ? nil : .spring(response: 0.4, dampingFraction: 0.65), value: title)
        .frame(height: height)
        .clipShape(shapeXl)
        .onChange(of: cheer) { _, _ in if !still { hopAt = Date() } }
    }
}

private struct Actor: View {
    let role: Role
    let step: Int
    let index: Int
    let hopAt: Date
    let still: Bool
    let worried: Bool
    /// La dernière place connue reste la sienne pendant qu'elle descend
    @State private var x: CGFloat = 0
    @State private var up = false

    var body: some View {
        TimelineView(.animation(paused: still)) { ctx in
            let phase = still ? 0 : 2 * .pi * (loop(ctx.date) * 3 + Double(index) * 0.33)
            // Le saut de chacun part un peu après celui du voisin
            let hop = ctx.date.timeIntervalSince(hopAt) / 0.62
            let jump = hop < 0 || hop > 1 ? 0 : min(1, max(0, (hop - Double(index) * 0.12) / 0.7))
            Mascot(mode: role.mode, size: 104, worried: worried)
                .scaleEffect(x: 1, y: still ? 1 : 1 + sin(phase * 2) * 0.012, anchor: .bottom)
                .rotationEffect(.degrees(still ? 0 : sin(phase) * 1.6), anchor: .bottom)
                .offset(y: 2 - sin(jump * .pi) * 20)
        }
        .frame(width: 104, height: 104)
        .offset(x: x, y: up ? 0 : 106)
        .onAppear { place(step) }
        .onChange(of: step) { _, s in place(s) }
    }

    private func place(_ step: Int) {
        guard let to = role.places[min(max(0, step), role.places.count - 1)] else {
            withAnimation(still ? nil : .easeInOut(duration: 0.22)) { up = false }
            return
        }
        if up { withAnimation(still ? nil : .easeInOut(duration: 0.42)) { x = to } } else { x = to }
        withAnimation(still ? nil : .spring(response: 0.42, dampingFraction: 0.55).delay(0.12 + Double(index) * 0.09)) { up = true }
    }
}

/// Bulle et pointe d'un seul tracé : le contour en fait le tour, sans trait entre les deux.
private struct BubbleShape: Shape {
    static let tail = CGSize(width: 22, height: 10)

    func path(in rect: CGRect) -> Path {
        // Trait de 3 pt entièrement dans le cadre
        let b = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - Self.tail.height).insetBy(dx: 1.5, dy: 1.5)
        let r = min(16, b.height / 2), w = Self.tail.width / 2
        var p = Path()
        p.move(to: CGPoint(x: b.midX - w, y: b.maxY))
        p.addLine(to: CGPoint(x: b.midX, y: b.maxY + Self.tail.height))
        p.addLine(to: CGPoint(x: b.midX + w, y: b.maxY))
        p.addArc(tangent1End: CGPoint(x: b.maxX, y: b.maxY), tangent2End: CGPoint(x: b.maxX, y: b.minY), radius: r)
        p.addArc(tangent1End: CGPoint(x: b.maxX, y: b.minY), tangent2End: CGPoint(x: b.minX, y: b.minY), radius: r)
        p.addArc(tangent1End: CGPoint(x: b.minX, y: b.minY), tangent2End: CGPoint(x: b.minX, y: b.maxY), radius: r)
        p.addArc(tangent1End: CGPoint(x: b.minX, y: b.maxY), tangent2End: CGPoint(x: b.midX - w, y: b.maxY), radius: r)
        p.closeSubpath()
        return p
    }
}

private struct Bubble: View {
    let title: String

    var body: some View {
        Text(title)
            .font(lf(21, 700)).foregroundStyle(ink)
            .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.7)
            .padding(.horizontal, 18).padding(.vertical, 10)
            .padding(.bottom, BubbleShape.tail.height)
            .background {
                BubbleShape().fill(.white)
                BubbleShape().stroke(ink, style: StrokeStyle(lineWidth: 3, lineJoin: .round))
            }
            .accessibilityAddTraits(.isHeader)
    }
}

/// Confettis : ils flottent sur place, et tombent à la dernière étape. Places fixes, loin du centre.
private struct Confetti: View {
    let falling: Bool
    let still: Bool

    /// Hasard fixe entre 0 et 1, le même à chaque dessin
    private func scatter(_ i: Int, _ seed: Double) -> Double {
        let v = sin(Double(i + 1) * seed) * 43758.5453
        return v - floor(v)
    }

    var body: some View {
        TimelineView(.animation(paused: still)) { ctx in
            let t = still ? 0 : loop(ctx.date)
            Canvas { g, size in
                for i in 0..<24 {
                    let near = scatter(i, 12.99) * 0.28 + 0.02
                    let x = (i % 2 == 0 ? near : 1 - near) * size.width
                    // Une bande de hauteur par confetti de chaque côté, décalée : réparti sans former de lignes
                    let base = (Double(i / 2 * 5 % 12) + scatter(i, 78.23) * 0.8) / 12
                    // Chute : un nombre entier de tours par boucle, pour ne pas sauter à la reprise
                    let fall = falling && !still
                    let y = fall
                        ? (base + t * Double(2 + i % 2)).truncatingRemainder(dividingBy: 1) * size.height
                        : base * size.height + sin(2 * .pi * (t + base)) * 5
                    var c = g
                    c.translateBy(x: x, y: y)
                    c.rotate(by: .degrees(Double(i * 47) + (fall ? t * 720 : sin(2 * .pi * (t + base)) * 14)))
                    let shape = i % 5 == 0
                        ? Path(ellipseIn: CGRect(x: -3.85, y: -3.85, width: 7.7, height: 7.7))
                        : Path(roundedRect: CGRect(x: -3.5, y: -6.3, width: 7, height: 12.6), cornerRadius: 2)
                    c.fill(shape, with: .color(confettiColors[i % 4]))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: Accessoires

/// Place de chaque étoile autour du tram : écart au milieu, hauteur au-dessus du quai, rayon
private let starSlots: [(x: CGFloat, y: CGFloat, r: CGFloat)] = [
    (76, 66, 19), (-76, 66, 19), (118, 38, 15), (-118, 38, 15), (122, 88, 12), (-122, 88, 12),
]

/// Accessoires posés sur le quai, au trait épais des autocollants.
private struct Props: View {
    let prop: SetupProp
    let still: Bool
    /// Dernières valeurs connues : l'accessoire garde son dessin pendant qu'il disparaît
    @State private var lang = "fr"
    @State private var granted = false
    @State private var bump: CGFloat = 1

    var body: some View {
        let flags = if case .flags = prop { true } else { false }
        let pin = if case .pin = prop { true } else { false }
        let stars = if case .stars(let n) = prop { n } else { -1 }
        let spring: Animation? = still ? nil : .spring(response: 0.42, dampingFraction: 0.55)
        ZStack(alignment: .bottom) {
            ForEach([-1.0, 1.0], id: \.self) { side in
                Flag(lang: lang, side: side, still: still, bump: bump)
                    .scaleEffect(x: 1, y: flags ? 1 : 0.001, anchor: .bottom)
                    .opacity(flags ? 1 : 0)
                    .offset(x: side * 148, y: -10)
            }
            star(0, shown: stars == 0, filled: false)
            ForEach(starSlots.indices, id: \.self) { i in star(i, shown: i < stars, filled: true) }
            Pin(granted: granted, still: still)
                .scaleEffect(pin ? bump : 0.001, anchor: UnitPoint(x: 0.5, y: 70.0 / 80))
                .opacity(pin ? 1 : 0)
                .offset(x: 84, y: -24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(spring, value: prop)
        .accessibilityHidden(true)
        .onAppear { read(prop) }
        .onChange(of: prop) { _, p in
            let before = (lang, granted)
            read(p)
            // Le repère rebondit quand l'autorisation est accordée, les drapeaux quand la langue change
            guard !still, before != (lang, granted) else { return }
            bump = 0.6
            withAnimation(.spring(response: 0.42, dampingFraction: 0.5)) { bump = 1 }
        }
    }

    private func read(_ p: SetupProp) {
        if case .flags(let l) = p { lang = l }
        if case .pin(let g) = p { granted = g }
    }

    private func star(_ i: Int, shown: Bool, filled: Bool) -> some View {
        let s = starSlots[i]
        return Star(radius: s.r, index: i, filled: filled, still: still)
            .scaleEffect(shown ? 1 : 0.001)
            .opacity(shown ? 1 : 0)
            // Centre de l'étoile à la hauteur voulue au-dessus du quai (10 pt)
            .offset(x: s.x, y: -10 - s.y + (s.r + 10))
    }
}

private struct Star: View {
    let radius: CGFloat
    let index: Int
    let filled: Bool
    let still: Bool

    var body: some View {
        TimelineView(.animation(paused: still)) { ctx in
            let phase = still ? 0 : 2 * .pi * (loop(ctx.date) * 2 + Double(index) * 0.27)
            Canvas { g, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                var p = Path()
                p.addLines((0..<10).map { k in
                    let r = k % 2 == 0 ? radius : radius * 0.5, a = Double(k) * .pi / 5 - .pi / 2
                    return CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
                })
                p.closeSubpath()
                if filled { g.stroke(p, with: .color(.white), style: StrokeStyle(lineWidth: 9, lineJoin: .round)) }
                g.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: 5, lineJoin: .round))
                g.fill(p, with: .color(filled ? stickerYellow : Color(hex: 0xD9CCFF)))
            }
            .rotationEffect(.degrees(sin(phase) * 8))
            .offset(y: sin(phase) * 3)
        }
        .frame(width: radius * 2 + 20, height: radius * 2 + 20)
    }
}

/// Repère de position ; sa pointe est à 10 pt du bas du cadre
private struct Pin: View {
    let granted: Bool
    let still: Bool

    var body: some View {
        TimelineView(.animation(paused: still)) { ctx in
            Canvas { g, _ in
                let r = 20.0, tip = CGPoint(x: 35, y: 70), c = CGPoint(x: 35, y: 70 - 35)
                var p = Path()
                p.move(to: tip)
                p.addCurve(to: CGPoint(x: c.x - r, y: c.y), control1: CGPoint(x: tip.x - r * 0.35, y: tip.y - r * 0.6), control2: CGPoint(x: c.x - r, y: c.y + r * 0.75))
                p.addArc(center: c, radius: r, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
                p.addCurve(to: tip, control1: CGPoint(x: c.x + r, y: c.y + r * 0.75), control2: CGPoint(x: tip.x + r * 0.35, y: tip.y - r * 0.6))
                p.closeSubpath()
                g.stroke(p, with: .color(.white), style: StrokeStyle(lineWidth: 10, lineJoin: .round))
                g.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: 6, lineJoin: .round))
                g.fill(p, with: .color(granted ? Color(hex: 0x2FB573) : stickerYellow))
                var mark = Path()
                if granted {
                    mark.addLines([CGPoint(x: c.x - r * 0.42, y: c.y + r * 0.02), CGPoint(x: c.x - r * 0.1, y: c.y + r * 0.34), CGPoint(x: c.x + r * 0.45, y: c.y - r * 0.3)])
                } else {
                    mark.addLines([CGPoint(x: c.x, y: c.y - r * 0.48), CGPoint(x: c.x, y: c.y + r * 0.12)])
                    g.fill(Path(ellipseIn: CGRect(x: c.x - 2.6, y: c.y + r * 0.52 - 2.6, width: 5.2, height: 5.2)), with: .color(ink))
                }
                g.stroke(mark, with: .color(granted ? .white : ink), style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
            }
            .offset(y: still ? 0 : sin(2 * .pi * loop(ctx.date) * 3) * 3)
        }
        .frame(width: 70, height: 80)
    }
}

/// Drapeau au bout d'une hampe plantée sur le quai, tourné vers les mascottes ; il ondule par tranches.
private struct Flag: View, Animatable {
    let lang: String
    let side: Double
    let still: Bool
    var bump: CGFloat

    var animatableData: CGFloat {
        get { bump }
        set { bump = newValue }
    }

    var body: some View {
        TimelineView(.animation(paused: still)) { ctx in
            let wave = still ? 0 : loop(ctx.date)
            Canvas { g, size in
                let foot = CGPoint(x: size.width / 2, y: size.height), top = CGPoint(x: foot.x, y: foot.y - 112)
                var pole = Path()
                pole.addLines([foot, top])
                g.stroke(pole, with: .color(ink), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                let w = 40 * bump, slices = 32, edge = 2.0
                let area = CGRect(x: side > 0 ? top.x - w : top.x, y: top.y + 1, width: w, height: 27)
                for k in 0..<slices {
                    let x0 = area.minX + w * Double(k) / Double(slices), x1 = area.minX + w * Double(k + 1) / Double(slices)
                    // La hampe tient le tissu : l'ondulation grandit en s'en éloignant
                    let f = (Double(k) + 0.5) / Double(slices), far = side > 0 ? 1 - f : f
                    let left = k == 0 ? x0 - edge : x0, right = k == slices - 1 ? x1 + edge : x1 + 1.2
                    var c = g
                    c.translateBy(x: 0, y: sin(2 * .pi * (far * 0.9 - wave * 5)) * far * 3)
                    c.clip(to: Path(CGRect(x: left, y: area.minY - edge, width: max(0, right - left), height: area.height + 2 * edge)))
                    c.fill(Path(area.insetBy(dx: -edge, dy: -edge)), with: .color(ink))
                    cloth(c, area)
                }
                let knob = Path(ellipseIn: CGRect(x: top.x - 4, y: top.y - 4, width: 8, height: 8))
                g.fill(knob, with: .color(stickerYellow))
                g.stroke(knob, with: .color(ink), lineWidth: 2)
            }
        }
        .frame(width: 100, height: 124)
    }

    private func cloth(_ g: GraphicsContext, _ r: CGRect) {
        func bands(_ colors: [UInt32], vertical: Bool = false) {
            for (i, c) in colors.enumerated() {
                let w = r.width / 3, h = r.height / 3
                let band = vertical
                    ? CGRect(x: r.minX + Double(i) * w, y: r.minY, width: w + (i < 2 ? 0.5 : 0), height: r.height)
                    : CGRect(x: r.minX, y: r.minY + Double(i) * h, width: r.width, height: h + (i < 2 ? 0.5 : 0))
                g.fill(Path(band), with: .color(Color(hex: c)))
            }
        }
        switch lang {
        case "nl": bands([0xAE1C28, 0xFFFFFF, 0x21468B])
        case "de": bands([0x000000, 0xDD0000, 0xFFCE00])
        case "en":
            var g = g
            g.clip(to: Path(r))
            let red = Color(hex: 0xC8102E)
            g.fill(Path(r), with: .color(Color(hex: 0x012169)))
            var cross = Path()
            cross.move(to: CGPoint(x: r.minX, y: r.minY)); cross.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            cross.move(to: CGPoint(x: r.maxX, y: r.minY)); cross.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            g.stroke(cross, with: .color(.white), lineWidth: r.height * 0.2)
            g.stroke(cross, with: .color(red), lineWidth: r.height * 0.08)
            for (c, t) in [(Color.white, 0.34), (red, 0.2)] {
                let s = r.height * t
                g.fill(Path(CGRect(x: r.minX, y: r.midY - s / 2, width: r.width, height: s)), with: .color(c))
                g.fill(Path(CGRect(x: r.midX - s / 2, y: r.minY, width: s, height: r.height)), with: .color(c))
            }
        default: bands([0x0055A4, 0xFFFFFF, 0xEF4135], vertical: true)
        }
    }
}
