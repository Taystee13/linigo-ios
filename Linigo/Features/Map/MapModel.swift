import Foundation
import MapKit
import SwiftUI
import UIKit
import Observation

/// Course ouverte sur la carte : tracé, arrêts, véhicule
struct MapTrip {
    let ref: String
    let date: Int?
    let stopId: String?
    var detail: TrainDetailResponse? { didSet { rebuild() } }
    var shape: [CLLocationCoordinate2D] { didSet { rebuild() } }
    /// Parcours mesuré (tracé réel, sinon arrêts reliés)
    private(set) var path: RoutePath?

    init(ref: String, date: Int?, stopId: String?, detail: TrainDetailResponse?, shape: [CLLocationCoordinate2D]) {
        self.ref = ref
        self.date = date
        self.stopId = stopId
        self.detail = detail
        self.shape = shape
        rebuild()
    }

    private mutating func rebuild() {
        guard let d = detail else { path = nil; return }
        let stopLine = d.stops.compactMap { s in s.lat.flatMap { la in s.lon.map { CLLocationCoordinate2D(latitude: la, longitude: $0) } } }
        path = RoutePath(line: shape.count >= 2 ? shape : stopLine, stops: d.stops)
    }

    /// Course roulante : véhicule à montrer (ni arrivée ni supprimée)
    var running: Bool { detail.map { $0.progress != "arrived" && $0.progress != "cancelled" } ?? false }
}

/// Carte des arrêts (MapViewModel.kt d'Android, stop-map.tsx du site) : arrêts de la zone affichée,
/// départs d'un quai, course et véhicule.
@Observable
@MainActor
final class MapModel {
    var stops: [MapPoint] = []
    var tooFar = false
    var selected: MapPoint?
    var board: DeparturesResponse?
    var boardError = false
    var trip: MapTrip?
    /// Véhicule affiché : distance (m) le long du parcours, rattrape sa cible en douceur
    var shown: Double?
    /// Limite déjà parcouru / reste du tracé, redessinée chaque seconde
    var cut: Double = 0
    var locating = false
    var geoDenied = false
    /// Région gardée : au retour sur l'onglet, même endroit
    var region: MKCoordinateRegion?
    /// Réseaux affichés (aucun = tous), comme le filtre du site ; les départs du quai ouvert suivent
    private(set) var operators: Set<String> = []

    func setOperators(_ ops: Set<String>) {
        guard ops != operators else { return }
        operators = ops
        if let p = selected { reloadBoard(p) }
    }

    /// Arrêts de la zone filtrés par réseau (trains internationaux rangés avec la SNCB)
    var visibleStops: [MapPoint] {
        operators.isEmpty ? stops : stops.filter { ($0.operators ?? []).contains { operators.contains(filterGroup($0)) } }
    }

    private var operatorsParam: String? {
        operators.isEmpty ? nil : FILTER_OPERATORS.filter { operators.contains($0) }.map(operatorsOf).joined(separator: ",")
    }

    @ObservationIgnored private var areaTask: Task<Void, Never>?
    @ObservationIgnored private var boardTask: Task<Void, Never>?
    @ObservationIgnored private var tripTask: Task<Void, Never>?
    @ObservationIgnored private var animTask: Task<Void, Never>?
    @ObservationIgnored private var liveTask: Task<Void, Never>?
    /// Dernière nouvelle de la course ouverte (flux ou relecture)
    @ObservationIgnored private var tripUpdate = Date.distantPast

    /// Namur, comme le site
    static let start = CLLocationCoordinate2D(latitude: 50.4673, longitude: 4.8719)

    func onArea(_ r: MKCoordinateRegion) {
        region = r
        // Au-delà d'un quartier, trop d'arrêts : on demande de rapprocher la carte (zoom 15 sur Android)
        if r.span.latitudeDelta > 0.03 {
            tooFar = true
            return
        }
        tooFar = false
        areaTask?.cancel()
        areaTask = Task {
            try? await Task.sleep(nanoseconds: 150_000_000)
            if Task.isCancelled { return }
            let c = r.center, s = r.span
            if let res = try? await Api.shared.mapStops(
                west: c.longitude - s.longitudeDelta / 2, south: c.latitude - s.latitudeDelta / 2,
                east: c.longitude + s.longitudeDelta / 2, north: c.latitude + s.latitudeDelta / 2
            ), !Task.isCancelled {
                stops = res.stops
            }
        }
    }

