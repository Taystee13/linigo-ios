import SwiftUI
import JavaScriptCore
import WebKit

struct EquipmentItem: Codable, Hashable {
    let key: String
    let count: Int?
}

struct CarDrawing: Codable, Hashable {
    let svg: String
    let loco: Bool?
    let carNo: Int?
    let firstClass: Bool?
    let secondClass: Bool?
    let equipment: [EquipmentItem]?
    let name: String?
}

/// Résultat du module de dessin : rame voiture par voiture (« cars »), ou véhicule d'un seul tenant (« drawing »).
struct IllustrationResult: Codable {
    let kind: String
    let cars: [CarDrawing]?
    let svg: String?
    let width: Double?
    let scale: Double?
    let zones: [Double]?
    let zoneItems: [EquipmentItem]?
    let bus: Bool?
    let name: String?

    /// Équipements déjà posés au-dessus du dessin : pas répétés dans l'encart
    var shownAbove: Set<String> {
        switch kind {
        case "drawing": return Set((zoneItems ?? []).map(\.key))
        case "cars": return Set((cars ?? []).flatMap { ($0.equipment ?? []).map(\.key) })
        default: return []
        }
    }
}

/// Dessins du matériel roulant : le code de dessin du site (illustration.js, le même que l'app Android),
/// exécuté avec JavaScriptCore. Les SVG obtenus sont affichés dans une petite vue web transparente.
@MainActor
final class Illustrations {
    static let shared = Illustrations()

    private var context: JSContext?
    private var loaded = false
    private var cache: [String: IllustrationResult] = [:]
    private var iconCache: [String: String]?
    private var busCache: String?

    private func engine() -> JSContext? {
        if loaded { return context }
        loaded = true
        guard let url = Bundle.main.url(forResource: "illustration", withExtension: "js"),
              let code = try? String(contentsOf: url, encoding: .utf8),
              let ctx = JSContext() else { return nil }
        ctx.exceptionHandler = { _, _ in }
        ctx.evaluateScript(code)
        context = ctx
        return ctx
    }

    private func call(_ fn: String, _ arg: String? = nil) -> String? {
        guard let f = engine()?.objectForKeyedSubscript(fn), !f.isUndefined else { return nil }
        let r = f.call(withArguments: arg.map { [$0] } ?? [])
        guard let r, r.isString else { return nil }
        return r.toString()
    }

    func render(_ c: TrainComposition) -> IllustrationResult? {
        guard let units = c.units, !units.isEmpty else { return nil }
        let json = c.unitsJSON
        if let r = cache[json] { return r }
        guard let out = call("linigoIllustration", json),
              let r = try? JSONDecoder().decode(IllustrationResult.self, from: Data(out.utf8)),
              r.kind != "error" else { return nil }
        cache[json] = r
        return r
    }

    /// Pictogrammes d'équipement du site (icons/equipment.tsx)
    func icons() -> [String: String] {
        if let i = iconCache { return i }
        let i = call("linigoIcons").flatMap { try? JSONDecoder().decode([String: String].self, from: Data($0.utf8)) } ?? [:]
        iconCache = i
        return i
    }

    func replacementBus() -> String? {
        if let b = busCache { return b }
        busCache = call("linigoReplacementBus")
        return busCache
    }

    /// Taille déclarée du SVG (attributs width / height), en points
    static func size(_ svg: String) -> CGSize {
        func attr(_ name: String) -> CGFloat? {
            guard let r = svg.range(of: "<svg[^>]*\\s\(name)=\"([0-9.]+)\"", options: .regularExpression) else { return nil }
            let frag = String(svg[r])
            guard let v = frag.range(of: "\(name)=\"([0-9.]+)\"", options: .regularExpression) else { return nil }
            let num = frag[v].dropFirst(name.count + 2).dropLast()
            return Double(num).map { CGFloat($0) }
        }
        return CGSize(width: attr("width") ?? 300, height: attr("height") ?? 96)
    }
}

/// SVG affiché tel quel (vue web transparente, sans interaction), « currentColor » remplacé si demandé.
struct SVGView: UIViewRepresentable {
    let svg: String
    var color: Color? = nil

    final class Coordinator { var html = "" }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.scrollView.backgroundColor = .clear
        w.scrollView.isScrollEnabled = false
        w.isUserInteractionEnabled = false
        return w
    }

    func updateUIView(_ w: WKWebView, context: Context) {
        var body = svg
        if let color { body = body.replacingOccurrences(of: "currentColor", with: hex(color)) }
        let html = "<!doctype html><html><head><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">"
            + "<style>html,body{margin:0;padding:0;background:transparent;overflow:hidden}svg{display:block}</style></head><body>"
            + body + "</body></html>"
        if context.coordinator.html != html {
            context.coordinator.html = html
            w.loadHTMLString(html, baseURL: nil)
        }
    }

    private func hex(_ c: Color) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}

