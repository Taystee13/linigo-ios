import SwiftUI
import Observation

/// Pages ouvertes par-dessus un onglet
enum Route: Hashable {
    case course(ref: String, date: Int?, stop: String?)
    case stop(id: String, name: String)
    case line(slug: String)
    case journeys
    case lines(query: String)
    case traffic
    case settings
}

/// Onglet affiché et pile de pages de chaque onglet : la barre du bas garde l'onglet d'où l'on vient.
@Observable
final class Router {
    static let shared = Router()

    /// Onglets, dans l'ordre de la barre du bas
    static let nearbyTab = 0, searchTab = 1, companionTab = 2, mapTab = 3

    var tab = 0
    var nearby = NavigationPath()
    var search = NavigationPath()
    var companion = NavigationPath()
    var map = NavigationPath()
    /// Trajet enregistré touché dans Recherche : la page Itinéraires le cherche dès son ouverture
    @ObservationIgnored var pendingTrip: SavedTrip?
    /// Adresse trouvée dans Recherche : arrivée de l'itinéraire, au départ de ma position si elle est autorisée
    @ObservationIgnored var pendingDestination: Place?

    /// Ouvre une page dans l'onglet affiché
    func push(_ r: Route) {
        switch tab {
        case Self.searchTab: search.append(r)
        case Self.companionTab: companion.append(r)
        case Self.mapTab: map.append(r)
        default:
            tab = 0
            nearby.append(r)
        }
    }

    /// Onglet Compagnon, à sa première page
    func showCompanion() {
        companion = NavigationPath()
        tab = Self.companionTab
    }

    /// Itinéraires, au-dessus de l'onglet Recherche
    func planJourney() {
        search = NavigationPath()
        tab = Self.searchTab
        search.append(Route.journeys)
    }

    /// Retour à l'accueil, sans page ouverte (assistant relancé)
    func home() {
        nearby = NavigationPath()
        tab = Self.nearbyTab
    }

    /// Liens linigo://companion (Live Activity, alertes du guidage), linigo://course?ref=…&date=…&stop=… 
    /// et linigo://stop?id=…&name=… (widget)
    func open(_ url: URL) {
        guard url.scheme == "linigo", let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return }
        if url.host == "companion" {
            showCompanion()
            return
        }
        // Widget « Prochains départs » : l'arrêt s'ouvre dans À proximité
        if url.host == "stop", let id = items.first(where: { $0.name == "id" })?.value {
            tab = 0
            nearby = NavigationPath()
            nearby.append(Route.stop(id: id, name: items.first { $0.name == "name" }?.value ?? ""))
            return
        }
        guard url.host == "course", let ref = items.first(where: { $0.name == "ref" })?.value else { return }
        let date = items.first { $0.name == "date" }?.value.flatMap { Int($0) }
        let stop = items.first { $0.name == "stop" }?.value
        push(.course(ref: ref, date: date, stop: stop))
    }
}

/// Mémoire des courses déjà lues (préchargées depuis l'accueil) : la page s'ouvre sans attente.
@MainActor
enum CourseCache {
    private static var store: [String: (TrainDetailResponse, Date)] = [:]
    private static var inFlight: [String: Task<TrainDetailResponse?, Never>] = [:]

    static func key(_ ref: String, _ date: Int?, _ stop: String?) -> String { "\(ref)~\(date.map(String.init) ?? "")~\(stop ?? "")" }

    static func get(_ key: String) -> TrainDetailResponse? {
        guard let e = store[key], -e.1.timeIntervalSinceNow < 120 else { return nil }
        return e.0
    }

    static func put(_ key: String, _ d: TrainDetailResponse) {
        store[key] = (d, Date())
        if let c = d.composition { Illustrations.shared.warm(c) }
        if store.count > 40, let oldest = store.min(by: { $0.value.1 < $1.value.1 })?.key { store[oldest] = nil }
    }

    static func pending(_ key: String) -> Task<TrainDetailResponse?, Never>? { inFlight[key] }

    static func prefetch(_ ref: String, _ date: Int?, _ stop: String?) {
        let k = key(ref, date, stop)
        if get(k) != nil || inFlight[k] != nil { return }
        inFlight[k] = Task {
            let d = try? await Api.shared.train(ref, date: date, stop: stop)
            if let d { put(k, d) }
            inFlight[k] = nil
            return d
        }
    }
}

/* ── Transition « zoom » d'un départ vers sa course (iOS 18) ──────────────── */

private struct CourseZoomKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    /// Espace commun aux lignes de départ (source) et aux pages Course (destination)
    var courseZoom: Namespace.ID? {
        get { self[CourseZoomKey.self] }
        set { self[CourseZoomKey.self] = newValue }
    }
}

/// Identifiant de la transition : le même que celui de la page Course (référence, jour, arrêt)
func courseZoomId(_ ref: String, _ date: Int?, _ stop: String?) -> String { "\(ref)~\(date.map(String.init) ?? "")~\(stop ?? "")" }

private struct CourseZoomSource: ViewModifier {
    let id: String
    @Environment(\.courseZoom) private var ns

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), let ns {
            content.matchedTransitionSource(id: id, in: ns) { $0.clipShape(shapeMd) }
        } else {
            content
        }
    }
}

private struct CourseZoomDestination: ViewModifier {
    let id: String
    @Environment(\.courseZoom) private var ns

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), let ns {
            content.navigationTransition(.zoom(sourceID: id, in: ns))
        } else {
            content
        }
    }
}

extension View {
    /// Ligne de départ d'où la page Course s'ouvre en zoom (iOS 18 ; avant : glissement habituel)
    func courseZoomSource(_ id: String) -> some View { modifier(CourseZoomSource(id: id)) }
    /// Page Course ouverte en zoom depuis sa ligne de départ ; un geste vers le bas la referme
    func courseZoomDestination(_ id: String) -> some View { modifier(CourseZoomDestination(id: id)) }
}
