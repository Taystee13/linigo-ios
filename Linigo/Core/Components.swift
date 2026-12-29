import SwiftUI

/// Badge de ligne aux couleurs de la ligne (transport.tsx).
struct LineBadge: View {
    let line: LineInfo
    var small = false

    var body: some View {
        Text(line.shortName)
            .font(lf(small ? 16 : 18, 700))
            .monospacedDigit()
            .lineLimit(1)
            .foregroundStyle(Color(api: line.textColor, fallback: C.text))
            .padding(.horizontal, 8)
            .frame(minWidth: small ? 48 : 56, minHeight: small ? 28 : 32)
            .background(Color(api: line.color, fallback: C.surface2), in: shapeSm)
    }
}

struct ModeIcon: View {
    let mode: String?
    var size: CGFloat = 20
    var tint: Color = C.text2

    var body: some View {
        LucideIcon(name: Lucide.mode(mode), size: size, tint: tint)
            .accessibilityElement()
            .accessibilityLabel(t("modes.\(mode ?? Mode.bus)"))
    }
}

/// Pictogramme « temps réel » : deux ondes, l'extérieure pulse doucement (icons/live.tsx).
struct LiveIcon: View {
    var size: CGFloat = 14
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Canvas { ctx, sz in
            let s = sz.width / 24
            let k = 0.5523
            var inner = Path()
            inner.move(to: CGPoint(x: 4 * s, y: 12.5 * s))
            inner.addCurve(
                to: CGPoint(x: 11.5 * s, y: 20 * s),
                control1: CGPoint(x: (4 + 7.5 * k) * s, y: 12.5 * s),
                control2: CGPoint(x: 11.5 * s, y: (20 - 7.5 * k) * s)
            )
            var outer = Path()
            outer.move(to: CGPoint(x: 4 * s, y: 4 * s))
            outer.addCurve(
                to: CGPoint(x: 20 * s, y: 20 * s),
                control1: CGPoint(x: (4 + 16 * k) * s, y: 4 * s),
                control2: CGPoint(x: 20 * s, y: (20 - 16 * k) * s)
            )
            let style = StrokeStyle(lineWidth: 3.2 * s, lineCap: .round)
            ctx.stroke(inner, with: .color(C.violet), style: style)
            ctx.stroke(outer, with: .color(C.violet.opacity(on ? 0.7 : 0.2)), style: style)
        }
        .frame(width: size, height: size)
        .onAppear {
            // Réduire les animations : ondes fixes
            guard !reduceMotion else { on = true; return }
            withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: true)) { on = true }
        }
        .accessibilityLabel(t("departures.liveTime"))
    }
}

/// Petit véhicule vu de côté qui entre à quai, en boucle (arriving-vehicle.tsx, même dessin qu'Android) :
/// 0–35 % il entre par la gauche, 35–80 % il est à quai, 80–100 % il s'efface.
struct ArrivingVehicle: View {
    let mode: String?
    var size: CGFloat = 28
    /// Plusieurs modes : un par passage (train, tram, bus, métro…), comme à la fin de l'assistant d'Android
    var modes: [String] = []

    private static let side: [String: [String]] = [
        Mode.bus: ["M 2 4.5 C 2 3.167 2.667 2.5 4 2.5 L 35 2.5 C 36.667 2.5 37.667 3.333 38 5 L 38.5 12.5 L 2 12.5 Z", "M 5 5.5 L 12 5.5 M 15 5.5 L 22 5.5 M 25 5.5 L 31 5.5", "M 33.5 5 L 33.5 12.5"],
        Mode.tram: ["M 18 2.5 L 20 0.8 L 22 2.5", "M 2 3.5 L 34 3.5 C 36.667 3.5 38.167 5 38.5 8 L 38.5 12.5 L 2 12.5 Z", "M 5 6.5 L 10 6.5 M 13 6.5 L 18 6.5 M 22 6.5 L 27 6.5 M 30 6.5 L 34 6.5"],
        Mode.metro: ["M 2 3.5 L 34 3.5 C 36.667 3.5 38.167 5 38.5 8 L 38.5 12.5 L 2 12.5 Z", "M 5 6.5 L 10 6.5 M 13 6.5 L 18 6.5 M 22 6.5 L 27 6.5 M 30 6.5 L 34 6.5"],
        Mode.train: ["M 2 3 L 30 3 C 34.667 3 37.5 5.333 38.5 10 L 38.5 12.5 L 2 12.5 Z", "M 5 6.5 L 11 6.5 M 14 6.5 L 20 6.5 M 23 6.5 L 28 6.5", "M 31 4.5 L 35 8.5"],
    ]
    private static let wheels: [String: [(CGFloat, CGFloat, CGFloat)]] = [
        Mode.bus: [(9, 14, 2), (31, 14, 2)],
        Mode.tram: [(8, 14.2, 1.7), (32, 14.2, 1.7)],
        Mode.metro: [(8, 14.2, 1.7), (32, 14.2, 1.7)],
        Mode.train: [(7, 14.4, 1.6), (11, 14.4, 1.6), (29, 14.4, 1.6), (33, 14.4, 1.6)],
    ]