/// SVG à sa taille déclarée
struct SvgImage: View {
    let svg: String
    var color: Color? = nil

    var body: some View {
        let s = Illustrations.size(svg)
        SVGView(svg: svg, color: color).frame(width: s.width, height: s.height)
    }
}

/// Pictogramme d'équipement
struct EquipmentIcon: View {
    let key: String
    var size: CGFloat = 16

    var body: some View {
        if let svg = Illustrations.shared.icons()[key] {
            SVGView(svg: svg.replacingOccurrences(of: "width=\"24\"", with: "width=\"\(Int(size))\"")
                .replacingOccurrences(of: "height=\"24\"", with: "height=\"\(Int(size))\""), color: C.text)
                .frame(width: size, height: size)
        }
    }
}

/// Libellé d'un pictogramme d'équipement (textes « composition » du site)
func equipmentLabel(_ item: EquipmentItem) -> String {
    switch item.key {
    case "wc-pmr": return t("composition.accessibleToilet")
    case "wc": return t("composition.toilets")
    case "pmr": return item.count.map { t("composition.wheelchair", ["count": $0]) } ?? t("composition.wheelchairArea")
    case "bike": return item.count.map { t("composition.bikes", ["count": $0]) } ?? t("composition.bikeArea")
    case "luggage": return t("composition.luggage")
    case "silence": return t("composition.silence")
    case "strollers": return t("composition.strollers")
    default: return item.key
    }
}

private struct EquipmentChips: View {
    let items: [EquipmentItem]

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(items, id: \.self) { item in
                EquipmentIcon(key: item.key)
                    .frame(width: 36, height: 24)
                    .background(C.surface2, in: square2)
                    .accessibilityLabel(equipmentLabel(item))
            }
        }
        .frame(height: 24)
    }
}

/// Dessin du train voiture par voiture (TrainIllustration du site), tête à droite dans le sens de marche,
/// ou dessin d'un seul tenant pour un bus ou un tram, avec les équipements au-dessus.
struct TrainIllustration: View {
    let r: IllustrationResult

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                Group {
                    if r.kind == "drawing", let svg = r.svg {
                        drawing(svg)
                    } else {
                        cars
                    }
                }
                .padding(.bottom, 8)
            }
            .scrollIndicators(.hidden)
            // Sur petit écran, la bande s'ouvre sur la tête du train (à droite)
            .onAppear { proxy.scrollTo("head", anchor: .trailing) }
        }
    }

    private func drawing(_ svg: String) -> some View {
        let size = Illustrations.size(svg)
        let items = r.zoneItems ?? []
        // Bus : le dessin laisse ~36 pt vides au-dessus des pictogrammes, retirés de la mise en page
        let crop: CGFloat = (r.bus == true && !items.isEmpty) ? 36 : 0
        return ZStack(alignment: .topLeading) {
            SVGView(svg: svg).frame(width: size.width, height: size.height)
            if !items.isEmpty {
                ForEach(Array((r.zones ?? []).enumerated()), id: \.offset) { _, x in
                    EquipmentChips(items: items)
                        .offset(x: CGFloat(x * (r.scale ?? 1)) - CGFloat(items.count * 21), y: r.bus == true ? 36 : 16)
                }
            }
            Color.clear.frame(width: 1, height: 1).id("head").padding(.leading, max(0, size.width - 1))
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .offset(y: -crop)
        .frame(height: size.height - crop, alignment: .top)
        .accessibilityLabel(r.name ?? "")
    }

    private var cars: some View {
        let list = r.cars ?? []
        return HStack(alignment: .bottom, spacing: 2) {
            ForEach(Array(list.enumerated()), id: \.offset) { i, car in
                VStack(spacing: 8) {
                    if !(car.equipment ?? []).isEmpty { EquipmentChips(items: car.equipment ?? []) }
                    SvgImage(svg: car.svg)
                    if car.loco == true {
                        Text(t("composition.locomotive")).font(lf(13, 700)).foregroundStyle(C.text2).padding(.vertical, 4)
                    } else {
                        let first = car.firstClass == true, second = car.secondClass == true
                        let cls: String? = first && second ? t("train.firstAndSecond") : first ? t("train.firstOnly") : second ? t("train.secondOnly") : nil
                        Text(t("composition.carLabel", ["n": car.carNo ?? 0]) + (cls.map { " · \($0)" } ?? ""))
                            .font(lf(13, 700)).monospacedDigit()
                            .foregroundStyle(first ? C.onYellow : C.bg)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(first ? C.yellow : C.violet)
                    }
                }
                .id(i == list.count - 1 ? "head" : "car\(i)")
            }
        }
    }
}
