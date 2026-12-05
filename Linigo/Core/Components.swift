import SwiftUI

/// Pictogramme SF Symbols d'un mode de transport
func modeSymbol(_ mode: String?) -> String {
    switch mode {
    case Mode.tram: return "tram.fill"
    case Mode.metro: return "lightrail.fill"
    case Mode.train: return "train.side.front.car"
    default: return "bus.fill"
    }
}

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
            .background(Color(api: line.color, fallback: C.surface2), in: square2)
    }
}

struct ModeIcon: View {
    let mode: String?
    var size: CGFloat = 20
    var tint: Color = C.text2

    var body: some View {
        Image(systemName: modeSymbol(mode))
            .font(.system(size: size * 0.85, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size + 2, height: size + 2)
            .accessibilityLabel(t("modes.\(mode ?? Mode.bus)"))
    }
}

/// Pictogramme « temps réel » : deux ondes, l'extérieure pulse doucement (icons/live.tsx).
struct LiveIcon: View {
    var size: CGFloat = 14
    @State private var on = false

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
            withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: true)) { on = true }
        }
        .accessibilityLabel(t("departures.liveTime"))
    }
}

/// Véhicule qui entre à quai, en boucle (arriving-vehicle.tsx), simplifié : pictogramme du mode qui glisse.
struct ArrivingVehicle: View {
    let mode: String?
    var size: CGFloat = 26
    @State private var phase = false

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Image(systemName: modeSymbol(mode))
                .font(.system(size: size * 0.8, weight: .semibold))
                .foregroundStyle(C.violet)
                .offset(x: phase ? 0 : -size)
                .opacity(phase ? 1 : 0)
                .frame(width: size * 1.5, height: size, alignment: .center)
            Rectangle().fill(C.violet.opacity(0.4)).frame(width: size * 1.5, height: 2)
        }
        .frame(width: size * 1.5, height: size + 2)
        .clipped()
        .onAppear {
            withAnimation(.easeOut(duration: 1.2).repeatForever(autoreverses: false)) { phase = true }
        }
        .accessibilityLabel(t("departures.atPlatform"))
    }
}

/// Champ de saisie du site (.field) : cadre 1 pt, violet au focus.
struct LinigoField: View {
    @Binding var text: String
    let placeholder: String
    var leading: String? = "magnifyingglass"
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
                Image(systemName: leading).font(.system(size: 17)).foregroundStyle(isFocused ? C.violet : C.text2)
            }
            field
            if let trailing { trailing }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 52)
        .background(C.surface, in: square2)
        .overlay(square2.stroke(isFocused ? C.violet : C.line, lineWidth: 1))
        .overlay(square2.stroke(C.violet.opacity(isFocused ? 0.22 : 0), lineWidth: 4).padding(-2))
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

/// Contrôle segmenté (Partir / Arriver, Trajet / Ligne).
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
                        .background(on ? C.surface : .clear, in: square2)
                        .overlay(square2.stroke(on ? C.line : .clear, lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(C.surface2, in: square2)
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
                if let icon { Image(systemName: icon).font(.system(size: 17, weight: .semibold)) }
                Text(title).font(lf(16, 700))
            }
            .foregroundStyle(C.onYellow)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(C.yellow, in: square2)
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
                if let icon { Image(systemName: icon).font(.system(size: 15, weight: .semibold)) }
                Text(title).font(lf(15, 600))
            }
            .foregroundStyle(C.text)
            .padding(.horizontal, 14)
            .frame(maxWidth: fill ? .infinity : nil, minHeight: 44)
            .card()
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
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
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
    var body: some View {
        Image("LinigoLogo")
            .resizable()
            .scaledToFit()
            .frame(height: 44)
            .frame(maxWidth: .infinity)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .accessibilityLabel("linigo")
    }
}

/// Panneau à trait jaune, comme en gare (accueil, itinéraires)
struct YellowPanel<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(C.yellow).frame(height: 4)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(C.surface)
        .padding(.horizontal, 12)
        .padding(.top, 4)
    }
}

/// Chargement des départs : lignes grises qui pulsent.
struct DepartureSkeleton: View {
    @State private var dim = false

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<6, id: \.self) { i in
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 2).fill(C.surface2).frame(width: 22, height: 22)
                    RoundedRectangle(cornerRadius: 2).fill(C.surface2).frame(width: 52, height: 30)
                    VStack(alignment: .leading, spacing: 6) {
                        RoundedRectangle(cornerRadius: 2).fill(C.surface2).frame(width: 170, height: 14)
                        RoundedRectangle(cornerRadius: 2).fill(C.surface2).frame(width: 90, height: 11)
                    }
                    Spacer()
                    RoundedRectangle(cornerRadius: 2).fill(C.surface2).frame(width: 34, height: 26)
                }
                .padding(12)
                .background(i % 2 == 0 ? C.surface2.opacity(0.3) : C.bg)
            }
        }
        .opacity(dim ? 0.5 : 1)
        .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever()) { dim = true } }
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
                .background(grayed ? C.surface2 : Color(hex: color), in: square2)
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
                .background(Color(hex: o.color), in: RoundedRectangle(cornerRadius: 3))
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

/// Un seul encart : la perturbation la plus importante, les autres en dessous quand on le déplie.
struct AlertsGroup: View {
    let alerts: [TrafficAlert]
    @State private var open = false

    var body: some View {
        let sorted = alerts.sorted { rank($0) < rank($1) }
        if let first = sorted.first {
            VStack(alignment: .leading, spacing: 8) {
                Button { withAnimation(.easeOut(duration: 0.2)) { open.toggle() } } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: first.severity == "severe" ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(first.severity == "severe" ? C.cancel : C.late)
                            .font(.system(size: 18))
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
            .card()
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