    func select(_ p: MapPoint?) {
        boardTask?.cancel()
        closeTrip()
        selected = p
        guard let p else {
            board = nil
            boardError = false
            return
        }
        reloadBoard(p)
    }

    /// Prochains départs du quai, relus toutes les 30 s
    private func reloadBoard(_ p: MapPoint) {
        boardTask?.cancel()
        board = nil
        boardError = false
        boardTask = Task {
            while !Task.isCancelled {
                do {
                    let d = try await Api.shared.departures(p.id, limit: 8, operators: operatorsParam, quay: p.quay)
                    if Task.isCancelled { return }
                    board = d
                    boardError = false
                    for tr in d.departures.prefix(4).compactMap(\.train) { CourseCache.prefetch(tr.ref, tr.serviceDate, p.id) }
                } catch {
                    if Task.isCancelled { return }
                    boardError = board == nil
                }
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }

    /// Ouvre la course sur la carte : tracé, arrêts, véhicule. Mises à jour poussées par le flux continu
    /// (comme la page d'une course) ; relecture de secours si le flux se tait plus de 70 s
    func openTrip(ref: String, date: Int?, stopId: String?) {
        tripTask?.cancel()
        liveTask?.cancel()
        trip = MapTrip(ref: ref, date: date, stopId: stopId, detail: CourseCache.get(CourseCache.key(ref, date, stopId)), shape: [])
        shown = nil
        cut = 0
        tripUpdate = .distantPast
        animate()
        let key = CourseCache.key(ref, date, stopId)
        let stream = [ref, date.map(String.init) ?? "", stopId ?? ""].joined(separator: "~").trimmingCharacters(in: CharacterSet(charactersIn: "~"))
        liveTask = Task {
            for await ev in Api.shared.live([("trains", stream)]) {
                if Task.isCancelled { break }
                guard ev.type == "train", let d = try? Api.shared.decoder.decode(TrainDetailResponse.self, from: ev.data),
                      trip?.ref == ref else { continue }
                tripUpdate = Date()
                CourseCache.put(key, d)
                trip?.detail = d
            }
        }
        tripTask = Task {
            let shape = ((try? await Api.shared.trainShape(ref, date: date))?.coordinates ?? [])
                .compactMap { c in c.count >= 2 ? CLLocationCoordinate2D(latitude: c[1], longitude: c[0]) : nil }
            if Task.isCancelled { return }
            trip?.shape = shape
            while !Task.isCancelled {
                if -tripUpdate.timeIntervalSinceNow > 70, let d = try? await Api.shared.train(ref, date: date, stop: stopId), !Task.isCancelled {
                    tripUpdate = Date()
                    trip?.detail = d
                }
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
    }

    func closeTrip() {
        tripTask?.cancel()
        liveTask?.cancel()
        animTask?.cancel()
        trip = nil
        shown = nil
    }

    /// Véhicule animé (comme le site) : il glisse le long du parcours vers sa position (GPS ou estimée),
    /// rattrape sa cible en ~1,5 s et ne recule pas pour un petit écart GPS (il attend plutôt que trembler)
    private func animate() {
        animTask?.cancel()
        animTask = Task {
            var last = Date()
            var lastCut = Date.distantPast
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                if Task.isCancelled { return }
                let now = Date()
                let dt = min(1, now.timeIntervalSince(last))
                last = now
                guard let t = trip, t.running, let path = t.path, let d = t.detail else {
                    if shown != nil { shown = nil }
                    continue
                }
                let target = path.target(d, now: now.timeIntervalSince1970)
                var s = shown ?? target
                if target > s || s - target > 40 { s += (target - s) * min(1, dt / 1.5) }
                // Chaque pas est animé sur sa durée : la carte fait glisser le véhicule entre deux pas
                // au lieu de le faire sauter (pas d'animation avec Réduire les animations)
                if shown == nil || UIAccessibility.isReduceMotionEnabled {
                    shown = s
                } else {
                    withAnimation(.linear(duration: 0.1)) { shown = s }
                }
                if now.timeIntervalSince(lastCut) >= 1 {
                    lastCut = now
                    cut = s
                }
            }
        }
    }

    /// Position de l'utilisateur, nil si refusée
    func locate() async -> CLLocationCoordinate2D? {
        locating = true
        geoDenied = false
        let l = await LocationProvider.shared.current()
        locating = false
        if l == nil { geoDenied = true }
        return l?.coordinate
    }
}
