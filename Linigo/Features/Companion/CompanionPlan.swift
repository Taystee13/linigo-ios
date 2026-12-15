import Foundation

/// Lieu d'une étape : arrêt (identifiant, quai) ou adresse.
struct PlanPlace: Codable, Hashable {
    let name: String
    var lat: Double?
    var lon: Double?
    var stopId: String?
    var platform: String?

    var latLon: LatLon? {
        guard let lat, let lon else { return nil }
        return LatLon(lat: lat, lon: lon)
    }
}

/// À pied jusqu'à un arrêt (montée, correspondance) ou jusqu'à la destination.
struct PlanWalk: Codable, Hashable {
    let to: PlanPlace
    /// Distance prévue par l'itinéraire (0 : correspondance sur place)
    var meters = 0
    /// Départ du véhicule suivant (ISO) : sert à la marge « x min d'avance »
    var deadline: String?
    /// Véhicule suivant, pour les textes (« Bus 4 à 12:34 »)
    var nextLine: LineInfo?
    var nextMode: String?
}

/// En bus, tram, métro ou train, de la montée à la descente.
struct PlanRide: Codable, Hashable {
    var ref: String
    var date: Int?
    let board: PlanPlace
    let alight: PlanPlace
    let mode: String
    var line: LineInfo?
    var headsign = ""
    var departure: String?
    var arrival: String?
    /// Index de la descente dans la course, s'il est déjà connu (choisi sur la page Course)
    var alightIndex: Int?
    /// Même véhicule que l'étape précédente : on reste à bord
    var staySeated = false
    /// Arrêts jusqu'à la descente (0 : inconnu)
    var stops = 0

    /// Index de l'arrêt de montée dans la course lue
    func boardIndex(in d: TrainDetailResponse) -> Int {
        d.stops.firstIndex { $0.isSelected } ?? d.stops.firstIndex { $0.stopId == board.stopId } ?? 0
    }

    /// Index de la descente : celui déjà connu, sinon même arrêt, même nom, puis l'arrêt le plus proche
    func alightIndex(in d: TrainDetailResponse, board: Int) -> Int {
        if let i = alightIndex, d.stops.indices.contains(i), i > board { return i }
        let after = d.stops.indices.filter { $0 > board }
        if let i = after.first(where: { d.stops[$0].stopId == alight.stopId }) { return i }
        if let i = after.first(where: { d.stops[$0].name.caseInsensitiveCompare(alight.name) == .orderedSame }) { return i }
        if let target = alight.latLon {
            let near = after.compactMap { i -> (Int, Double)? in
                guard let la = d.stops[i].lat, let lo = d.stops[i].lon else { return nil }
                return (i, RouteGeometry.distance(target, LatLon(lat: la, lon: lo)))
            }
            if let best = near.min(by: { $0.1 < $1.1 }) { return best.0 }
        }
        return max(0, d.stops.count - 1)
    }
}

/// Étape du trajet suivi par le compagnon.
enum PlanLeg: Codable, Hashable {
    case walk(PlanWalk)
    case ride(PlanRide)

    var ride: PlanRide? {
        if case .ride(let r) = self { return r }
        return nil
    }

    var walk: PlanWalk? {
        if case .walk(let w) = self { return w }
        return nil
    }
}

/// Trajet suivi (CompanionPlan.kt d'Android) : étapes et étape en cours ; gardé sur le téléphone pour
/// reprendre après la fermeture de l'app.
struct CompanionPlan: Codable, Hashable {
    var legs: [PlanLeg]
    let startedAt: Date
    /// Destination finale (adresse ou arrêt)
    var destination: String?
    var current = 0
    /// Montée confirmée dans le véhicule de l'étape en cours
    var boarded = false

    var currentLeg: PlanLeg? { leg(current) }
    var rides: [PlanRide] { legs.compactMap { $0.ride } }

    func leg(_ i: Int) -> PlanLeg? { legs.indices.contains(i) ? legs[i] : nil }

    /// Course de l'étape en cours, sinon de la prochaine étape en véhicule
    var nextRide: PlanRide? { legs.dropFirst(current).lazy.compactMap { $0.ride }.first }

    /// Depuis la page d'une course : on est déjà à l'arrêt, la course seule jusqu'à la descente
    static func forCourse(_ d: TrainDetailResponse, board boardIndex: Int, alight alightIndex: Int, date: Int?, stopId: String?) -> CompanionPlan? {
        guard d.stops.indices.contains(boardIndex), d.stops.indices.contains(alightIndex) else { return nil }
        let b = d.stops[boardIndex], a = d.stops[alightIndex]
        let ride = PlanRide(
            ref: d.train.ref, date: date ?? d.train.serviceDate,
            // Arrêt de la page (pôle compris) : la course est relue avec le même arrêt sélectionné
            board: PlanPlace(name: b.name, lat: b.lat, lon: b.lon, stopId: stopId ?? b.stopId, platform: b.platform),
            alight: PlanPlace(name: a.name, lat: a.lat, lon: a.lon, stopId: a.stopId, platform: a.platform),
            mode: d.train.mode, line: d.train.line, headsign: d.train.headsign,
            departure: b.estimatedDeparture ?? b.scheduledDeparture ?? b.estimatedArrival ?? b.scheduledArrival,
            arrival: a.estimatedArrival ?? a.scheduledArrival,
            alightIndex: alightIndex, stops: max(0, alightIndex - boardIndex)
        )
        return CompanionPlan(legs: [.ride(ride)], startedAt: Date(), destination: a.name)
    }

    /// Depuis un itinéraire : chaque marche et chaque course ; une marche est ajoutée avant la première montée
    /// (depuis ma position) et à chaque correspondance sur place (quai, horaire du véhicule suivant).
    static func forJourney(_ j: Journey, destination: String?) -> CompanionPlan? {
        var out: [PlanLeg] = []
        for (i, leg) in j.legs.enumerated() {
            switch leg {
            case .walk(let w):
                let next = j.legs.dropFirst(i + 1).compactMap { $0.ride }.first
                let platform = next.flatMap { $0.from.place.stopId == w.to.stopId ? $0.from.platform : nil }
                out.append(.walk(PlanWalk(
                    to: place(w.to, platform), meters: w.distanceMeters ?? 0,
                    deadline: next?.from.time, nextLine: next?.line, nextMode: next?.mode
                )))
            case .ride(let r):
                // Course sans référence : impossible à suivre
                guard let train = r.train else { return nil }
                let seated = r.staySeated == true
                if !seated && out.last?.walk == nil {
                    out.append(.walk(PlanWalk(to: place(r.from.place, r.from.platform), deadline: r.from.time, nextLine: r.line, nextMode: r.mode)))
                }
                out.append(.ride(PlanRide(
                    ref: train.ref, date: train.serviceDate,
                    board: place(r.from.place, r.from.platform), alight: place(r.to.place, r.to.platform),
                    mode: r.mode, line: r.line, headsign: r.headsign, departure: r.from.time, arrival: r.to.time,
                    staySeated: seated, stops: (r.intermediate?.count ?? 0) + 1
                )))
            }
        }
        return out.isEmpty ? nil : CompanionPlan(legs: out, startedAt: Date(), destination: destination)
    }

    private static func place(_ p: JourneyPlace, _ platform: String?) -> PlanPlace {
        PlanPlace(name: p.name, lat: p.lat, lon: p.lon, stopId: p.stopId, platform: platform)
    }
}
