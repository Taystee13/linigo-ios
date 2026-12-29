import Foundation

/// Déjà à la gare ou à l'arrêt : on ne propose pas d'y aller à pied (AtStop.kt d'Android, at-stop.ts du site).
enum AtStop {
    /// Une gare est un seul point sur la carte, mais ses quais s'étendent loin de part et d'autre
    private static let stationMeters = 250.0
    private static let stopMeters = 60.0
    /// Une position imprécise (sous une verrière, en souterrain) élargit un peu la zone, sans plus
    private static let maxSlack = 50.0

    static func at(_ me: LatLon, _ accuracy: Double, _ place: LatLon, train: Bool) -> Bool {
        RouteGeometry.distance(me, place) <= (train ? stationMeters : stopMeters) + min(max(accuracy, 0), maxSlack)
    }

    /// Dans cette gare : l'itinéraire part d'elle, et non de la position (l'API y ajouterait toujours une marche).
    static func inStation(_ me: LatLon, _ accuracy: Double, _ stop: Stop) -> Bool {
        (stop.operators ?? []).contains("sncb") && at(me, accuracy, LatLon(lat: stop.lat, lon: stop.lon), train: true)
    }

    /// Trajet sans sa première marche si l'on est déjà à l'arrêt de départ : il commence au départ du véhicule.
    static func withoutWalk(_ j: Journey, _ me: LatLon, _ accuracy: Double) -> Journey {
        guard j.legs.count >= 2, case .walk(let walk) = j.legs[0], case .ride(let ride) = j.legs[1],
              at(me, accuracy, LatLon(lat: walk.to.lat, lon: walk.to.lon), train: ride.mode == Mode.train),
              let start = parseDate(ride.from.time), let end = parseDate(j.arrivalTime) else { return j }
        var out = j
        out.legs.removeFirst()
        out.departureTime = ride.from.time
        out.durationMinutes = Int(end.timeIntervalSince(start) / 60)
        return out
    }
}
