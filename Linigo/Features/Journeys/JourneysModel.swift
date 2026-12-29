import Foundation
import Observation

/// Lieu d'un itinéraire : arrêt (id linigo) ou position libre (« lat,lon »).
struct Place: Hashable {
    let id: String
    let name: String
    var detail: String? = nil
}

struct Suggestion: Hashable {
    let place: Place
    let isAddress: Bool
    var operators: [String] = []
}

enum JStatus { case idle, loading, more, error, tooFar, pick, same, noResult }

func coords(_ lat: Double, _ lon: Double) -> String { String(format: "%.5f,%.5f", lat, lon) }

/// Planificateur d'itinéraires : départ, arrivée, réseaux, heure ; trajets plus tard ou plus tôt.
@Observable
@MainActor
final class JourneysModel {
    var from: Place?
    var to: Place?
    var fromText = ""
    var toText = ""
    /// Champ en cours de saisie : 0 = départ, 1 = arrivée
    var editing: Int?
    var suggestions: [Suggestion] = []
    var arriveBy = false
    var networks: Set<String> = []
    /// nil = maintenant
    var time: Date?
    var data: JourneysResponse?
    var status: JStatus = .idle
    var locating = false
    var geoDenied = false
    var expanded: String?

    private var searchTask: Task<Void, Never>?
    /// Ma position telle qu'envoyée à l'API (« lat,lon »), et sa précision en mètres
    private var here: (id: String, at: LatLon, accuracy: Double)?
    private var suggestTask: Task<Void, Never>?

    func edit(_ field: Int?, _ text: String? = nil) {
        switch field {
        case 0:
            editing = 0
            if let text { fromText = text }
        case 1:
            editing = 1
            if let text { toText = text }
        default:
            editing = nil
            suggestions = []
        }
        let q = (field == 0 ? fromText : field == 1 ? toText : "").trimmingCharacters(in: .whitespaces)
        suggestTask?.cancel()
        guard field != nil, q.count >= 2 else {
            suggestions = []
            return
        }
        suggestTask = Task {
            try? await Task.sleep(nanoseconds: 200_000_000)
            if Task.isCancelled { return }
            // Arrêts (y compris gares étrangères) puis adresses, comme le site
            let stops = ((try? await Api.shared.searchStops(q, limit: 6, journey: true)) ?? [])
                .map { Suggestion(place: Place(id: $0.id, name: $0.name, detail: $0.city), isAddress: false, operators: $0.operators ?? []) }
            var addresses: [Suggestion] = []
            if q.count >= 3 {
                let found = (try? await Api.shared.geocode(q)) ?? []
                addresses = found.prefix(4).map { Suggestion(place: Place(id: coords($0.lat, $0.lon), name: $0.label, detail: $0.detail), isAddress: true) }
            }
            if Task.isCancelled { return }
            suggestions = stops + addresses
        }
    }

    func pick(_ s: Suggestion) {
        if editing == 0 {
            from = s.place
            fromText = s.place.name
        } else {
            to = s.place
            toText = s.place.name
        }
        editing = nil
        suggestions = []
        maybeSearch()
    }

    func swap() {
        (from, to) = (to, from)
        (fromText, toText) = (toText, fromText)
        maybeSearch()
    }

    func use(_ trip: SavedTrip) {
        from = Place(id: trip.from, name: trip.fromName)
        to = Place(id: trip.to, name: trip.toName)
        fromText = trip.fromName
        toText = trip.toName
        search()
    }

    /// Itinéraire jusqu'à ce lieu ; le départ reste à choisir, sauf si l'écran donne ma position
    func goTo(_ place: Place) {
        from = nil
        fromText = ""
        to = place
        toText = place.name
        editing = nil
        suggestions = []
        data = nil
        status = .idle
    }

    /// Lieux donnés directement (captures du CI)
    func set(from f: Place, to t: Place) {
        from = f
        to = t
        fromText = f.name
        toText = t.name
        search()
    }

    func toggleSaved() {
        guard let from, let to else { return }
        Store.shared.toggleTrip(SavedTrip(from: from.id, fromName: from.name, to: to.id, toName: to.name))
    }

    func myPosition(_ field: Int) {
        Task {
            locating = true
            geoDenied = false
            guard let loc = await LocationProvider.shared.current() else {
                locating = false
                geoDenied = true
                return
            }
            let me = LatLon(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude)
            // Déjà dans une gare : on part d'elle, sans marche ; ailleurs, de la position
            let near = try? await Api.shared.nearestStop(lat: me.lat, lon: me.lon)
            let station = near.flatMap { AtStop.inStation(me, loc.horizontalAccuracy, $0) ? $0 : nil }
            let id = coords(me.lat, me.lon)
            here = (id, me, loc.horizontalAccuracy)
            let place = station.map { Place(id: $0.id, name: $0.name) } ?? Place(id: id, name: t("journeys.myPosition"))
            if field == 0 {
                from = place
                fromText = place.name
            } else {
                to = place
                toText = place.name
            }
            locating = false
            editing = nil
            suggestions = []
            maybeSearch()
        }
    }

    func setArriveBy(_ on: Bool) {
        arriveBy = on
        maybeSearch()
    }

    func setTime(_ d: Date?) {
        time = d
        maybeSearch()
    }

    func setNetworks(_ n: Set<String>) {
        networks = n
        maybeSearch()
    }

    func expand(_ id: String) { expanded = expanded == id ? nil : id }

    private func maybeSearch() {
        if from != nil && to != nil { search() }
    }

    func search() {
        guard let from, let to else {
            status = .pick
            return
        }
        if from.id == to.id {
            status = .same
            return
        }
        let at = isoString(time ?? Date())
        load(departAfter: arriveBy ? nil : at, arriveBefore: arriveBy ? at : nil, append: nil)
    }

    /// Trajets plus tard (départ) ou plus tôt (arrivée avant).
    func more() {
        guard let d = data else { return }
        if arriveBy {
            if let e = d.earlierArriveBefore { load(departAfter: nil, arriveBefore: e, append: "earlier") }
        } else if let n = d.nextDepartureAfter {
            load(departAfter: n, arriveBefore: nil, append: "later")
        }
    }

    private func load(departAfter: String?, arriveBefore: String?, append: String?) {
        guard let from, let to else { return }
        searchTask?.cancel()
        let ops = networks.isEmpty ? nil : FILTER_OPERATORS.filter { networks.contains($0) }.map(operatorsOf).joined(separator: ",")
        status = append != nil ? .more : .loading
        if append == nil { data = nil }
        searchTask = Task {
            do {
                var r = try await Api.shared.journeys(from: from.id, to: to.id, departAfter: departAfter, arriveBefore: arriveBefore, operators: ops)
                if Task.isCancelled { return }
                if let here, here.id == from.id {
                    r.journeys = r.journeys.map { AtStop.withoutWalk($0, here.at, here.accuracy) }
                }
                if let append, let old = data {
                    let all = append == "earlier" ? r.journeys + old.journeys : old.journeys + r.journeys
                    var seen = Set<String>()
                    r.journeys = all.filter { seen.insert($0.id).inserted }
                    if append == "earlier" { r.nextDepartureAfter = old.nextDepartureAfter }
                }
                data = r
                status = r.journeys.isEmpty ? .noResult : .idle
            } catch {
                if Task.isCancelled { return }
                switch (error as? ApiError)?.code ?? "" {
                case "same_place": status = .same
                case "unknown_place", "too_far": status = .tooFar
                default: status = .error
                }
            }
        }
    }
}
