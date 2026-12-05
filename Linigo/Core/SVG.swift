import SwiftUI

/// Petit moteur de rendu SVG natif, pour les dessins du matériel roulant produits par illustration.js
/// (rect, circle, line, polyline, path, g avec translate/scale, motif de vitre). Pas de vue web.
final class SVGNode {
    let name: String
    let attrs: [String: String]
    var children: [SVGNode] = []

    init(name: String, attrs: [String: String]) {
        self.name = name
        self.attrs = attrs
    }
}

final class SVGDocument {
    let root: SVGNode
    let viewBox: CGRect
    let size: CGSize
    private(set) var patterns: [String: SVGNode] = [:]

    private static var cache: [String: SVGDocument] = [:]

    static func parse(_ svg: String) -> SVGDocument? {
        if let d = cache[svg] { return d }
        let p = Builder()
        let parser = XMLParser(data: Data(svg.utf8))
        parser.delegate = p
        guard parser.parse(), let root = p.root else { return nil }
        let d = SVGDocument(root: root)
        if cache.count > 200 { cache.removeAll() }
        cache[svg] = d
        return d
    }

    private init(root: SVGNode) {
        self.root = root
        let w = Double(root.attrs["width"] ?? "") ?? 0
        let h = Double(root.attrs["height"] ?? "") ?? 0
        let vb = (root.attrs["viewBox"] ?? "").split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }
        viewBox = vb.count == 4 ? CGRect(x: vb[0], y: vb[1], width: vb[2], height: vb[3]) : CGRect(x: 0, y: 0, width: w, height: h)
        size = CGSize(width: w > 0 ? w : viewBox.width, height: h > 0 ? h : viewBox.height)
        collect(root)
    }

    private func collect(_ n: SVGNode) {
        if n.name == "pattern", let id = n.attrs["id"] { patterns[id] = n }
        n.children.forEach(collect)
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: SVGNode?
        var stack: [SVGNode] = []

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            let n = SVGNode(name: name, attrs: attributes)
            if let top = stack.last { top.children.append(n) } else { root = n }
            stack.append(n)
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            _ = stack.popLast()
        }
    }

    // MARK: Rendu

    private struct Style {
        var fill: String? = "#000000"
        var stroke: String?
        var strokeWidth: CGFloat = 1
        var cap: CGLineCap = .butt
        var join: CGLineJoin = .miter
        var opacity: Double = 1
        var evenOdd = false
    }

    /// Dessine le document dans le rectangle donné ; « currentColor » prend la couleur fournie.
    func draw(in ctx: GraphicsContext, size target: CGSize, currentColor: Color) {
        var g = ctx
        g.scaleBy(x: target.width / max(viewBox.width, 1), y: target.height / max(viewBox.height, 1))
        g.translateBy(x: -viewBox.minX, y: -viewBox.minY)
        var st = Style()
        apply(root.attrs, to: &st)
        for c in root.children { draw(c, g, st, currentColor) }
    }

    private func apply(_ a: [String: String], to st: inout Style) {
        if let f = a["fill"] { st.fill = f }
        if let s = a["stroke"] { st.stroke = s }
        if let w = a["stroke-width"].flatMap(Double.init) { st.strokeWidth = CGFloat(w) }
        switch a["stroke-linecap"] {
        case "round": st.cap = .round
        case "square": st.cap = .square
        case "butt": st.cap = .butt
        default: break
        }
        switch a["stroke-linejoin"] {
        case "round": st.join = .round
        case "bevel": st.join = .bevel
        case "miter": st.join = .miter
        default: break
        }
        if let o = a["opacity"].flatMap(Double.init) { st.opacity *= o }
        if a["fill-rule"] == "evenodd" { st.evenOdd = true }
    }

    private func draw(_ n: SVGNode, _ ctx: GraphicsContext, _ parent: Style, _ current: Color) {
        if n.name == "defs" || n.name == "pattern" { return }
        var st = parent
        apply(n.attrs, to: &st)
        var g = ctx
        if let t = n.attrs["transform"] { Self.transform(t, &g) }
        if st.opacity < 1 { g.opacity = st.opacity }
        if n.name == "g" || n.name == "svg" {
            for c in n.children { draw(c, g, st, current) }
            return
        }
        guard let path = shape(n) else { return }
        if let f = st.fill, f != "none" {
            let style = FillStyle(eoFill: st.evenOdd)
            if f.hasPrefix("url(#") {
                let id = String(f.dropFirst(5).dropLast())
                if let pat = patterns[id] { fillPattern(pat, path, g, current) }
            } else if let c = color(f, current) {
                g.fill(path, with: .color(c), style: style)
            }
        }
        if let s = st.stroke, s != "none", let c = color(s, current) {
            g.stroke(path, with: .color(c), style: StrokeStyle(lineWidth: st.strokeWidth, lineCap: st.cap, lineJoin: st.join))
        }
    }

    /// Motif répété (vitres) dans la forme
    private func fillPattern(_ pat: SVGNode, _ path: Path, _ ctx: GraphicsContext, _ current: Color) {
        let w = CGFloat(Double(pat.attrs["width"] ?? "") ?? 0), h = CGFloat(Double(pat.attrs["height"] ?? "") ?? 0)
        guard w > 0, h > 0 else { return }
        var g = ctx
        g.clip(to: path)
        let b = path.boundingRect
        var y = floor(b.minY / h) * h
        while y < b.maxY {
            var x = floor(b.minX / w) * w
            while x < b.maxX {
                var tile = g
                tile.translateBy(x: x, y: y)
                for c in pat.children { draw(c, tile, Style(), current) }
                x += w
            }
            y += h
        }
    }

    private func num(_ n: SVGNode, _ k: String) -> CGFloat { CGFloat(Double(n.attrs[k] ?? "") ?? 0) }

    private func shape(_ n: SVGNode) -> Path? {
        switch n.name {
        case "rect":
            let r = CGRect(x: num(n, "x"), y: num(n, "y"), width: num(n, "width"), height: num(n, "height"))
            let rx = num(n, "rx"), ry = n.attrs["ry"] != nil ? num(n, "ry") : rx
            return rx > 0 ? Path(roundedRect: r, cornerSize: CGSize(width: rx, height: ry)) : Path(r)
        case "circle":
            let r = num(n, "r")
            return Path(ellipseIn: CGRect(x: num(n, "cx") - r, y: num(n, "cy") - r, width: 2 * r, height: 2 * r))
        case "ellipse":
            let rx = num(n, "rx"), ry = num(n, "ry")
            return Path(ellipseIn: CGRect(x: num(n, "cx") - rx, y: num(n, "cy") - ry, width: 2 * rx, height: 2 * ry))
        case "line":
            var p = Path()
            p.move(to: CGPoint(x: num(n, "x1"), y: num(n, "y1")))
            p.addLine(to: CGPoint(x: num(n, "x2"), y: num(n, "y2")))
            return p
        case "polyline", "polygon":
            let v = (n.attrs["points"] ?? "").split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }
            guard v.count >= 4 else { return nil }
            var p = Path()
            p.move(to: CGPoint(x: v[0], y: v[1]))
            var i = 2
            while i + 1 < v.count {
                p.addLine(to: CGPoint(x: v[i], y: v[i + 1]))
                i += 2
            }
            if n.name == "polygon" { p.closeSubpath() }
            return p
        case "path":
            return SVGPathParser.parse(n.attrs["d"] ?? "")
        default:
            return nil
        }
    }

    private static func transform(_ t: String, _ g: inout GraphicsContext) {
        var rest = Substring(t)
        while let open = rest.firstIndex(of: "("), let close = rest.firstIndex(of: ")") {
            let name = rest[..<open].trimmingCharacters(in: .whitespaces)
            let v = rest[rest.index(after: open)..<close].split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }
            switch name {
            case "translate": g.translateBy(x: v.first ?? 0, y: v.count > 1 ? v[1] : 0)
            case "scale": g.scaleBy(x: v.first ?? 1, y: v.count > 1 ? v[1] : (v.first ?? 1))
            case "rotate": g.rotate(by: .degrees(v.first ?? 0))
            default: break
            }
            rest = rest[rest.index(after: close)...]
        }
    }

    private func color(_ s: String, _ current: Color) -> Color? {
        let v = s.trimmingCharacters(in: .whitespaces)
        if v == "currentColor" { return current }
        if v == "none" { return nil }
        if v.hasPrefix("#") {
            var h = String(v.dropFirst())
            if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
            if let n = UInt32(h, radix: 16), h.count == 6 { return Color(hex: n) }
            return nil
        }
        switch v {
        case "white": return .white
        case "black": return .black
        case "transparent": return nil
        default: return nil
        }
    }
}

