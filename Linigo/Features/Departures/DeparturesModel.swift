import Foundation
import Observation

enum GeoStatus { case searching, denied, unavailable }

/// Prochains départs d'un arrêt (departures-explorer.tsx) : arrêt le plus proche au lancement, recherche,
/// direct poussé par le flux continu, repli sur nextRefreshAt si le flux se tait.
@Observable
@MainActor
final class DeparturesModel {
    static let limit = 10

    var stopId: String?
    var stopName: String?
    var data: DeparturesResponse?
    var detail: StopDetailResponse?
    var error = false
    var geo: GeoStatus?
    /// La position vient de choisir l'arrêt le plus proche
    var nearestByGps = false
    var nearestMeters: Int?
    var refreshing = false
    /// Réseaux choisis sur les logos ; vide = tous
    var operatorFilter: Set<String> = []

    // Recherche d'un autre arrêt
    var query = ""
    var suggestions: [Stop] = []
    var searching = false

    /// L'arrêt affiché a été choisi par l'app (position), pas par le voyageur
    private var automatic = true
    private var started = false
    private var paused = false
    private var loadTask: Task<Void, Never>?
    private var liveTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var lastUpdate = Date.distantPast

    /// Premier affichage : arrêt imposé (page d'un arrêt), arrêt favori choisi dans les réglages,
    /// ou arrêt le plus proche.
    func start(fixedId: String?, fixedName: String?) {
        if started { return }
        started = true
        if let fixedId {
            pick(fixedId, fixedName)
        } else if let home = AppSettings.shared.homeStop {
            // Réglage « Arrêt favori » : cet arrêt à l'ouverture, sans suivre la position
            automatic = false
            select(home.id, home.name)
        } else {
            aroundMe(auto: true)
        }
    }

    /// Retour au premier plan : données relues, position relue si l'arrêt n'a pas été choisi par le voyageur.
    func onForeground() {
        if paused {
            paused = false
            if stopId != nil { reload(withDetail: -lastUpdate.timeIntervalSinceNow > 300) }
        }
        if started && automatic && LocationProvider.shared.hasPermission && geo != .searching { aroundMe(auto: true) }
    }

    /// Arrière-plan : direct et relecture coupés.
    func onBackground() {
        guard loadTask != nil || liveTask != nil else { return }
        paused = true
        loadTask?.cancel(); loadTask = nil
        liveTask?.cancel(); liveTask = nil
        refreshing = false
    }

    /// Tirer vers le bas : relecture immédiate.
    func refresh() async {
        guard let id = stopId else { return }
        async let d: Void = loadDetail(id)
        await fetch(id)
        await d
    }

    func aroundMe(auto: Bool = false) {
        if !auto { automatic = true }
        Task {
            let loc = LocationProvider.shared
            if !auto || stopId == nil { geo = .searching }
            guard await loc.requestPermission() else {
                geo = auto ? nil : .denied
                if auto { showFirstSaved() }
                return
            }
            guard let here = await loc.current() else {
                geo = auto ? nil : .unavailable
                if auto { showFirstSaved() }
                return
            }
            guard let nearest = try? await Api.shared.nearestStop(lat: here.coordinate.latitude, lon: here.coordinate.longitude) else {
                geo = auto ? nil : .unavailable
                return
            }
            guard automatic else { geo = nil; return }
            let m = meters(here, nearest.lat, nearest.lon)
            geo = nil
            if nearest.id == stopId {
                // Même arrêt qu'affiché : seulement la distance
                nearestByGps = true
                nearestMeters = m
                return
            }
            select(nearest.id, nearest.name, fromGps: true, meters: m)
        }
    }

    private func showFirstSaved() {
        guard stopId == nil else { return }
        let s = Store.shared
        if let first = s.favoriteStops.first ?? s.recent.first { select(first.id, first.name) }
    }