    var body: some View {
        let width = size * 1.6
        let height = width * 18 / 40
        let reduce = UIAccessibility.isReduceMotionEnabled
        TimelineView(.animation(paused: reduce)) { ctx in
            let time = ctx.date.timeIntervalSinceReferenceDate
            let p = reduce ? 0.5 : time.truncatingRemainder(dividingBy: 2.6) / 2.6
            // Le mode change pendant que le véhicule est effacé (fin de passage)
            let wanted = modes.isEmpty ? (mode ?? Mode.bus) : modes[Int(time / 2.6) % modes.count]
            let m = Self.side[wanted] != nil ? wanted : Mode.bus
            let shift = p < 0.35 ? -1.2 * (1 - easeOut(p / 0.35)) : 0
            let alpha = p < 0.35 ? p / 0.35 : p < 0.8 ? 1 : 1 - (p - 0.8) / 0.2
            Canvas { g, sz in
                let s = sz.width / 40
                g.translateBy(x: CGFloat(shift) * sz.width, y: 0)
                g.opacity = alpha
                let t = CGAffineTransform(scaleX: s, y: s)
                for d in Self.side[m] ?? [] {
                    g.stroke(svgPath([d]).applying(t), with: .color(C.violet), style: StrokeStyle(lineWidth: 1.6 * s, lineCap: .round, lineJoin: .round))
                }
                for (x, y, r) in Self.wheels[m] ?? [] {
                    g.fill(Path(ellipseIn: CGRect(x: (x - r) * s, y: (y - r) * s, width: 2 * r * s, height: 2 * r * s)), with: .color(C.violet))
                }
            }
            .frame(width: width, height: height)
        }
        .frame(width: width + 4, height: height + 4, alignment: .topLeading)
        .overlay(alignment: .bottom) { Rectangle().fill(C.violet.opacity(0.4)).frame(height: 2) }
        .clipped()
        .accessibilityLabel(t("departures.atPlatform"))
    }

    private func easeOut(_ t: Double) -> Double { 1 - pow(1 - t, 3) }
}

/// Champ de saisie du site (.field) : fond de page, cadre 2 pt, violet et halo au focus.
struct LinigoField: View {
    @Binding var text: String
    let placeholder: String
    var leading: String? = "search"
    var focused: FocusState<Bool>.Binding? = nil
    var onSubmit: () -> Void = {}
    var trailing: AnyView? = nil
    /// Prise ou perte du focus (champ en cours de saisie)
    var onFocus: ((Bool) -> Void)? = nil
    @FocusState private var ownFocus: Bool

    var body: some View {
        let isFocused = focused?.wrappedValue ?? ownFocus
        HStack(spacing: 10) {
            if let leading {
                LucideIcon(name: leading, size: 21, tint: isFocused ? C.violet : C.text2)
            }
            field
            if let trailing { trailing }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 52)
        .background(C.bg, in: shapeSm)
        .overlay(shapeSm.strokeBorder(isFocused ? C.violet : C.line, lineWidth: 2))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(C.violet.opacity(isFocused ? 0.22 : 0), lineWidth: 4).padding(-2))
    }

    @ViewBuilder private var field: some View {
        let tf = TextField("", text: $text, prompt: Text(placeholder).foregroundColor(C.text2))
            .font(lf(17))
            .foregroundStyle(C.text)
            .tint(C.violet)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .submitLabel(.search)
            .onSubmit(onSubmit)
        if let focused {
            tf.focused(focused)
        } else {
            tf.focused($ownFocus).onChange(of: ownFocus) { _, f in onFocus?(f) }
        }
    }
}

/// Ferme le clavier
func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

