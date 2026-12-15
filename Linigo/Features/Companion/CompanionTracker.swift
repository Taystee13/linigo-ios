import Foundation

/// Position du téléphone telle que reçue du GPS.
struct Fix {
    let lat: Double
    let lon: Double
    /// Précision horizontale en mètres
    let accuracy: Double
    /// Vitesse mesurée par le GPS (m/s), si connue
    let speed: Double?
    let time: Date
}

enum Phase {
    /// Pas encore à bord : guidage à pied vers l'arrêt de montée
    case waiting
    /// À bord, en route
    case riding
    /// L'arrêt de descente est le prochain : demander l'arrêt, se préparer
    case nextIsYours
    /// Arrivée imminente (moins de ~45 s ou ~250 m)
    case getOffNow
    case arrived
    /// Le téléphone a dépassé l'arrêt de descente sans s'y arrêter
    case missed
    case cancelled
}

/// D'où vient la progression affichée : GPS du téléphone (préféré) ou données de l'API (secours).
enum Source { case phone, api }

struct CompanionProgress {
    var phase: Phase
    var source: Source
    /// Index (dans detail.stops) du prochain arrêt desservi
    var nextStop: Int?
    /// Arrêts restants jusqu'à la descente, celle-ci comprise
    var remaining: Int
    /// Distance restante jusqu'à la descente, le long du tracé (m), si le GPS est utilisable
    var metersLeft: Double?
    /// Secondes restantes estimées
    var secondsLeft: Int?
    /// Heure d'arrivée prévue à la descente
    var arrival: Date?
    /// Distance et cap à pied jusqu'à l'arrêt de montée (phase « waiting »)
    var walkMeters: Double?
    var walkBearing: Double?
}

/// Moteur du mode compagnon (CompanionTracker.kt d'Android). Le GPS du téléphone fait foi : le flux GPS
/// des opérateurs arrive avec 10 à 60 s de retard, trop tard pour descendre au bon arrêt. L'API reste la
/// référence pour ce que le téléphone ne voit pas : suppressions, arrêts non desservis, heures prévues,
/// et la progression quand le GPS est absent ou imprécis (tunnel, métro).
final class CompanionTracker {
    private(set) var detail: TrainDetailResponse
    let geometry: RouteGeometry
    let boardIndex: Int
    let alightIndex: Int

    private var stops: [TrainStop] { detail.stops }
    private var lastAlong: Double?
    private var lastFixTime: Date?
    private var smoothedSpeed = 0.0
    private(set) var boarded = false
    private var movingFixes = 0
    private var stillSince: Date?
    private var arrived = false
    private var missed = false
    private var lastGoodFix = Date.distantPast
    private var lastPhone: LatLon?
    private var lastPhoneTime = Date.distantPast

    /// Seuils réglés pour un bus urbain ; un train arrive plus vite, on prévient donc plus tôt
    private let getOffSeconds: Int
    private let getOffMeters: Double

    private static let maxAccuracy = 75.0
    private static let onRouteMeters = 60.0
    private static let atStopMeters = 30.0
    private static let boardSpeed = 4.0
    private static let passedMargin = 15.0
    private static let arriveMeters = 40.0
    private static let missedMeters = 300.0
    private static let gpsStale: TimeInterval = 30
    private static let speedEtaMeters = 2_000.0

    init(detail: TrainDetailResponse, shape: [LatLon], boardIndex: Int, alightIndex: Int) {
        self.detail = detail
        self.boardIndex = boardIndex
        self.alightIndex = alightIndex
        geometry = RouteGeometry(path: shape, stops: detail.stops.map { s in
            if let la = s.lat, let lo = s.lon { return LatLon(lat: la, lon: lo) }
            return nil
        })
        let train = detail.train.mode == Mode.train
        getOffSeconds = train ? 90 : 45
        getOffMeters = train ? 1_200 : 250
    }

    func updateDetail(_ d: TrainDetailResponse) {
        // Même course : on ne garde que les nouvelles heures et états (passés, supprimés)
        if d.stops.count == detail.stops.count { detail = d }
    }

    /// Le voyageur confirme lui-même qu'il est à bord
    func confirmBoarded() { boarded = true }

