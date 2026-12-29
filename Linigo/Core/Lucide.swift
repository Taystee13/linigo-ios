import SwiftUI

/// Icônes Lucide (mêmes dessins que le site et l'app Android), tracées en traits arrondis sur une grille de 24.
enum Lucide {
    private static var cache: [String: Path] = [:]

    /// Chemin de l'icône sur la grille 24 × 24
    static func path(_ name: String) -> Path {
        if let p = cache[name] { return p }
        let p = svgPath(LucideData.paths[name] ?? [])
        cache[name] = p
        return p
    }

    /// Icône du mode de transport (mêmes dessins qu'Android)
    static func mode(_ mode: String?) -> String {
        switch mode {
        case Mode.tram: return "tramFront"
        case Mode.metro: return "trainFrontTunnel"
        case Mode.train: return "trainFront"
        default: return "bus"
        }
    }
}

extension Lucide {
    /// Pictogramme d'une manœuvre du guidage à pied (/v1/walk)
    static func maneuver(_ m: String) -> String {
        switch m {
        case "left": return "cornerUpLeft"
        case "right": return "cornerUpRight"
        case "slight_left": return "arrowUpLeft"
        case "slight_right": return "arrowUpRight"
        case "sharp_left": return "arrowDownLeft"
        case "sharp_right": return "arrowDownRight"
        case "u_turn": return "undo2"
        case "arrive": return "flag"
        default: return "arrowUp"
        }
    }
}

/// Chemin à partir de commandes absolues « M x y », « L x y », « C x1 y1 x2 y2 x y », « Z »
func svgPath(_ commands: [String]) -> Path {
    var path = Path()
    for d in commands {
        let t = d.split(separator: " ")
        var i = 0
        func n() -> CGFloat {
            defer { i += 1 }
            return i < t.count ? CGFloat(Double(t[i]) ?? 0) : 0
        }
        while i < t.count {
            let c = t[i]
            i += 1
            switch c {
            case "M": path.move(to: CGPoint(x: n(), y: n()))
            case "L": path.addLine(to: CGPoint(x: n(), y: n()))
            case "C":
                let c1 = CGPoint(x: n(), y: n()), c2 = CGPoint(x: n(), y: n()), e = CGPoint(x: n(), y: n())
                path.addCurve(to: e, control1: c1, control2: c2)
            case "Z": path.closeSubpath()
            default: break
            }
        }
    }
    return path
}

/// Icône Lucide à la taille et à la couleur demandées ; `filled` remplit le dessin (étoile d'un favori).
struct LucideIcon: View {
    let name: String
    var size: CGFloat = 22
    var tint: Color = C.text
    var stroke: CGFloat? = nil
    var filled = false

    var body: some View {
        let isFilled = self.filled || self.name.hasSuffix("Filled")
        let name = self.name.hasSuffix("Filled") ? String(self.name.dropLast(6)) : self.name
        let s = size / 24
        let width = stroke ?? (["bus", "tramFront", "trainFrontTunnel", "trainFront"].contains(name) ? 1.8 : name == "user" ? 2.4 : 2)
        let p = Lucide.path(name).applying(CGAffineTransform(scaleX: s, y: s))
        ZStack {
            if isFilled { p.fill(tint) }
            p.stroke(tint, style: StrokeStyle(lineWidth: width * s, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Icône Lucide pour la barre d'onglets (image rendue, teintée par le système)
@MainActor
func lucideTabImage(_ name: String, size: CGFloat = 26) -> Image {
    let r = ImageRenderer(content: LucideIcon(name: name, size: size, tint: .black))
    r.scale = 3
    if let ui = r.uiImage {
        return Image(uiImage: ui.withRenderingMode(.alwaysTemplate))
    }
    return Image(systemName: "circle")
}
