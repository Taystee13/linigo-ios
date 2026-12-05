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

/// Données gardées sur le téléphone seulement (comme le localStorage du site) : favoris et arrêts récents.
@Observable
final class Store {
    static let shared = Store()

    private(set) var favoriteStops: [SavedStop] = []
    private(set) var favoriteTrips: [SavedTrip] = []
    private(set) var recent: [SavedStop] = []

    private let defaults = UserDefaults.standard
    private static let maxFavorites = 30
    private static let maxRecent = 8

    private init() {
        favoriteStops = load("favoriteStops.v1") ?? []
        favoriteTrips = load("favoriteTrips.v1") ?? []
        recent = load("recent.v1") ?? []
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

    func clearRecent() {
        recent = []
        save("recent.v1", recent)
    }

    func remember(_ stop: SavedStop) {
        recent = Array(([stop] + recent.filter { $0.id != stop.id }).prefix(Self.maxRecent))
        save("recent.v1", recent)
    }
}
