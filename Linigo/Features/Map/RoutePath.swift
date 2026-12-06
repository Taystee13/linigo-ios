import Foundation
import CoreLocation

/// Parcours d'une course sur la carte (route-path.ts du site) : une ligne (tracé réel ou, à défaut, arrêts
/// reliés), mesurée en mètres, sur laquelle on place le véhicule par sa distance depuis le départ. Le
/// véhicule glisse ainsi le long des rues au lieu de sauter d'une position à l'autre.
struct RoutePath {
    let coords: [CLLocationCoordinate2D]
    /// Distance cumulée (m) à chaque point
    let cum: [Double]
    let length: Double
    /// Distance (m) de chaque arrêt de la course le long du parcours (même ordre que stops)
    var stopDist: [Double] = []

    private static let R = 6_371_000.0
    private static let rad = Double.pi / 180

    /// Distance approchée en mètres (équirectangulaire : précise à l'échelle d'une ville)
    private static func dist(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let x = (b.longitude - a.longitude) * rad * cos((a.latitude + b.latitude) / 2 * rad)
        let y = (b.latitude - a.latitude) * rad
        return (x * x + y * y).squareRoot() * R
    }

    init?(line: [CLLocationCoordinate2D], stops: [TrainStop]) {
        var pts: [CLLocationCoordinate2D] = []
        for c in line where pts.last.map({ $0.latitude != c.latitude || $0.longitude != c.longitude }) ?? true { pts.append(c) }
        guard pts.count >= 2 else { return nil }
        var cum = [0.0]
        for i in 1..<pts.count { cum.append(cum[i - 1] + Self.dist(pts[i - 1], pts[i])) }
        coords = pts
        self.cum = cum
        length = cum[cum.count - 1]
        // Arrêts projetés dans l'ordre (un parcours peut repasser près d'un arrêt déjà desservi)
        var last = 0.0
        var sd: [Double] = []
        for s in stops {
            if let la = s.lat, let lo = s.lon { last = project(CLLocationCoordinate2D(latitude: la, longitude: lo), min: last) }
            sd.append(last)
        }
        stopDist = sd
    }

    /// Distance le long de la ligne du point le plus proche de p (entre minD et maxD)
    func project(_ p: CLLocationCoordinate2D, min minD: Double = 0, max maxD: Double = .infinity) -> Double {
        var best = Double.infinity
        var bestD = minD
        let k = cos(p.latitude * Self.rad)
        for i in 0..<(coords.count - 1) {
            if cum[i + 1] < minD || cum[i] > maxD { continue }
            let a = coords[i], b = coords[i + 1]
            let ax = (b.longitude - a.longitude) * k, ay = b.latitude - a.latitude
            let px = (p.longitude - a.longitude) * k, py = p.latitude - a.latitude
            let len2 = ax * ax + ay * ay
            let t = len2 > 0 ? Swift.min(1, Swift.max(0, (px * ax + py * ay) / len2)) : 0
            let dx = px - t * ax, dy = py - t * ay
            let d2 = dx * dx + dy * dy
            if d2 < best {
                best = d2
                bestD = cum[i] + t * (cum[i + 1] - cum[i])
            }
        }
        return Swift.min(maxD, Swift.max(minD, bestD))
    }

