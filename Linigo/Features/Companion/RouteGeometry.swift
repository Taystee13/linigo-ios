import Foundation

/// Point géographique (degrés).
struct LatLon: Hashable {
    let lat: Double
    let lon: Double
}

/// Projection d'un point sur le parcours : distance depuis le départ et écart latéral, en mètres.
struct Projection {
    let along: Double
    let offset: Double
    let segment: Int
}

/// Parcours d'une course (RouteGeometry.kt d'Android) : tracé de /v1/trains/{ref}/shape (ou, à défaut,
/// la suite des arrêts), avec la position de chaque arrêt le long du tracé. Projection plane locale
/// (équirectangulaire), largement assez précise à l'échelle d'une course belge.
final class RouteGeometry {
    private let origin: LatLon
    private let kx: Double
    private let ky = 110_540.0
    private var xs: [Double] = []
    private var ys: [Double] = []
    private var cum: [Double] = []

    /// Distance de chaque arrêt depuis le début du tracé (nil si l'arrêt n'a pas de coordonnées)
    private(set) var stopAlong: [Double?] = []
    private(set) var length: Double = 0

    init(path: [LatLon], stops: [LatLon?]) {
        origin = path.first ?? stops.compactMap { $0 }.first ?? LatLon(lat: 50.5, lon: 4.5)
        kx = 111_320.0 * cos(origin.lat * .pi / 180)
        let pts = path.count >= 2 ? path : stops.compactMap { $0 }
        xs = pts.map { ($0.lon - origin.lon) * kx }
        ys = pts.map { ($0.lat - origin.lat) * ky }
        cum = Array(repeating: 0, count: pts.count)
        if pts.count > 1 {
            for i in 1..<pts.count { cum[i] = cum[i - 1] + hypot(xs[i] - xs[i - 1], ys[i] - ys[i - 1]) }
        }
        length = cum.last ?? 0
        // Arrêts projetés dans l'ordre, chacun après le précédent : un tracé en boucle ne les mélange pas
        var from = 0
        var along: [Double?] = []
        for s in stops {
            guard let s, xs.count >= 2 else { along.append(nil); continue }
            let p = project(s, from, xs.count - 2)
            from = p.segment
            along.append(p.along)
        }
        stopAlong = along
    }

    var isUsable: Bool { xs.count >= 2 && length > 0 }

    /// Projette une position sur le tracé, dans une fenêtre autour de la dernière position connue :
    /// sur une ligne qui repasse au même endroit, on garde le bon passage.
    func project(_ p: LatLon, lastAlong: Double?, window: Double = 3_000) -> Projection {
        guard xs.count >= 2 else { return Projection(along: 0, offset: .greatestFiniteMagnitude, segment: 0) }
        guard let last = lastAlong else { return project(p, 0, xs.count - 2) }
        return project(p, segmentAt(last - window / 3), segmentAt(last + window))
    }

    private func project(_ p: LatLon, _ fromSeg: Int, _ toSeg: Int) -> Projection {
        let px = (p.lon - origin.lon) * kx
        let py = (p.lat - origin.lat) * ky
        var best = Projection(along: 0, offset: .greatestFiniteMagnitude, segment: fromSeg)
        let lo = max(0, fromSeg), hi = min(toSeg, xs.count - 2)
        guard lo <= hi else { return best }
        for i in lo...hi {
            let ax = xs[i], ay = ys[i]
            let dx = xs[i + 1] - ax, dy = ys[i + 1] - ay
            let len2 = dx * dx + dy * dy
            let t = len2 == 0 ? 0 : min(1, max(0, ((px - ax) * dx + (py - ay) * dy) / len2))
            let qx = ax + t * dx, qy = ay + t * dy
            let d = hypot(px - qx, py - qy)
            if d < best.offset { best = Projection(along: cum[i] + t * len2.squareRoot(), offset: d, segment: i) }
        }
        return best
    }

    private func segmentAt(_ along: Double) -> Int {
        if along <= 0 { return 0 }
        var lo = 0, hi = cum.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if cum[mid] <= along { lo = mid } else { hi = mid - 1 }
        }
        return min(lo, max(0, xs.count - 2))
    }

    /// Distance à vol d'oiseau en mètres
    static func distance(_ a: LatLon, _ b: LatLon) -> Double {
        let kx = 111_320.0 * cos((a.lat + b.lat) / 2 * .pi / 180)
        return hypot((a.lon - b.lon) * kx, (a.lat - b.lat) * 110_540.0)
    }

    /// Cap de a vers b, en degrés (0 = nord)
    static func bearing(_ a: LatLon, _ b: LatLon) -> Double {
        let kx = 111_320.0 * cos((a.lat + b.lat) / 2 * .pi / 180)
        let dx = (b.lon - a.lon) * kx
        let dy = (b.lat - a.lat) * 110_540.0
        return (atan2(dx, dy) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }
}