/// Contrôle segmenté (Partir / Arriver).
struct Segmented: View {
    let options: [String]
    let selected: Int
    let onSelect: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { i in
                let on = i == selected
                Button { onSelect(i) } label: {
                    Text(options[i])
                        .font(lf(15, on ? 700 : 500))
                        .foregroundStyle(on ? C.text : C.text2)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(on ? C.surface : .clear, in: shapeXs)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(C.surface2, in: shapeSm)
    }
}

/// Bouton principal jaune.
struct PrimaryButton: View {
    let title: String
    var icon: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { LucideIcon(name: icon, size: 20, tint: C.onYellow) }
                Text(title).font(lf(16, 700))
            }
            .foregroundStyle(C.onYellow)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(C.yellow, in: shapeSm)
        }
        .buttonStyle(.plain)
    }
}

/// Bouton secondaire encadré.
struct OutlineButton: View {
    let title: String
    var icon: String? = nil
    var fill = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { LucideIcon(name: icon, size: 18, tint: C.text) }
                Text(title).font(lf(15, 600))
            }
            .foregroundStyle(C.text)
            .padding(.horizontal, 14)
            .frame(maxWidth: fill ? .infinity : nil, minHeight: 44)
            .card(shape: shapeSm)
        }
        .buttonStyle(.plain)
    }
}

/// Bouton-icône (cible tactile de 44 pt).
struct IconButton: View {
    let symbol: String
    let label: String
    var tint: Color = C.text
    var size: CGFloat = 20
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            LucideIcon(name: symbol, size: size + 2, tint: tint)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Bouton retour rond en verre (iOS 26), posé dans l'en-tête de la page à côté du titre ;
/// avant iOS 26 : rond plein avec filet, aux couleurs de la charte
struct GlassBackButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            LucideIcon(name: "chevronLeft", size: 22, tint: C.text)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassSurface(radius: 22, interactive: true)
        .accessibilityLabel(t("train.back"))
    }
}

/// Message d'état centré (chargement, vide, erreur).
struct StateMessage: View {
    let text: String
    var color: Color = C.text2

    var body: some View {
        Text(text)
            .font(T.body)
            .foregroundStyle(color)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(24)
    }
}

/// Attribution des sources (licence CC BY 4.0) sous chaque tableau.
struct Attribution: View {
    let lines: [String]

    var body: some View {
        let unique = lines.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if !unique.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(unique, id: \.self) { l in
                    Text(l).font(T.tiny).foregroundStyle(C.text2).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }
}

/// Logo linigo centré, en tête des onglets.
struct LogoHeader: View {
    /// Bouton des réglages à droite (onglets)
    var settings = false
    /// Retour à gauche (page ouverte par-dessus un onglet)
    var back: (() -> Void)? = nil

    var body: some View {
        Image("LinigoLogo")
            .resizable()
            .scaledToFit()
            .frame(height: 44)
            .frame(maxWidth: .infinity)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .accessibilityLabel("linigo")
            .overlay(alignment: .trailing) {
                if settings {
                    IconButton(symbol: "settings", label: t("app.nav.settings"), tint: C.text2) { Router.shared.push(.settings) }
                        .padding(.trailing, 6)
                }
            }
            .overlay(alignment: .leading) {
                if let back { GlassBackButton(action: back).padding(.leading, 12) }
            }
    }
}

/// Panneau principal d'un écran, comme en gare (arrêt, recherche, itinéraires) : carte bordée, trait jaune qui
/// suit l'arrondi du haut
struct YellowPanel<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(C.yellow).frame(height: 4)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .padding(.horizontal, 12)
        .padding(.top, 4)
    }
}

/// Trait jaune sous le titre d'une page (site : h-1 w-16)
struct TitleBar: View {
    var body: some View { Rectangle().fill(C.yellow).frame(width: 64, height: 4) }
}

/// Chargement des départs : lignes grises qui pulsent.
struct DepartureSkeleton: View {
    var rows = 6
    @State private var dim = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<rows, id: \.self) { i in
                HStack(spacing: 10) {
                    shapeXs.fill(C.surface2).frame(width: 22, height: 22)
                    shapeXs.fill(C.surface2).frame(width: 52, height: 30)
                    VStack(alignment: .leading, spacing: 6) {
                        shapeXs.fill(C.surface2).frame(width: 170, height: 14)
                        shapeXs.fill(C.surface2).frame(width: 90, height: 11)
                    }
                    Spacer()
                    shapeXs.fill(C.surface2).frame(width: 34, height: 26)
                }
                .padding(12)
                .background(i % 2 == 0 ? C.surface2.opacity(0.3) : .clear, in: shapeMd)
            }
        }
        .opacity(dim ? 0.5 : 1)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever()) { dim = true }
        }
        .accessibilityElement()
        .accessibilityLabel(t("map.loading"))
    }
}