    func point(at d: Double) -> CLLocationCoordinate2D {
        if d <= 0 { return coords[0] }
        if d >= length { return coords[coords.count - 1] }
        var lo = 0, hi = cum.count - 1
        while lo < hi - 1 {
            let mid = (lo + hi) / 2
            if cum[mid] <= d { lo = mid } else { hi = mid }
        }
        let a = coords[lo], b = coords[lo + 1]
        let f = (d - cum[lo]) / Swift.max(1e-6, cum[lo + 1] - cum[lo])
        return CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * f, longitude: a.longitude + (b.longitude - a.longitude) * f)
    }

    /// Portion du parcours entre deux distances (déjà parcouru, reste)
    func slice(_ from: Double, _ to: Double) -> [CLLocationCoordinate2D] {
        var out = [point(at: from)]
        for i in coords.indices where cum[i] > from && cum[i] < to { out.append(coords[i]) }
        out.append(point(at: to))
        return out
    }

    // MARK: Position du véhicule

    private static func ms(_ s: String?) -> Double? { parseDate(s).map { $0.timeIntervalSince1970 } }
    private static func dep(_ s: TrainStop) -> Double {
        ms(s.estimatedDeparture) ?? ms(s.scheduledDeparture) ?? ms(s.estimatedArrival) ?? ms(s.scheduledArrival) ?? 0
    }
    private static func arr(_ s: TrainStop) -> Double {
        ms(s.estimatedArrival) ?? ms(s.scheduledArrival) ?? ms(s.estimatedDeparture) ?? ms(s.scheduledDeparture) ?? 0
    }

    /// D'après l'horaire (temps réel si connu) : à l'arrêt jusqu'au départ, puis avance régulière jusqu'au suivant
    private func byTimetable(_ stops: [TrainStop], _ now: Double) -> Double {
        let live = stops.indices.filter { !stops[$0].isSkipped && $0 < stopDist.count }.map { (s: stops[$0], d: stopDist[$0]) }
        guard let first = live.first else { return 0 }
        if now <= Self.dep(first.s) { return first.d }
        for i in 0..<(live.count - 1) {
            let a = live[i], b = live[i + 1]
            if now <= Self.dep(a.s) { return a.d }
            if now < Self.arr(b.s) {
                return a.d + (b.d - a.d) * ((now - Self.dep(a.s)) / Swift.max(0.001, Self.arr(b.s) - Self.dep(a.s)))
            }
        }
        return live[live.count - 1].d
    }

    /// Où le véhicule devrait être maintenant (m le long du parcours). GPS : sa position projetée, puis il
    /// avance à la vitesse prévue (le relevé a souvent 30 à 90 s de retard) sans dépasser l'arrêt suivant ;
    /// trajectoire estimée par l'API : suivie pas à pas. Sans GPS : d'après les heures de passage.
    func target(_ data: TrainDetailResponse, now: Double = Date().timeIntervalSince1970) -> Double {
        guard let gps = data.vehiclePosition else { return byTimetable(data.stops, now) }
        // Projection près de l'arrêt visé (évite de sauter sur un autre passage du même parcours)
        let k = gps.stopIndex.flatMap { $0 < stopDist.count ? $0 : nil }
        let lo = k.map { $0 > 0 ? stopDist[$0 - 1] - 300 : 0 } ?? 0
        let hi = k.map { stopDist[$0] + 300 } ?? length
        let elapsed = Swift.max(0, now - (Self.ms(gps.observedAt) ?? now))
        if gps.status != "stopped", let p = gps.prediction, !p.coordinates.isEmpty, p.stepSeconds > 0 {
            var bound = Swift.max(0, lo)
            let dists = p.coordinates.map { c -> Double in
                guard c.count >= 2 else { return bound }
                bound = project(CLLocationCoordinate2D(latitude: c[1], longitude: c[0]), min: bound, max: hi)
                return bound
            }
            let cursor = Swift.min(elapsed / p.stepSeconds, Double(dists.count - 1))
            let i = Int(cursor)
            let a = dists[i], b = i + 1 < dists.count ? dists[i + 1] : a
            return a + (b - a) * (cursor - Double(i))
        }
        let d0 = project(CLLocationCoordinate2D(latitude: gps.lat, longitude: gps.lon), min: Swift.max(0, lo), max: hi)
        if gps.status == "stopped" || data.train.operator_ == "tec" { return d0 }
        // Arrêt suivant sur le parcours et vitesse prévue pour l'atteindre
        guard let next = stopDist.firstIndex(where: { $0 > d0 + 5 }), next < data.stops.count else { return d0 }
        let prev = Swift.max(0, next - 1)
        let dt = Self.arr(data.stops[next]) - Self.dep(data.stops[prev])
        let speed = dt > 0 ? Swift.min(25, (stopDist[next] - stopDist[prev]) / dt) : 8
        return Swift.min(stopDist[next], d0 + speed * elapsed)
    }
}
