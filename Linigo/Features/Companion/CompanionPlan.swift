import Foundation

/// Lieu d'une étape : arrêt (identifiant, quai) ou adresse.
struct PlanPlace: Codable, Hashable {
    let name: String
    var lat: Double? = nil
    var lon: Double? = nil
    var stopId: String? = nil
    var platform: String? = nil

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
    var deadline: String? = nil
    /// Véhicule suivant, pour le texte (« Bus 4 à 12:34 »)
    var nextLine: LineInfo? = nil
    var nextMode: String? = nil
}

/// En bus, tram, métro ou train, de la montée à la descente.
struct PlanRide: Codable, Hashable {
    var ref: String
    var date: Int?
    let board: PlanPlace
    let alight: PlanPlace
    let mode: String
    var line: LineInfo? = nil
    var headsign = ""
    var departure: String? = nil
    var arrival: String? = nil
    /// Index de la descente dans la course, s'il est déjà connu (choisi sur la page Course)
    var alightIndex: Int? = nil
    /// Même véhicule que l'étape précédente : on reste à bord
    var staySeated = false
    /// Arrêts jusqu'à la descente (0 : inconnu)
    var stops = 0
}

enum PlanLeg: Codable, Hashable {
    case walk(PlanWalk)
    case ride(PlanRide)

    var walk: PlanWalk? {
        if case .walk(let w) = self { return w }
        return nil
    }

    var ride: PlanRide? {
        if case .ride(let r) = self { return r }
        return nil
    }
}

/// Trajet suivi (CompanionPlan.kt d'Android) : étapes, étape en cours ; gardé sur le téléphone pour reprendre après la
/// fermeture de l'app.
struct CompanionPlan: Codable, Hashable {
    var legs: [PlanLeg]
    var startedAt = Date()
    /// Destination finale (adresse ou arrêt)
    var destination: String? = nil
    var current = 0
    /// Montée confirmée dans le véhicule de l'étape en cours
    var boarded = false

    func leg(_ i: Int) -> PlanLeg? { legs.indices.contains(i) ? legs[i] : nil }
    var currentLeg: PlanLeg? { leg(current) }
    var nextRide: PlanRide? { leg(current + 1)?.ride }
    var rides: [PlanRide] { legs.compactMap(\.ride) }

    /// Véhicule de l'étape en cours ou, à pied, le prochain : visage du compagnon
    var faceMode: String? { (legs.dropFirst(current).compactMap(\.ride).first ?? rides.last)?.mode }

    /// Depuis la page d'une course : attente à l'arrêt de montée, puis la course jusqu'à la descente.
    /// Lancé depuis un départ (À proximité, page d'un arrêt) : on est déjà à l'arrêt, pas de marche.
    static func forCourse(_ d: TrainDetailResponse, board: Int, alight: Int, date: Int?) -> CompanionPlan? {
        guard d.stops.indices.contains(board), d.stops.indices.contains(alight) else { return nil }
        let b = d.stops[board], a = d.stops[alight]
        let ride = PlanRide(
            ref: d.train.ref, date: date ?? d.train.serviceDate,
            board: PlanPlace(name: b.name, lat: b.lat, lon: b.lon, stopId: b.stopId, platform: b.platform),
            alight: PlanPlace(name: a.name, lat: a.lat, lon: a.lon, stopId: a.stopId, platform: a.platform),
            mode: d.train.mode, line: d.train.line, headsign: d.train.headsign,
            departure: b.estimatedDeparture ?? b.scheduledDeparture ?? b.estimatedArrival ?? b.scheduledArrival,
            arrival: a.estimatedArrival ?? a.scheduledArrival,
            alightIndex: alight, stops: max(0, alight - board)
        )
        return CompanionPlan(legs: [.ride(ride)], destination: a.name)
    }

    /// Depuis un itinéraire : chaque marche et chaque course ; une marche ajoutée avant la première montée (depuis ma
    /// position) et à chaque correspondance sur place (quai, horaire du véhicule suivant).
    static func forJourney(_ j: Journey, destination: String?) -> CompanionPlan? {
        var out: [PlanLeg] = []
        for (i, leg) in j.legs.enumerated() {
            switch leg {
            case .walk(let w):
                let next = j.legs.dropFirst(i + 1).compactMap(\.ride).first
                let platform = next.flatMap { $0.from.place.stopId == w.to.stopId ? $0.from.platform : nil }
                out.append(.walk(PlanWalk(
                    to: PlanPlace(name: w.to.name, lat: w.to.lat, lon: w.to.lon, stopId: w.to.stopId, platform: platform),
                    meters: w.distanceMeters ?? 0, deadline: next?.from.time, nextLine: next?.line, nextMode: next?.mode
                )))
            case .ride(let r):
                guard let train = r.train else { return nil }
                let place = { (c: JourneyCall) in
                    PlanPlace(name: c.place.name, lat: c.place.lat, lon: c.place.lon, stopId: c.place.stopId, platform: c.platform)
                }
                // Pas de marche juste avant (départ d'un arrêt, correspondance sur place) : on en ajoute une
                if r.staySeated != true && out.last?.walk == nil {
                    out.append(.walk(PlanWalk(to: place(r.from), deadline: r.from.time, nextLine: r.line, nextMode: r.mode)))
                }
                out.append(.ride(PlanRide(
                    ref: train.ref, date: train.serviceDate, board: place(r.from), alight: place(r.to), mode: r.mode, line: r.line,
                    headsign: r.headsign, departure: r.from.time, arrival: r.to.time, staySeated: r.staySeated == true,
                    stops: (r.intermediate?.count ?? 0) + 1
                )))
            }
        }
        return out.isEmpty ? nil : CompanionPlan(legs: out, destination: destination)
    }

    // MARK: Heures

    /// Mètres à pied avant le premier véhicule (`estimate` : distance estimée quand l'itinéraire ne la donne pas)
    private func walkBefore(_ estimate: Int?) -> Int {
        let known = legs.prefix { $0.ride == nil }.compactMap(\.walk).reduce(0) { $0 + $1.meters }
        return known == 0 ? estimate ?? 0 : known
    }

    /// Heure de départ conseillée : premier véhicule, moins la marche jusqu'à l'arrêt et la marge. nil si l'on y est déjà.
    func leaveAt(_ estimate: Int? = nil) -> Date? {
        guard legs.first?.walk != nil, let dep = parseDate(rides.first?.departure) else { return nil }
        return dep.addingTimeInterval(-(Double(walkBefore(estimate)) / WalkGuide.speed + WalkGuide.leaveMargin))
    }

    func start(_ estimate: Int? = nil) -> Date? { leaveAt(estimate) ?? parseDate(rides.first?.departure) }

    var end: Date? {
        guard let i = legs.lastIndex(where: { $0.ride != nil }), let arrival = parseDate(legs[i].ride?.arrival) else { return nil }
        let tail = legs.dropFirst(i + 1).compactMap(\.walk).reduce(0) { $0 + $1.meters }
        return arrival.addingTimeInterval(Double(tail) / WalkGuide.speed)
    }
}

extension AtStop {
    /// Même règle pour le guidage, où une marche précède toujours la première montée.
    static func withoutWalk(_ plan: CompanionPlan, _ me: LatLon, _ accuracy: Double) -> CompanionPlan {
        guard let target = plan.leg(0)?.walk?.to.latLon, let ride = plan.leg(1)?.ride,
              at(me, accuracy, target, train: ride.mode == Mode.train) else { return plan }
        var out = plan
        out.legs.removeFirst()
        return out
    }
}
