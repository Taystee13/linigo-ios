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
            let name = t("journeys.myPosition")
            let place = Place(id: coords(loc.coordinate.latitude, loc.coordinate.longitude), name: name)
            if field == 0 {
                from = place
                fromText = name
            } else {
                to = place
                toText = name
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

/// Recherche par ligne : numéro de bus, tram ou métro (catalogue des lignes), ou numéro de train.
@Observable
@MainActor
final class LineSearchModel {
    var query = ""
    var networks: Set<String> = []
    var lines: [LineSummary]?
    var linesError = false
    var train: TrainDetailResponse?

    private var trainTask: Task<Void, Never>?
    private var loading = false

    func load() {
        guard lines == nil, !loading else { return }
        loading = true
        Task {
            do {
                lines = try await Api.shared.lines()
                linesError = false
            } catch {
                linesError = lines == nil
            }
            loading = false
        }
    }

    func setQuery(_ q: String) {
        query = q
        trainTask?.cancel()
        let ref = q.filter { !$0.isWhitespace }
        // Numéro de train : lettres facultatives (IC, S, L, P…) puis au moins trois chiffres
        guard ref.range(of: "^[A-Za-z]{0,4}[0-9]{3,6}$", options: .regularExpression) != nil else {
            train = nil
            return
        }
        trainTask = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            if Task.isCancelled { return }
            let found = try? await Api.shared.train(ref, date: nil, stop: nil)
            if Task.isCancelled { return }
            train = (found?.train.operator_ != "tec" && found?.train.mode == Mode.train) ? found : nil
        }
    }

    /// Lignes qui répondent : numéro exact d'abord, puis numéro qui commence pareil, puis nom ou direction.
    func matches() -> [LineSummary] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty, let lines else { return [] }
        let ranked: [(Int, LineSummary)] = lines.compactMap { l in
            guard networks.isEmpty || networks.contains(l.operator_) else { return nil }
            let n = l.shortName.lowercased()
            // « 82 » trouve aussi l'E82 : numéro sans ses lettres (express, rapide…)
            let digits = String(n.drop(while: { $0.isLetter }))
            if n == q || digits == q { return (0, l) }
            if n.hasPrefix(q) || digits.hasPrefix(q) { return (1, l) }
            if (l.longName ?? "").lowercased().contains(q) || (l.directions ?? []).contains(where: { $0.headsign.lowercased().contains(q) }) { return (2, l) }
            return nil
        }
        return ranked.sorted { a, b in
            if a.0 != b.0 { return a.0 < b.0 }
            if a.1.shortName.count != b.1.shortName.count { return a.1.shortName.count < b.1.shortName.count }
            return (a.1.trips ?? 0) > (b.1.trips ?? 0)
        }
        .prefix(60).map { $0.1 }
    }
}
