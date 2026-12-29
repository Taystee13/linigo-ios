import Foundation
import Observation

struct SavedStop: Codable, Hashable {
    let id: String
    let name: String
}

/// Trajet favori : lieu de départ et d'arrivée (identifiant d'arrêt ou « lat,lon »).
struct SavedTrip: Codable, Hashable {
    let from: String
    let fromName: String
    let to: String
    let toName: String
}

/// Recherche récente de l'onglet Recherche : arrêt, ligne, train ou adresse (identifiant « lat,lon »).
struct RecentSearch: Codable, Hashable {
    let type: String
    let id: String
    let label: String
    var detail: String? = nil

    static let stop = "stop", line = "line", train = "train", address = "address"
}

/// Données gardées sur le téléphone seulement (comme le localStorage du site) : favoris, arrêts et recherches récents.
@Observable
final class Store {
    static let shared = Store()

    private(set) var favoriteStops: [SavedStop] = []
    private(set) var favoriteTrips: [SavedTrip] = []
    private(set) var recent: [SavedStop] = []
    private(set) var searches: [RecentSearch] = []

    private let defaults = UserDefaults.standard
    private static let maxFavorites = 30
    private static let maxRecent = 8
    private static let maxSearches = 6

    private init() {
        favoriteStops = load("favoriteStops.v1") ?? []
        favoriteTrips = load("favoriteTrips.v1") ?? []
        recent = load("recent.v1") ?? []
        searches = load("searches.v1") ?? []
    }

    private func load<T: Decodable>(_ key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func save<T: Encodable>(_ key: String, _ value: T) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    func isFavorite(_ id: String?) -> Bool { favoriteStops.contains { $0.id == id } }

    func toggleFavorite(_ stop: SavedStop) {
        if isFavorite(stop.id) {
            favoriteStops.removeAll { $0.id == stop.id }
        } else {
            favoriteStops = Array((favoriteStops + [stop]).suffix(Self.maxFavorites))
        }
        save("favoriteStops.v1", favoriteStops)
    }

    func isSaved(from: String?, to: String?) -> Bool { favoriteTrips.contains { $0.from == from && $0.to == to } }

    func toggleTrip(_ trip: SavedTrip) {
        if isSaved(from: trip.from, to: trip.to) {
            favoriteTrips.removeAll { $0.from == trip.from && $0.to == trip.to }
        } else {
            favoriteTrips = Array((favoriteTrips + [trip]).suffix(Self.maxFavorites))
        }
        save("favoriteTrips.v1", favoriteTrips)
    }

    /// Efface les arrêts récents et les recherches récentes
    func clearRecent() {
        recent = []
        searches = []
        save("recent.v1", recent)
        save("searches.v1", searches)
    }

    /// La dernière recherche en tête, sans doublon
    func rememberSearch(_ r: RecentSearch) {
        searches = Array(([r] + searches.filter { $0.type != r.type || $0.id != r.id }).prefix(Self.maxSearches))
        save("searches.v1", searches)
    }

    func remember(_ stop: SavedStop) {
        recent = Array(([stop] + recent.filter { $0.id != stop.id }).prefix(Self.maxRecent))
        save("recent.v1", recent)
    }
}
