import Foundation
import MapKit
import Observation

/// Course ouverte sur la carte : tracé, arrêts, véhicule
struct MapTrip {
    let ref: String
    let date: Int?
    let stopId: String?
    var detail: TrainDetailResponse?
    var shape: [CLLocationCoordinate2D]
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
    var locating = false
    var geoDenied = false
    /// Région gardée : au retour sur l'onglet, même endroit
    var region: MKCoordinateRegion?

    @ObservationIgnored private var areaTask: Task<Void, Never>?
    @ObservationIgnored private var boardTask: Task<Void, Never>?
    @ObservationIgnored private var tripTask: Task<Void, Never>?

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
        board = nil
        boardError = false
        guard let p else { return }
        boardTask = Task {
            while !Task.isCancelled {
                do {
                    let d = try await Api.shared.departures(p.id, limit: 8, operators: nil, quay: p.quay)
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

    /// Ouvre la course sur la carte : tracé, arrêts, véhicule (relu toutes les 20 s)
    func openTrip(ref: String, date: Int?, stopId: String?) {
        tripTask?.cancel()
        trip = MapTrip(ref: ref, date: date, stopId: stopId, detail: CourseCache.get(CourseCache.key(ref, date, stopId)), shape: [])
        tripTask = Task {
            let shape = ((try? await Api.shared.trainShape(ref, date: date))?.coordinates ?? [])
                .compactMap { c in c.count >= 2 ? CLLocationCoordinate2D(latitude: c[1], longitude: c[0]) : nil }
            if Task.isCancelled { return }
            trip?.shape = shape
            while !Task.isCancelled {
                if let d = try? await Api.shared.train(ref, date: date, stop: stopId), !Task.isCancelled {
                    trip?.detail = d
                }
                try? await Task.sleep(nanoseconds: 20_000_000_000)
            }
        }
    }

    func closeTrip() {
        tripTask?.cancel()
        trip = nil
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

/// Position du véhicule : GPS de l'opérateur s'il existe, sinon estimée d'après l'horaire entre le
/// dernier arrêt passé et le suivant (comme le site quand il n'y a pas de GPS).
func vehicleCoordinate(_ d: TrainDetailResponse, now: Date = Date()) -> (CLLocationCoordinate2D, gps: Bool)? {
    if let v = d.vehiclePosition { return (CLLocationCoordinate2D(latitude: v.lat, longitude: v.lon), true) }
    let stops = d.stops
    guard d.progress != "finished", d.progress != "cancelled",
          let last = stops.lastIndex(where: { $0.isPassed }) else { return nil }
    guard let next = stops[(last + 1)...].firstIndex(where: { $0.lat != nil && !$0.isSkipped }),
          let la = stops[last].lat, let lo = stops[last].lon, let nla = stops[next].lat, let nlo = stops[next].lon else {
        if let la = stops[last].lat, let lo = stops[last].lon { return (CLLocationCoordinate2D(latitude: la, longitude: lo), false) }
        return nil
    }
    let dep = parseDate(stops[last].estimatedDeparture ?? stops[last].scheduledDeparture)
    let arr = parseDate(stops[next].estimatedArrival ?? stops[next].scheduledArrival)
    var f = 0.0
    if let dep, let arr, arr > dep { f = min(1, max(0, now.timeIntervalSince(dep) / arr.timeIntervalSince(dep))) }
    return (CLLocationCoordinate2D(latitude: la + (nla - la) * f, longitude: lo + (nlo - lo) * f), false)
}