    func onFix(_ f: Fix) {
        if f.accuracy <= 150 {
            lastPhone = LatLon(lat: f.lat, lon: f.lon)
            lastPhoneTime = f.time
        }
        guard geometry.isUsable, f.accuracy <= Self.maxAccuracy else { return }
        let p = geometry.project(LatLon(lat: f.lat, lon: f.lon), lastAlong: lastAlong)
        let onRoute = p.offset <= Self.onRouteMeters + f.accuracy
        let dt = lastFixTime.map { f.time.timeIntervalSince($0) } ?? 0
        let prev = lastAlong

        if onRoute {
            // Vitesse le long du tracé, lissée ; la vitesse Doppler du GPS est plus fiable quand elle existe
            let alongSpeed: Double? = (prev != nil && dt > 0.5) ? min(45, max(-5, (p.along - prev!) / dt)) : nil
            if let m = f.speed ?? alongSpeed {
                smoothedSpeed = smoothedSpeed == 0 ? m : smoothedSpeed * 0.6 + m * 0.4
            }
            // Recul de plus de 40 m : erreur de positionnement, on ne revient pas en arrière
            if let prev {
                lastAlong = p.along >= prev - 40 ? max(p.along, prev - 5) : prev
            } else {
                lastAlong = p.along
            }
            lastGoodFix = f.time
        }
        lastFixTime = f.time

        // À bord : vitesse de véhicule, sur le tracé, au-delà de l'arrêt de montée (2 points de suite)
        let boardAlong = (boardIndex < geometry.stopAlong.count ? geometry.stopAlong[boardIndex] : nil) ?? 0
        if !boarded {
            let vehicleSpeed = (f.speed ?? smoothedSpeed) > Self.boardSpeed
            movingFixes = (onRoute && vehicleSpeed && (lastAlong ?? 0) > boardAlong - 30) ? movingFixes + 1 : 0
            if movingFixes >= 2 { boarded = true }
        }

        guard let alongNow = lastAlong, alightIndex < geometry.stopAlong.count,
              let alightAlong = geometry.stopAlong[alightIndex], boarded else { return }

        // Arrivée : à l'arrêt de descente (±40 m) puis immobile 8 s, ou parti à pied
        let nearAlight = alongNow >= alightAlong - Self.arriveMeters
        let slow = (f.speed ?? smoothedSpeed) < 1.5
        if nearAlight && slow {
            if stillSince == nil { stillSince = f.time }
            if f.time.timeIntervalSince(stillSince!) >= 8 { arrived = true }
        } else {
            stillSince = nil
        }
        if nearAlight && !onRoute { arrived = true }
        // Dépassé : plus de 300 m au-delà de la descente, encore à vitesse de véhicule
        if !arrived && alongNow > alightAlong + Self.missedMeters && smoothedSpeed > Self.boardSpeed { missed = true }
    }

    /// État à afficher maintenant
    func progress(_ now: Date = Date()) -> CompanionProgress {
        let alight = alightIndex < stops.count ? stops[alightIndex] : nil
        let cancelled = detail.progress == "cancelled" || alight?.isGone == true
        let arrival = parseDate(alight.flatMap { $0.estimatedArrival ?? $0.scheduledArrival ?? $0.estimatedDeparture ?? $0.scheduledDeparture })
        let gpsFresh = now.timeIntervalSince(lastGoodFix) < Self.gpsStale && lastAlong != nil && geometry.isUsable

        if cancelled { return base(.cancelled, nil, 0, arrival) }

        if gpsFresh && boarded, let along = lastAlong,
           alightIndex < geometry.stopAlong.count, let alightAlong = geometry.stopAlong[alightIndex] {
            // Prochain arrêt : premier arrêt desservi encore devant le téléphone (15 m de marge)
            let next = (boardIndex..<stops.count).first { i in
                guard let a = geometry.stopAlong[i] else { return false }
                return !stops[i].isGone && a > along + Self.passedMargin
            } ?? alightIndex
            let remaining = next > alightIndex ? 0 : (next...alightIndex).filter { !stops[$0].isGone }.count
            let meters = max(0, alightAlong - along)
            let apiSeconds = arrival.map { Int($0.timeIntervalSince(now)) }
            // Loin de la descente, l'horaire temps réel fait foi ; la vitesse ne sert qu'à l'approche
            let bySpeed: Int? = smoothedSpeed > 2 ? Int(meters / smoothedSpeed) : nil
            let useSpeed = bySpeed != nil && (meters < Self.speedEtaMeters || apiSeconds == nil || apiSeconds! <= 0)
            let seconds = useSpeed ? bySpeed : apiSeconds.map { max(0, $0) }
            let shown = useSpeed ? now.addingTimeInterval(Double(bySpeed!)) : arrival
            let phase: Phase
            if arrived {
                phase = .arrived
            } else if missed {
                phase = .missed
            } else if remaining <= 1 && (meters <= getOffMeters || (seconds.map { $0 <= getOffSeconds } ?? false)) {
                phase = .getOffNow
            } else if remaining <= 1 {
                phase = .nextIsYours
            } else {
                phase = .riding
            }
            return CompanionProgress(phase: phase, source: .phone, nextStop: next <= alightIndex ? next : nil,
                                     remaining: remaining, metersLeft: meters, secondsLeft: seconds, arrival: shown)
        }

        var api = apiProgress(now, arrival)
        if !boarded, boardIndex < stops.count, let la = stops[boardIndex].lat, let lo = stops[boardIndex].lon,
           let me = lastPhone, now.timeIntervalSince(lastPhoneTime) < Self.gpsStale {
            // Pas encore à bord : distance à pied jusqu'à l'arrêt de montée
            let target = LatLon(lat: la, lon: lo)
            api.walkMeters = RouteGeometry.distance(me, target)
            api.walkBearing = RouteGeometry.bearing(me, target)
        }
        return api
    }