/// Lecture d'un attribut « d » complet (M L H V C S Q T A Z, absolus et relatifs)
enum SVGPathParser {
    static func parse(_ d: String) -> Path {
        var path = Path()
        var tokens = tokenize(d)
        var i = 0
        var cmd: Character = "M"
        var cur = CGPoint.zero, start = CGPoint.zero
        var lastC: CGPoint?, lastQ: CGPoint?

        func isCmd(_ t: String) -> Bool { t.count == 1 && t.first!.isLetter }
        func n() -> CGFloat {
            guard i < tokens.count, let v = Double(tokens[i]) else { i += 1; return 0 }
            i += 1
            return CGFloat(v)
        }
        func flag() -> Bool {
            guard i < tokens.count else { return false }
            var t = tokens[i]
            let f = t.removeFirst() == "1"
            if t.isEmpty { i += 1 } else { tokens[i] = t }
            return f
        }

        while i < tokens.count {
            if isCmd(tokens[i]) {
                cmd = tokens[i].first!
                i += 1
            }
            let rel = cmd.isLowercase
            let C = Character(cmd.uppercased())
            let o = rel ? cur : .zero
            switch C {
            case "Z":
                path.closeSubpath()
                cur = start
                lastC = nil; lastQ = nil
                continue
            case "M":
                let p = CGPoint(x: n() + o.x, y: n() + o.y)
                path.move(to: p)
                cur = p; start = p
                cmd = rel ? "l" : "L"
                lastC = nil; lastQ = nil
            case "L":
                let p = CGPoint(x: n() + o.x, y: n() + o.y)
                path.addLine(to: p); cur = p
                lastC = nil; lastQ = nil
            case "H":
                let x = n() + (rel ? cur.x : 0)
                cur = CGPoint(x: x, y: cur.y); path.addLine(to: cur)
                lastC = nil; lastQ = nil
            case "V":
                let y = n() + (rel ? cur.y : 0)
                cur = CGPoint(x: cur.x, y: y); path.addLine(to: cur)
                lastC = nil; lastQ = nil
            case "C", "S":
                let c1: CGPoint
                if C == "C" {
                    c1 = CGPoint(x: n() + o.x, y: n() + o.y)
                } else {
                    c1 = lastC.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                }
                let c2 = CGPoint(x: n() + o.x, y: n() + o.y)
                let e = CGPoint(x: n() + o.x, y: n() + o.y)
                path.addCurve(to: e, control1: c1, control2: c2)
                lastC = c2; lastQ = nil; cur = e
            case "Q", "T":
                let q: CGPoint
                if C == "Q" {
                    q = CGPoint(x: n() + o.x, y: n() + o.y)
                } else {
                    q = lastQ.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                }
                let e = CGPoint(x: n() + o.x, y: n() + o.y)
                path.addQuadCurve(to: e, control: q)
                lastQ = q; lastC = nil; cur = e
            case "A":
                let rx = n(), ry = n(), phi = n()
                let large = flag(), sweep = flag()
                let e = CGPoint(x: n() + o.x, y: n() + o.y)
                arc(&path, cur, rx, ry, phi, large, sweep, e)
                cur = e
                lastC = nil; lastQ = nil
            default:
                i += 1
            }
        }
        return path
    }