/* ── Réseaux ─────────────────────────────────────────────────────────────── */

func operatorLabel(_ op: String) -> String {
    switch op {
    case "tec": return "LETEC"
    case "sncb": return "SNCB"
    case "stib": return "STIB"
    case "delijn": return "De Lijn"
    default: return OPERATORS[op]?.name ?? op
    }
}

/// Logos officiels (blancs) des réseaux et leur couleur de fond, donnée par le propriétaire.
let BRAND_LOGOS: [String: (String, UInt32)] = [
    "tec": ("LogoTec", 0xFFCD00),
    "sncb": ("LogoSncb", 0x0156B5),
    "delijn": ("LogoDelijn", 0xF7D100),
    "stib": ("LogoStib", 0xEF3E42),
]

/// Rapport largeur / hauteur des logos découpés
private let LOGO_RATIO: [String: CGFloat] = ["tec": 600.0 / 145, "sncb": 600.0 / 392, "stib": 438.0 / 600, "delijn": 600.0 / 575]

/// Logo officiel d'un réseau, blanc sur sa couleur. Même surface de dessin pour tous : un logo allongé (LETEC)
/// est moins haut, un logo rond (SNCB) plus haut, pour que chacun pèse autant que les autres.
struct BrandLogo: View {
    let op: String
    var scale: CGFloat = 1
    var grayed = false
    var fill = false

    var body: some View {
        if let entry = BRAND_LOGOS[op] {
            let asset = entry.0, color = entry.1
            let ratio = LOGO_RATIO[op] ?? 1
            let area: CGFloat = (op == "stib" ? 1300 : 900) * scale * scale
            let size: CGSize = {
                var h = sqrt(area / ratio)
                var w = h * ratio
                let maxW = 66 * scale, maxH = (op == "stib" ? 31 : 24) * scale
                if w > maxW { w = maxW; h = w / ratio }
                if h > maxH { h = maxH; w = h * ratio }
                return CGSize(width: w, height: h)
            }()
            Image(asset)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: size.width, height: size.height)
                .foregroundStyle(grayed ? C.text2.opacity(0.55) : .white)
                .frame(maxWidth: fill ? .infinity : nil)
                .frame(width: fill ? nil : 80 * scale, height: 34 * scale)
                .background(grayed ? C.surface2 : Color(hex: color), in: shapeSm)
                .animation(.easeOut(duration: 0.2), value: grayed)
                .accessibilityLabel(operatorLabel(op))
        }
    }
}

/// Marque de l'opérateur : logo officiel, sinon pastille à sa couleur avec son nom.
struct OperatorMark: View {
    let op: String
    var small = false

    var body: some View {
        if BRAND_LOGOS[op] != nil {
            BrandLogo(op: op, scale: small ? 0.75 : 1)
        } else if let o = OPERATORS[op] {
            Text(operatorLabel(op))
                .font(lf(small ? 12 : 14, 900))
                .foregroundStyle(Color(hex: o.textColor))
                .padding(.horizontal, small ? 6 : 8)
                .padding(.vertical, small ? 1 : 3)
                .background(Color(hex: o.color), in: shapeXs)
        }
    }
}

/// Filtre par réseau : pastilles de même largeur sur toute la largeur. Chaque logo touché s'ajoute au
/// filtre ou s'en retire ; tous choisis = plus de filtre.
struct NetworkTabs: View {
    let nets: [String]
    let selected: Set<String>
    let onSelect: (Set<String>) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(nets, id: \.self) { op in
                let on = selected.contains(op)
                Button {
                    var next = selected
                    if on { next.remove(op) } else { next.insert(op) }
                    onSelect(next.count < nets.count ? next : [])
                } label: {
                    BrandLogo(op: op, grayed: !selected.isEmpty && !on, fill: true)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t("app.home.filterBy", ["operator": operatorLabel(op)]))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.top, 8)
    }
}

/* ── Perturbations ───────────────────────────────────────────────────────── */