    /// Où dessiner le véhicule sur la liste des arrêts, par ordre de confiance :
    /// 1. le GPS du téléphone, à bord et sur le tracé (point de moins de 30 s) ;
    /// 2. la position publiée par l'opérateur, puis l'horaire (calculés par l'API).
    func vehicleOnLine(_ now: Date = Date()) -> VehicleProgress? {
        let api = detail.progress == "arrived" || detail.progress == "cancelled" ? nil : detail.vehicleProgress
        guard boarded, let along = lastAlong, geometry.isUsable, now.timeIntervalSince(lastGoodFix) < Self.gpsStale else { return api }
        let served: [(i: Int, along: Double)] = stops.indices.compactMap { i in
            guard !stops[i].isGone, i < geometry.stopAlong.count, let a = geometry.stopAlong[i] else { return nil }
            return (i, a)
        }
        func at(_ stop: Int, next: Int?) -> VehicleProgress {
            VehicleProgress(afterStop: stop, nextStop: next, atStop: true, fraction: 0, notStarted: false, source: "gps")
        }
        // À quai : à moins de 30 m d'un arrêt desservi
        if let s = served.first(where: { abs($0.along - along) <= Self.atStopMeters }) {
            return at(s.i, next: served.first { $0.i > s.i }?.i)
        }
        guard let after = served.last(where: { $0.along <= along }) else { return api }
        guard let next = served.first(where: { $0.i > after.i }) else { return at(after.i, next: nil) }
        let fraction = next.along > after.along ? min(1, max(0, (along - after.along) / (next.along - after.along))) : 0
        return VehicleProgress(afterStop: after.i, nextStop: next.i, atStop: false, fraction: fraction, notStarted: false, source: "gps")
    }

    /// Secours sans GPS : arrêts passés / non desservis et position du véhicule publiée par l'opérateur
    private func apiProgress(_ now: Date, _ arrival: Date?) -> CompanionProgress {
        let gps = detail.vehiclePosition
        let nextFromGps = gps?.stopIndex.map { gps?.status == "stopped" ? $0 + 1 : $0 }
        let next = nextFromGps ?? stops.indices.first { !stops[$0].isPassed && !stops[$0].isGone } ?? stops.count
        let alightPassed = alightIndex < stops.count && stops[alightIndex].isPassed
        let seconds = arrival.map { max(0, Int($0.timeIntervalSince(now))) }
        if next > alightIndex || alightPassed || arrived { return base(.arrived, nil, 0, arrival, seconds) }
        let from = max(next, boardIndex)
        let remaining = from <= alightIndex ? (from...alightIndex).filter { !stops[$0].isGone }.count : 0
        let phase: Phase
        if next <= boardIndex && !boarded {
            phase = .waiting
        } else if remaining <= 1 && (seconds.map { $0 <= getOffSeconds } ?? false) {
            phase = .getOffNow
        } else if remaining <= 1 {
            phase = .nextIsYours
        } else {
            phase = .riding
        }
        return base(phase, next, remaining, arrival, seconds)
    }

    private func base(_ phase: Phase, _ next: Int?, _ remaining: Int, _ arrival: Date?, _ seconds: Int? = nil) -> CompanionProgress {
        CompanionProgress(phase: phase, source: .api, nextStop: next, remaining: remaining, metersLeft: nil, secondsLeft: seconds, arrival: arrival)
    }
}