    private static func tokenize(_ d: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var prev: Character = " "
        for ch in d {
            if ch.isLetter && ch != "e" && ch != "E" {
                if !cur.isEmpty { out.append(cur); cur = "" }
                out.append(String(ch))
            } else if ch == "," || ch == " " || ch == "\n" || ch == "\t" {
                if !cur.isEmpty { out.append(cur); cur = "" }
            } else if ch == "-" && !cur.isEmpty && prev != "e" && prev != "E" {
                out.append(cur); cur = "-"
            } else if ch == "." && cur.contains(".") && !(cur.contains("e") || cur.contains("E")) {
                out.append(cur); cur = "."
            } else {
                cur.append(ch)
            }
            prev = ch
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    /// Arc elliptique converti en courbes de Bézier (SVG 1.1, annexe F.6)
    private static func arc(_ path: inout Path, _ p1: CGPoint, _ rxIn: CGFloat, _ ryIn: CGFloat, _ phiDeg: CGFloat, _ large: Bool, _ sweep: Bool, _ p2: CGPoint) {
        var rx = abs(rxIn), ry = abs(ryIn)
        if rx == 0 || ry == 0 { path.addLine(to: p2); return }
        let phi = phiDeg * .pi / 180, c = cos(phi), s = sin(phi)
        let dx = (p1.x - p2.x) / 2, dy = (p1.y - p2.y) / 2
        let x1 = c * dx + s * dy, y1 = -s * dx + c * dy
        let lam = x1 * x1 / (rx * rx) + y1 * y1 / (ry * ry)
        if lam > 1 { rx *= sqrt(lam); ry *= sqrt(lam) }
        let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var co = den == 0 ? 0 : sqrt(max(0, num / den))
        if large == sweep { co = -co }
        let cxp = co * rx * y1 / ry, cyp = -co * ry * x1 / rx
        let cx = c * cxp - s * cyp + (p1.x + p2.x) / 2, cy = s * cxp + c * cyp + (p1.y + p2.y) / 2
        func ang(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat { atan2(ux * vy - uy * vx, ux * vx + uy * vy) }
        let t1 = ang(1, 0, (x1 - cxp) / rx, (y1 - cyp) / ry)
        var dt = ang((x1 - cxp) / rx, (y1 - cyp) / ry, (-x1 - cxp) / rx, (-y1 - cyp) / ry)
        if !sweep && dt > 0 { dt -= 2 * .pi }
        if sweep && dt < 0 { dt += 2 * .pi }
        let segs = max(1, Int(ceil(abs(dt) / (.pi / 2))))
        let d = dt / CGFloat(segs)
        let k = 4.0 / 3.0 * tan(d / 4)
        func pt(_ a: CGFloat) -> CGPoint {
            let x = rx * cos(a), y = ry * sin(a)
            return CGPoint(x: c * x - s * y + cx, y: s * x + c * y + cy)
        }
        func dv(_ a: CGFloat) -> CGPoint {
            let x = -rx * sin(a), y = ry * cos(a)
            return CGPoint(x: c * x - s * y, y: s * x + c * y)
        }
        for j in 0..<segs {
            let a1 = t1 + CGFloat(j) * d, a2 = a1 + d
            let q1 = pt(a1), q2 = pt(a2), d1 = dv(a1), d2 = dv(a2)
            path.addCurve(
                to: q2,
                control1: CGPoint(x: q1.x + k * d1.x, y: q1.y + k * d1.y),
                control2: CGPoint(x: q2.x - k * d2.x, y: q2.y - k * d2.y)
            )
        }
    }
}

/// SVG dessiné nativement, à la taille donnée
struct SVGView: View {
    let svg: String
    var color: Color? = nil

    var body: some View {
        Canvas { ctx, size in
            SVGDocument.parse(svg)?.draw(in: ctx, size: size, currentColor: color ?? C.text)
        }
        .accessibilityHidden(true)
    }
}
