import SwiftUI
import JavaScriptCore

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
    /// Haut de la voiture (pt depuis le haut du dessin, sans pantographe)
    let roof: Double?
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
    /// Haut du véhicule (pt depuis le haut du dessin, sans pantographe)
    let roof: Double?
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
/// exécuté avec JavaScriptCore. Les SVG obtenus sont dessinés nativement (SVG.swift).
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

    /// Au lancement : moteur JavaScript chargé, pictos lus et analysés, pour que la première course s'affiche d'un coup
    func warmUp() {
        for svg in icons().values { _ = SVGDocument.parse(svg) }
        if let b = replacementBus() { _ = SVGDocument.parse(b) }
    }

    /// Course préchargée : son dessin est calculé et analysé avant même qu'on l'ouvre
    func warm(_ c: TrainComposition) {
        guard let r = render(c) else { return }
        if let svg = r.svg { _ = SVGDocument.parse(svg) }
        for car in r.cars ?? [] { _ = SVGDocument.parse(car.svg) }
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

/// SVG à sa taille déclarée, multipliée par `scale`
struct SvgImage: View {
    let svg: String
    var color: Color? = nil
    var scale: CGFloat = 1

    var body: some View {
        let s = Illustrations.size(svg)
        SVGView(svg: svg, color: color).frame(width: s.width * scale, height: s.height * scale)
    }
}

/// Hauteur commune des dessins de véhicules : bus, tram, rame de train ou car de remplacement sont tous mis
/// à l'échelle pour l'occuper (hauteur d'un bus), quelle que soit la hauteur de leur dessin d'origine
let VEHICLE_DRAWING_HEIGHT: CGFloat = 136

/// Échelle qui ramène un dessin de hauteur `height` à la hauteur commune
func vehicleScale(_ height: CGFloat) -> CGFloat { VEHICLE_DRAWING_HEIGHT / max(1, height) }

/// Pictogramme d'équipement
struct EquipmentIcon: View {
    let key: String
    var size: CGFloat = 16

    var body: some View {
        if let svg = Illustrations.shared.icons()[key] {
            SVGView(svg: svg, color: C.text).frame(width: size, height: size)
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

    /// Pictogrammes posés à 6 pt au-dessus du toit, le même écart pour tous les véhicules (comme le site)
    private static let iconGap: CGFloat = 6

    private func drawing(_ svg: String) -> some View {
        let size = Illustrations.size(svg)
        let k = vehicleScale(size.height)
        let w = size.width * k
        let items = r.zoneItems ?? []
        // Pictogrammes à 6 pt au-dessus du toit, dans la hauteur commune (jamais au-dessus du dessin)
        let iconY = max(0, CGFloat(r.roof ?? 20) * k - Self.iconGap - 24)
        return ZStack(alignment: .topLeading) {
            SVGView(svg: svg).frame(width: w, height: VEHICLE_DRAWING_HEIGHT)
            if !items.isEmpty {
                ForEach(Array((r.zones ?? []).enumerated()), id: \.offset) { _, x in
                    EquipmentChips(items: items)
                        .offset(x: CGFloat(x * (r.scale ?? 1)) * k - CGFloat(items.count * 21), y: iconY)
                }
            }
            Color.clear.frame(width: 1, height: 1).id("head").padding(.leading, max(0, w - 1))
        }
        .frame(width: w, height: VEHICLE_DRAWING_HEIGHT, alignment: .topLeading)
        .accessibilityLabel(r.name ?? "")
    }

    private var cars: some View {
        let list = r.cars ?? []
        // Une seule échelle pour toute la rame (la plus haute voiture prend la hauteur commune) : locomotive et
        // voitures gardent leurs proportions entre elles
        let k = vehicleScale(list.map { Illustrations.size($0.svg).height }.max() ?? VEHICLE_DRAWING_HEIGHT)
        return HStack(alignment: .bottom, spacing: 2) {
            ForEach(Array(list.enumerated()), id: \.offset) { i, car in
                VStack(spacing: 8) {
                    SvgImage(svg: car.svg, scale: k)
                        .overlay(alignment: .top) {
                            if !(car.equipment ?? []).isEmpty {
                                // Posés à 6 pt au-dessus du toit de la voiture, sans dépasser le dessin
                                EquipmentChips(items: car.equipment ?? [])
                                    .offset(y: max(0, CGFloat(car.roof ?? 48) * k - Self.iconGap - 24))
                            }
                        }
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
