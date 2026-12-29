import SwiftUI

/// Visage du compagnon (Mascot.kt d'Android) : la mascotte du véhicule que l'on prend (tram par défaut) ; inquiète quand
/// quelque chose cloche (départ supprimé, en retard à l'arrêt, autorisation manquante). Décorative, donc muette pour
/// VoiceOver.
struct Mascot: View {
    let mode: String?
    let size: CGFloat
    var worried = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let name = mode == Mode.train || mode == Mode.metro ? "train" : mode == Mode.bus ? "bus" : "tram"
        ZStack {
            MascotDrawing(name: name, worried: false).opacity(worried ? 0 : 1)
            MascotDrawing(name: name, worried: true).opacity(worried ? 1 : 0)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: worried)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct MascotDrawing: View {
    let name: String
    let worried: Bool

    private typealias Drawn = (path: Path, shape: MascotShape)
    @MainActor private static var cache: [String: [Drawn]] = [:]

    @MainActor private static func drawn(_ key: String) -> [Drawn] {
        if let c = cache[key] { return c }
        let list = (MascotData.shapes[key] ?? []).map { (svgPath([$0.path]), $0) }
        cache[key] = list
        return list
    }

    var body: some View {
        let list = Self.drawn(worried ? name + "_worried" : name)
        let origin = MascotData.origin[name] ?? .zero
        Canvas { ctx, size in
            let k = size.width / 1100
            ctx.scaleBy(x: k, y: k)
            ctx.translateBy(x: origin.width, y: origin.height)
            for d in list {
                if let c = d.shape.fill { ctx.fill(d.path, with: .color(Color(hex: c))) }
                if let c = d.shape.stroke {
                    ctx.stroke(d.path, with: .color(Color(hex: c)), style: StrokeStyle(lineWidth: d.shape.width, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }
}
