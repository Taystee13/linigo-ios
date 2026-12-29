import Foundation
import Observation

/// Toutes les lignes belges, lues une fois par langue : l'API n'en renvoie que six par recherche, sans savoir où l'on est.
@MainActor
enum LineCatalogue {
    private static var lines: [LineSummary] = []
    private static var lang = ""
    private static var task: Task<[LineSummary], Never>?

    static func load() async -> [LineSummary]? {
        if lang != appLang {
            lang = appLang
            lines = []
            task = nil
        }
        if !lines.isEmpty { return lines }
        let asked = lang
        let t = task ?? Task { (try? await Api.shared.lines()) ?? [] }
        task = t
        let found = await t.value
        guard asked == lang else { return nil }
        // Échec : redemandé à la prochaine ouverture
        task = nil
        lines = found
        return found.isEmpty ? nil : found
    }
}

/// Position déjà autorisée seulement (jamais demandée ici, jamais envoyée) : elle classe les résultats.
@MainActor
func hereIfAllowed() async -> LatLon? {
    guard LocationProvider.shared.hasPermission, let l = await LocationProvider.shared.current() else { return nil }
    return LatLon(lat: l.coordinate.latitude, lon: l.coordinate.longitude)
}

/// Recherche unifiée, comme la page Rechercher du site : un arrêt ou une gare, une ligne, une adresse (`/v1/search`),
/// et en plus un train par son numéro.
@Observable
@MainActor
final class SearchModel {
    private(set) var query = ""
    /// Réponse de l'API, classée autour du voyageur (nil : rien de cherché, ou première réponse attendue)
    private(set) var results: SearchResponse?
    /// Train du jour trouvé par son numéro (« IC 2436 », « 2436 »)
    private(set) var train: TrainDetailResponse?
    private(set) var loading = false
    private(set) var failed = false
    /// D'autres lignes que celles montrées répondent au texte
    private(set) var moreLines = false

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var here: LatLon?
    @ObservationIgnored private var catalogue: [LineSummary]?

    /// Attente après la dernière frappe, comme sur le site
    private static let debounce: UInt64 = 180_000_000
    private static let maxStops = 6
    private static let maxLines = 8

    var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var count: Int {
        (results.map { $0.stops.count + $0.lines.count + $0.addresses.count } ?? 0) + (train == nil ? 0 : 1)
    }

    /// Écran affiché : catalogue des lignes et position (si elle est autorisée), pour classer les résultats.
    func onShown() {
        if catalogue == nil {
            Task {
                catalogue = await LineCatalogue.load()
                if catalogue != nil && results != nil { retry() }
            }
        }
        Task {
            guard let l = await hereIfAllowed() else { return }
            let moved = here.map { Proximity.km($0, l.lat, l.lon) > 2 } ?? true
            here = l
            if moved && results != nil { retry() }
        }
    }

    func setQuery(_ q: String) {
        let changed = q.trimmingCharacters(in: .whitespaces) != query.trimmingCharacters(in: .whitespaces)
        query = q
        if changed { search(wait: Self.debounce) }
    }

    /// Réseau revenu après un échec, ou position connue : même texte, nouvelle réponse
    func retry() { search(wait: 0) }

    /// Une réponse dépassée est annulée : seule celle du dernier texte tapé s'affiche.
    private func search(wait: UInt64) {
        task?.cancel()
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else {
            results = nil
            train = nil
            loading = false
            failed = false
            moreLines = false
            return
        }
        loading = true
        task = Task {
            if wait > 0 { try? await Task.sleep(nanoseconds: wait) }
            if Task.isCancelled { return }
            let at = here
            async let trainFound = Self.findTrain(q)
            // Position connue : large choix d'arrêts, pour y trouver ceux d'ici (elle n'est pas envoyée)
            async let wide = Self.wideStops(q, wanted: at != nil)
            do {
                let found = try await Api.shared.search(q)
                let stops = await wide ?? found.stops
                if Task.isCancelled { return }
                let lines = catalogue.map { SearchRules.matchLines($0, q, here: at) } ?? found.lines
                results = SearchResponse(
                    stops: Array(Proximity.stops(stops, q, at).prefix(Self.maxStops)),
                    lines: Array(lines.prefix(Self.maxLines)),
                    addresses: Proximity.addresses(found.addresses, at)
                )
                moreLines = lines.count > Self.maxLines
                failed = false
            } catch {
                if Task.isCancelled { return }
                results = nil
                failed = true
            }
            // Le train, plus lent, complète la liste sans la retarder ; celui d'un autre numéro est retiré
            train = nil
            let tr = await trainFound
            if Task.isCancelled { return }
            train = tr
            loading = false
        }
    }

    private static func findTrain(_ q: String) async -> TrainDetailResponse? {
        guard let ref = SearchRules.trainRef(q), let d = try? await Api.shared.train(ref, date: nil, stop: nil) else { return nil }
        return d.train.operator_ != "tec" && d.train.mode == Mode.train ? d : nil
    }

    private static func wideStops(_ q: String, wanted: Bool) async -> [Stop]? {
        wanted ? try? await Api.shared.searchStops(q, limit: 100) : nil
    }
}