    func setQuery(_ q: String) {
        query = q
        searchTask?.cancel()
        let text = q.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2 else {
            suggestions = []
            searching = false
            return
        }
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 180_000_000)
            if Task.isCancelled { return }
            searching = true
            let found = (try? await Api.shared.searchStops(text, limit: 8)) ?? []
            if Task.isCancelled { return }
            suggestions = found
            searching = false
        }
    }

    /// Arrêt choisi par le voyageur (recherche, favori, récent) : l'app ne le remplace plus par la position.
    func pick(_ id: String, _ name: String?) {
        automatic = false
        select(id, name)
    }

    private func select(_ id: String, _ name: String?, fromGps: Bool = false, meters: Int? = nil) {
        stopId = id
        stopName = name
        data = nil
        detail = nil
        error = false
        query = ""
        suggestions = []
        nearestByGps = fromGps
        nearestMeters = meters
        operatorFilter = []
        Store.shared.remember(SavedStop(id: id, name: name ?? id))
        reload(withDetail: true)
    }

    /// Filtre par réseaux : l'API renvoie les prochains départs de ces seuls réseaux (toujours 10).
    func setFilter(_ f: Set<String>) {
        guard f != operatorFilter else { return }
        operatorFilter = f
        reload(withDetail: false)
    }

    func toggleFavorite() {
        guard let id = stopId else { return }
        Store.shared.toggleFavorite(SavedStop(id: id, name: data?.stop.name ?? stopName ?? id))
    }

    func retry() { reload(withDetail: detail == nil) }

    private func reload(withDetail: Bool) {
        guard let id = stopId else { return }
        loadTask?.cancel()
        liveTask?.cancel()
        loadTask = Task {
            if withDetail { Task { await loadDetail(id) } }
            // Boucle de secours : relit à l'heure annoncée de la prochaine version du temps réel,
            // ou au plus tard toutes les 30 s si le flux continu ne pousse rien.
            while !Task.isCancelled {
                await fetch(id)
                // Fiche de l'arrêt (services, perturbations) manquée, par exemple pendant que l'API recharge
                // les horaires après un redémarrage : relue à chaque tour jusqu'à l'avoir
                if detail == nil, stopId == id { await loadDetail(id) }
                let next = parseDate(data?.nextRefreshAt)?.timeIntervalSinceNow ?? 20
                try? await Task.sleep(nanoseconds: UInt64(min(30, max(8, next)) * 1_000_000_000))
                while !Task.isCancelled && -lastUpdate.timeIntervalSinceNow < 25 {
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                }
            }
        }
        // Le flux continu ne sait pas filtrer par réseau : avec un filtre, seule la relecture sert
        if operatorFilter.isEmpty {
            liveTask = Task {
                for await ev in Api.shared.live([("stops", id), ("limit", Self.limit)]) {
                    if Task.isCancelled { break }
                    guard ev.type == "departures",
                          let d = try? Api.shared.decoder.decode(DeparturesResponse.self, from: ev.data),
                          stopId == id else { continue }
                    lastUpdate = Date()
                    data = d
                    error = false
                }
            }
        }
    }

    private func loadDetail(_ id: String) async {
        if let d = try? await Api.shared.stop(id), stopId == id {
            detail = d
            if stopName == nil { stopName = d.stop.name }
        }
    }

    private func fetch(_ id: String) async {
        let filter = operatorFilter
        let ops = filter.isEmpty ? nil : FILTER_OPERATORS.filter { filter.contains($0) }.map(operatorsOf).joined(separator: ",")
        do {
            let d = try await Api.shared.departures(id, limit: Self.limit, operators: ops)
            // Réponse d'un filtre ou d'un arrêt déjà quitté : ignorée
            guard operatorFilter == filter, stopId == id else { return }
            lastUpdate = Date()
            data = d
            error = false
            if stopName == nil { stopName = d.stop.name }
        } catch {
            if Task.isCancelled { return }
            self.error = data == nil
        }
        refreshing = false
    }
}