/// Pictogramme d'une perturbation, le même sur le site, iOS et Android : travaux (chantier), interruption
/// ou grève (octogone), avertissement (triangle), simple information (i). Couleur selon la gravité.
func alertIcon(_ a: TrafficAlert) -> (name: String, tint: Color) {
    let tint = a.severity == "severe" ? C.cancel : a.severity == "warning" ? C.late : C.text2
    if isWorks(a) { return ("construction", tint) }
    switch a.severity {
    case "severe": return ("octagonAlert", tint)
    case "warning": return ("triangleAlert", tint)
    default: return ("info", tint)
    }
}

/// Encart d'une perturbation : teinté de rouge, sauf simple information (stop-alerts.tsx)
func alertFill(_ list: [TrafficAlert]) -> Color { list.allSatisfy { $0.severity == "info" } ? C.surface : C.cancel.opacity(0.1) }
func alertEdge(_ list: [TrafficAlert]) -> Color { list.allSatisfy { $0.severity == "info" } ? C.line : C.cancel.opacity(0.6) }

/// Travaux : reconnus au texte, comme sur le site
func isWorks(_ a: TrafficAlert) -> Bool {
    "\(a.title) \(a.description)".range(of: "travaux|werken|arbeiten|works", options: [.regularExpression, .caseInsensitive]) != nil
}

/// Un seul encart : la perturbation la plus importante, les autres en dessous quand on le déplie.
struct AlertsGroup: View {
    let alerts: [TrafficAlert]
    /// Page d'un trajet : replié, seulement le titre sur une ligne (+N) ; un toucher déplie tout
    var compact = false
    @State private var open = false

    var body: some View {
        let sorted = alerts.sorted { rank($0) < rank($1) }
        if let first = sorted.first, compact && !open {
            Button { withAnimation(.easeOut(duration: 0.2)) { open = true } } label: {
                HStack(spacing: 10) {
                    let icon = alertIcon(first)
                    LucideIcon(name: icon.name, size: 18, tint: icon.tint)
                    Text(first.title).font(lf(15, 600)).foregroundStyle(C.text).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if sorted.count > 1 {
                        Text(verbatim: "+\(sorted.count - 1)").font(lf(13, 700)).foregroundStyle(C.text2)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(C.surface2, in: shapeXs)
                    }
                    LucideIcon(name: "chevronDown", size: 18, tint: C.text2)
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(alertFill(sorted), border: alertEdge(sorted))
            .padding(.horizontal, 12)
            .accessibilityHint(sorted.count > 1 ? t("alerts.showMore", ["count": sorted.count - 1]) : "")
        } else if let first = sorted.first {
            VStack(alignment: .leading, spacing: 8) {
                Button { withAnimation(.easeOut(duration: 0.2)) { open.toggle() } } label: {
                    HStack(alignment: .top, spacing: 10) {
                        let icon = alertIcon(first)
                        LucideIcon(name: icon.name, size: 22, tint: icon.tint)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(first.title).font(lf(16, 600)).foregroundStyle(C.text).multilineTextAlignment(.leading)
                            if !first.description.isEmpty {
                                Text(first.description).font(T.small).foregroundStyle(C.text2)
                                    .lineLimit(open ? nil : 3).multilineTextAlignment(.leading)
                            }
                            if sorted.count > 1 && !open {
                                Text(t("alerts.showMore", ["count": sorted.count - 1])).font(lf(14, 600)).foregroundStyle(C.violet)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if open {
                    ForEach(sorted.dropFirst(), id: \.id) { a in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(a.title).font(lf(16, 600)).foregroundStyle(C.text)
                            if !a.description.isEmpty { Text(a.description).font(T.small).foregroundStyle(C.text2) }
                        }
                        .padding(.leading, 28)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(alertFill(sorted), border: alertEdge(sorted))
            .padding(.horizontal, 12)
        }
    }

    private func rank(_ a: TrafficAlert) -> Int {
        switch a.severity {
        case "severe": return 0
        case "warning": return 1
        default: return 2
        }
    }
}

/* ── Horloge des écrans ───────────────────────────────────────────────────── */

extension View {
    /// Horloge de l'écran (comptes à rebours, véhicule) : `tick` toutes les `seconds`, seulement tant que l'écran
    /// est affiché. La tâche s'arrête d'elle-même quand il disparaît (autre onglet, page ouverte par-dessus) et
    /// repart avec l'heure juste à son retour : pas de redessins inutiles en arrière-plan.
    func ticking(every seconds: Double, _ tick: @escaping (Date) -> Void) -> some View {
        task {
            await MainActor.run { tick(Date()) }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                if Task.isCancelled { return }
                await MainActor.run { tick(Date()) }
            }
        }
    }
}
