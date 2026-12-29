import Foundation
import CoreLocation
import UserNotifications
import UIKit
import Observation
import ActivityKit

/// Étape « course » en cours
struct RideUi {
    let ref: String
    let date: Int?
    let boardStopId: String?
    var alightIndex: Int
    var detail: TrainDetailResponse? = nil
    var progress: CompanionProgress? = nil
    /// Véhicule sur la liste des arrêts : mon GPS si je suis sur le tracé, sinon GPS de l'opérateur, sinon horaire
    var vehicle: VehicleProgress? = nil
}

/// Étape « à pied » en cours : itinéraire, position, prochaine manœuvre, marge avant le départ.
struct WalkUi {
    let leg: PlanWalk
    var route: WalkRoute? = nil
    var progress: WalkProgress? = nil
    var me: LatLon? = nil
    /// Cap de marche (GPS, en mouvement)
    var heading: Double? = nil
    /// Départ du véhicule suivant, en temps réel quand il est connu (ISO)
    var nextDeparture: String?
    var nextPlatform: String?
    var nextCancelled = false
    /// Secondes d'avance à l'arrêt (négatif : en retard), si une heure de départ est connue
    var marginSeconds: Double? = nil
    /// Itinéraire en cours de calcul
    var routing = true
    /// Pas d'itinéraire de l'API : guidage à vol d'oiseau
    var noRoute = false
    var arrived = false
}

/// Trajet suivi par le compagnon, étape en cours comprise.
struct CompanionState {
    var plan: CompanionPlan
    var walk: WalkUi? = nil
    var ride: RideUi? = nil
    /// Destination atteinte
    var finished = false

    /// Départ supprimé, arrêt de descente dépassé, ou véhicule que l'on risque de rater : la mascotte s'inquiète
    var worrying: Bool {
        if finished { return false }
        if let walk, walk.nextCancelled || (!walk.arrived && (walk.marginSeconds ?? 0) < -30) { return true }
        return ride?.detail?.progress == "cancelled" || ride?.progress?.phase == .missed || ride?.progress?.phase == .cancelled
    }
}

/// Mode compagnon (CompanionSession.kt + CompanionService.kt d'Android), étape par étape : guidage à pied jusqu'à
/// l'arrêt (itinéraire de /v1/walk, recalculé si l'on s'en écarte), attente et montée, course jusqu'à la descente,
/// correspondances, puis marche jusqu'à la destination. Suit la position écran éteint compris ; la Live Activity suit
/// l'étape et les alertes préviennent du départ, de la marge, de la descente. La position reste sur le téléphone, sauf
/// pour calculer l'itinéraire à pied ; la course est relue auprès de l'API.
@Observable
@MainActor
final class CompanionSession: NSObject, CLLocationManagerDelegate {
    static let shared = CompanionSession()

    private(set) var state: CompanionState?
    /// Trajet préparé, montré en résumé avant de démarrer le guidage
    private(set) var preview: CompanionPlan?
    /// Pas d'autorisation de localisation : suivi par l'API seulement
    private(set) var noGps = false

    @ObservationIgnored private var plan: CompanionPlan?
    @ObservationIgnored private var walk: WalkUi?
    @ObservationIgnored private var ride: RideUi?
    @ObservationIgnored private var guide: WalkGuide?
    @ObservationIgnored private var tracker: CompanionTracker?
    @ObservationIgnored private var sessionTasks: [Task<Void, Never>] = []
    @ObservationIgnored private var legTasks: [Task<Void, Never>] = []
    @ObservationIgnored private var routeTask: Task<Void, Never>?
    @ObservationIgnored private var endTask: Task<Void, Never>?
    @ObservationIgnored private var legStartedAt = Date()
    @ObservationIgnored private var lastRouteAt = Date.distantPast
    @ObservationIgnored private var lastLiveEvent = Date.distantPast
    @ObservationIgnored private var alerted: Set<String> = []
    /// Guidage lancé bien avant l'heure de partir : un rappel quand elle arrive
    @ObservationIgnored private var earlyStart = false
    @ObservationIgnored private var vibratedSteps: Set<Int> = []
    @ObservationIgnored private var vehicleFixes = 0
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var rate: Rate?
    @ObservationIgnored private var lastLocation: CLLocation?
    @ObservationIgnored private var activity: Activity<CompanionAttributes>?
    @ObservationIgnored private var lastContent: CompanionAttributes.ContentState?
    /// Alerte à montrer avec la prochaine mise à jour de la Live Activity
    @ObservationIgnored private var pendingAlert: (title: String, body: String)?

    /// Rythme du GPS : économe en avance ou en route, fin à pied et à l'approche de la descente
    private enum Rate { case early, ride, walk, near }

    private static let maxDuration: TimeInterval = 4 * 3600
    private static let key = "companion.plan.v2"

    override init() {
        super.init()
        manager.delegate = self
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    // Étape en course, pour l'encart de suivi (CompanionPanel) et la page Course
    var progress: CompanionProgress? { state?.ride?.progress }
    var alightIndex: Int { state?.ride?.alightIndex ?? 0 }

    /// Course suivie (étape en cours ou à venir du trajet)
    func isFollowing(_ ref: String) -> Bool { state?.plan.rides.contains { $0.ref == ref } == true }

    /// Course de l'étape en cours, si c'est celle-ci
    func riding(_ ref: String) -> RideUi? { state?.ride.flatMap { $0.ref == ref ? $0 : nil } }

    func showPreview(_ p: CompanionPlan) { preview = p }

    func clearPreview() { preview = nil }

    // MARK: Démarrer, reprendre, quitter

    func start(_ p: CompanionPlan) {
        preview = nil
        var p = p
        p.startedAt = Date()
        launch(p)
    }

    /// Ouverture de l'app : trajet interrompu (app fermée) repris à l'étape où il en était, tant que la durée maximale
    /// n'est pas dépassée.
    func restore() {
        guard state == nil, let data = UserDefaults.standard.data(forKey: Self.key),
              let p = try? JSONDecoder().decode(CompanionPlan.self, from: data) else { return }
        if Date().timeIntervalSince(p.startedAt) > Self.maxDuration { clearSaved() } else { launch(p) }
    }

    private func launch(_ p: CompanionPlan) {
        tearDown()
        alerted = []
        plan = p
        save()
        state = CompanionState(plan: p)
        sessionTasks.append(Task {
            // Autorisations : notifications (alertes) et position (suivi écran éteint)
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            let located = await LocationProvider.shared.requestPermission()
            guard !Task.isCancelled else { return }
            noGps = !located
            if located {
                manager.allowsBackgroundLocationUpdates = true
                manager.showsBackgroundLocationIndicator = true
            }
            startActivity()
            enterLeg(p.current, keepBoarded: true)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                if !Task.isCancelled && Date().timeIntervalSince(p.startedAt) > Self.maxDuration { stop() }
            }
        })
    }

    func stop() {
        clearSaved()
        tearDown()
        endLiveActivity(dismissAfter: 0)
        state = nil
    }

    private func tearDown() {
        sessionTasks.forEach { $0.cancel() }
        sessionTasks = []
        leaveLeg()
        endTask?.cancel()
        endTask = nil
        plan = nil
        stopLocation()
    }

    private func leaveLeg() {
        legTasks.forEach { $0.cancel() }
        legTasks = []
        routeTask?.cancel()
        routeTask = nil
        walk = nil
        guide = nil
        tracker = nil
        ride = nil
        vibratedSteps = []
        vehicleFixes = 0
        lastRouteAt = .distantPast
    }

    private func save() {
        if let plan, let data = try? JSONEncoder().encode(plan) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    private func clearSaved() { UserDefaults.standard.removeObject(forKey: Self.key) }

    private func publish() {
        guard let plan, endTask == nil else { return }
        state = CompanionState(plan: plan, walk: walk, ride: ride)
    }

    // MARK: Étapes

    private func enterLeg(_ index: Int, keepBoarded: Bool = false) {
        guard var p = plan else { return }
        leaveLeg()
        legStartedAt = Date()
        p.boarded = keepBoarded && p.boarded && index == p.current
        p.current = index
        plan = p
        save()
        switch p.leg(index) {
        case nil: arrivedAtDestination()
        case .walk(let w)?: startWalk(w)
        case .ride(let r)?: startRide(r)
        }
    }

    /// Étape suivante sans attendre (marche inutile, correspondance prise autrement)
    func skip() {
        if let plan { enterLeg(plan.current + 1) }
    }

    /// Autre départ de la même ligne pendant l'attente (bus raté, ou un plus tôt)
    func switchRide(_ ref: String, _ date: Int?, _ departure: String?) {
        guard var p = plan, var r = p.currentLeg?.ride else { return }
        r.ref = ref
        r.date = date
        r.departure = departure ?? r.departure
        r.alightIndex = nil
        p.legs[p.current] = .ride(r)
        plan = p
        alerted = alerted.filter { !$0.hasPrefix("\(p.current):") }
        enterLeg(p.current)
    }

    /// « Je suis à bord » : le voyageur confirme lui-même la montée (y compris pendant la marche vers l'arrêt)
    func confirmBoarded() {
        guard var p = plan else { return }
        switch p.currentLeg {
        case .walk?:
            // Monté sans avoir fini la marche (GPS absent, arrêt mal placé) : l'étape suivante démarre « à bord »
            guard p.nextRide != nil else { return }
            p.current += 1
            p.boarded = true
            plan = p
            enterLeg(p.current, keepBoarded: true)
        case .ride?:
            tracker?.confirmBoarded()
            p.boarded = true
            plan = p
            save()
            // Course pas encore lue : la montée est retenue par le trajet
            tracker == nil ? publish() : refreshRide()
        case nil: break
        }
    }

    private func arrivedAtDestination() {
        guard let p = plan, endTask == nil else { return }
        // Fin voulue : rien à reprendre à la prochaine ouverture
        clearSaved()
        legTasks.forEach { $0.cancel() }
        legTasks = []
        stopLocation()
        state = CompanionState(plan: p, walk: walk, ride: ride, finished: true)
        if Date().timeIntervalSince(legStartedAt) > 15 && once("destination") {
            notify(t("companion.arrived"), p.destination ?? "")
        }
        endTask = Task {
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            if !Task.isCancelled { stop() }
        }
        updateActivity()
    }

    // MARK: À pied

    private func startWalk(_ leg: PlanWalk) {
        // Sans position du téléphone ni lieu connu, pas de guidage à pied : étape suivante
        guard leg.to.latLon != nil, !noGps else {
            enterLeg((plan?.current ?? 0) + 1)
            return
        }
        earlyStart = false
        walk = WalkUi(leg: leg, nextDeparture: leg.deadline, nextPlatform: leg.to.platform)
        publish()
        updateActivity()
        followLocation(.walk)
        // Immobile (correspondance) : le GPS ne redonne pas de position, on part de la dernière
        if let l = lastLocation, -l.timestamp.timeIntervalSinceNow < 60 {
            legTasks.append(Task { if !Task.isCancelled { onWalkFix(l) } })
        }
        // Véhicule suivant relu en temps réel : retard, quai, suppression
        if let next = plan?.nextRide {
            legTasks.append(Task {
                while !Task.isCancelled {
                    if let d = try? await Api.shared.train(next.ref, date: next.date, stop: next.board.stopId), !Task.isCancelled,
                       let s = d.stops.first(where: { $0.isSelected }) ?? d.stops.first(where: { $0.stopId == next.board.stopId }) {
                        walk?.nextDeparture = s.estimatedDeparture ?? s.scheduledDeparture ?? walk?.nextDeparture
                        walk?.nextPlatform = s.platform ?? walk?.nextPlatform
                        walk?.nextCancelled = s.isSkipped || d.progress == "cancelled"
                        refreshWalk()
                    }
                    // Départ encore loin (plus d'une demi-heure) : relu toutes les 2 min
                    try? await Task.sleep(nanoseconds: (walk?.marginSeconds ?? 0) > 1800 ? 120_000_000_000 : 30_000_000_000)
                }
            })
        }
        legTasks.append(Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if !Task.isCancelled { refreshWalk() }
            }
        })
    }

    private func onWalkFix(_ l: CLLocation) {
        guard let w = walk, let target = w.leg.to.latLon, l.horizontalAccuracy >= 0 else { return }
        let me = LatLon(lat: l.coordinate.latitude, lon: l.coordinate.longitude)
        let sinceRoute = Date().timeIntervalSince(lastRouteAt)
        if guide == nil && routeTask == nil { requestRoute(me, target) }
        let g = guide ?? WalkGuide(route: nil, target: target)
        let p = g.update(me, accuracy: l.horizontalAccuracy)
        if g.needsReroute && sinceRoute > 15 && routeTask == nil { requestRoute(me, target) }
        // Sans itinéraire (API indisponible) : nouvel essai chaque minute
        if w.noRoute && sinceRoute > 60 && routeTask == nil { requestRoute(me, target) }
        // Vitesse de véhicule pendant la marche (déjà monté, ou guidage lancé à bord) : on passe à la course
        vehicleFixes = l.speed > 5 && l.horizontalAccuracy < 50 ? vehicleFixes + 1 : 0
        if vehicleFixes >= 5 && plan?.nextRide != nil {
            confirmBoarded()
            return
        }
        walk?.me = me
        walk?.progress = p
        if l.course >= 0 && l.speed > 0.7 { walk?.heading = l.course }
        refreshWalk()
        // Virage à l'approche : courte vibration, une fois par manœuvre
        if let i = p.step, let route = guide?.route, route.steps.indices.contains(i), let m = p.toManeuver, m < 20,
           WalkText.isTurn(route.steps[i]), vibratedSteps.insert(i).inserted {
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        }
        if p.arrived { onWalkArrived() }
    }

    private func requestRoute(_ me: LatLon, _ target: LatLon) {
        lastRouteAt = Date()
        walk?.routing = guide == nil
        routeTask = Task {
            let route = try? await Api.shared.walk(from: me, to: target)
            guard !Task.isCancelled else { return }
            routeTask = nil
            if let route {
                guide = WalkGuide(route: route, target: target)
                walk?.route = route
                walk?.noRoute = false
                vibratedSteps = []
            } else if guide == nil {
                // Pas encore d'itinéraire : à vol d'oiseau en attendant le prochain essai
                guide = WalkGuide(route: nil, target: target)
                walk?.noRoute = true
            }
            // Recalcul refusé : on garde l'ancien itinéraire
            walk?.routing = false
            // Nouveau tracé : étape et distances recalculées sans attendre la prochaine position
            if let g = guide, let at = walk?.me { walk?.progress = g.update(at, accuracy: 20) }
            refreshWalk()
        }
    }

    private func refreshWalk() {
        guard let w = walk else { return }
        let eta = w.progress?.secondsLeft ?? Double(w.leg.meters) / WalkGuide.speed
        let margin = parseDate(w.nextDeparture).map { $0.timeIntervalSinceNow - eta }
        walk?.marginSeconds = margin
        publish()
        let arrived = w.progress?.arrived == true
        if let margin {
            // En avance : position économe (batterie) ; à l'approche du départ, guidage fin
            followLocation(margin > WalkGuide.early + 600 ? .early : .walk)
            if margin > WalkGuide.early { earlyStart = true }
            let line = WalkText.line(w.leg.nextLine, w.leg.nextMode)
            // Heure de partir atteinte (guidage lancé en avance) : rappel
            if earlyStart && margin <= WalkGuide.leaveMargin && !arrived && once("leave") {
                notify(t("app.walk.leaveTitle"), t("app.walk.leaveBody", [
                    "line": line, "time": formatTime(w.nextDeparture), "minutes": WalkText.minutes(eta), "name": w.leg.to.name,
                ]))
            }
            // Le véhicule risque de partir avant l'arrivée à l'arrêt : une alerte (pas si l'on est déjà sur place)
            if margin < -30 && !arrived && w.progress != nil && once("late") {
                notify(t("app.walk.lateTitle", ["line": line]),
                       t("app.walk.lateBody", ["time": formatTime(w.nextDeparture), "minutes": WalkText.minutes(eta)]), strong: true)
            }
        }
        if w.nextCancelled && once("nextCancelled") {
            notify(t("companion.cancelled"), WalkText.line(w.leg.nextLine, w.leg.nextMode), strong: true)
        }
        updateActivity()
    }

    private func onWalkArrived() {
        guard let p = plan, let w = walk, !w.arrived else { return }
        walk?.arrived = true
        guard let next = p.nextRide else {
            arrivedAtDestination()
            return
        }
        // À l'arrêt (sauf si l'on y était déjà en lançant le guidage) : quai et départ
        if Date().timeIntervalSince(legStartedAt) > 20 && once("atStop") {
            let dep = parseDate(w.nextDeparture ?? next.departure)
            let when = dep.map { "\(formatTime($0)) (\(t("app.walk.inMinutes", ["minutes": max(0, Int($0.timeIntervalSinceNow / 60))])))" }
            let platform = (w.nextPlatform ?? next.board.platform).map { WalkText.platform(next.mode, $0) }
            notify(t("app.walk.atStop", ["name": w.leg.to.name]),
                   ["\(WalkText.line(next.line, next.mode)) → \(next.headsign)", when, platform].compactMap { $0 }.joined(separator: " · "))
        }
        enterLeg(p.current + 1)
    }

    // MARK: En course

    private func startRide(_ leg: PlanRide) {
        ride = RideUi(ref: leg.ref, date: leg.date, boardStopId: leg.board.stopId, alightIndex: leg.alightIndex ?? 0)
        publish()
        if !noGps { followLocation(.ride) }
        legTasks.append(Task {
            var found = CourseCache.get(CourseCache.key(leg.ref, leg.date, leg.board.stopId))
            while found == nil && !Task.isCancelled {
                found = try? await Api.shared.train(leg.ref, date: leg.date, stop: leg.board.stopId)
                if found == nil { try? await Task.sleep(nanoseconds: 5_000_000_000) }
            }
            guard let d = found, !d.stops.isEmpty, !Task.isCancelled else { return }
            let shape = ((try? await Api.shared.trainShape(leg.ref, date: leg.date))?.coordinates ?? [])
                .compactMap { c in c.count >= 2 ? LatLon(lat: c[1], lon: c[0]) : nil }
            guard !Task.isCancelled else { return }
            let board = leg.boardIndex(in: d)
            let alight = leg.alightIndex(in: d, board: board)
            let tr = CompanionTracker(detail: d, shape: shape, boardIndex: board, alightIndex: alight)
            // Montée déjà confirmée, ou même véhicule que l'étape précédente : à bord
            if plan?.boarded == true || leg.staySeated { tr.confirmBoarded() }
            tracker = tr
            ride?.alightIndex = alight
            if let l = lastLocation, -l.timestamp.timeIntervalSinceNow < 60 { tr.onFix(Fix(l)) }
            follow(leg)
            refreshRide()
        })
    }

    /// Course relue par le flux continu de l'API, avec relecture de secours si le flux se tait ; horloge de 10 s
    private func follow(_ leg: PlanRide) {
        let key = [leg.ref, leg.date.map(String.init) ?? "", leg.board.stopId ?? ""].joined(separator: "~")
            .trimmingCharacters(in: CharacterSet(charactersIn: "~"))
        lastLiveEvent = .distantPast
        legTasks.append(Task {
            for await ev in Api.shared.live([("trains", key)]) {
                if Task.isCancelled { break }
                guard ev.type == "train", let d = try? Api.shared.decoder.decode(TrainDetailResponse.self, from: ev.data) else { continue }
                lastLiveEvent = Date()
                tracker?.updateDetail(d)
                refreshRide()
            }
        })
        legTasks.append(Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                if !Task.isCancelled, Date().timeIntervalSince(lastLiveEvent) > 60,
                   let d = try? await Api.shared.train(leg.ref, date: leg.date, stop: leg.board.stopId), !Task.isCancelled {
                    tracker?.updateDetail(d)
                    refreshRide()
                }
            }
        })
        legTasks.append(Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                if !Task.isCancelled { refreshRide() }
            }
        })
    }

    private func refreshRide() {
        guard let tr = tracker, let p = plan, endTask == nil else { return }
        let prog = tr.progress()
        ride?.progress = prog
        ride?.detail = tr.detail
        ride?.vehicle = tr.vehicleOnLine()
        if tr.boarded && !p.boarded {
            plan?.boarded = true
            save()
        }
        publish()
        if prog.phase != .arrived && prog.phase != .cancelled {
            let near = (0...2).contains(prog.remaining) || (prog.metersLeft ?? .greatestFiniteMagnitude) < 2_000
            followLocation(near ? .near : .ride)
        }
        alertRide(tr, prog)
        updateActivity()
        if prog.phase == .arrived {
            p.current + 1 < p.legs.count ? enterLeg(p.current + 1) : arrivedAtDestination()
        }
    }

    // MARK: Position

    private func followLocation(_ r: Rate) {
        guard !noGps, rate != r else { return }
        rate = r
        switch r {
        case .early:
            manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
            manager.distanceFilter = 25
        case .ride:
            manager.desiredAccuracy = kCLLocationAccuracyBest
            manager.distanceFilter = 10
        case .walk:
            manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
            manager.distanceFilter = 3
        case .near:
            manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
            manager.distanceFilter = kCLDistanceFilterNone
        }
        manager.startUpdatingLocation()
    }

    private func stopLocation() {
        rate = nil
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            for l in locations { self.onLocation(l) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    private func onLocation(_ l: CLLocation) {
        guard endTask == nil else { return }
        lastLocation = l
        switch plan?.currentLeg {
        case .walk?: onWalkFix(l)
        case .ride?:
            tracker?.onFix(Fix(l))
            refreshRide()
        case nil: break
        }
    }

    // MARK: Textes

    private func stopName(_ tr: CompanionTracker) -> String {
        tr.detail.stops.indices.contains(tr.alightIndex) ? tr.detail.stops[tr.alightIndex].name : ""
    }

    /// Ligne principale de l'encart de suivi
    func headline(_ p: CompanionProgress?, _ d: TrainDetailResponse, alight: Int) -> String {
        let name = d.stops.indices.contains(alight) ? d.stops[alight].name : ""
        guard let p else { return t("search.geoSearching") }
        switch p.phase {
        case .waiting:
            let board = d.stops.first { $0.isSelected }?.name ?? d.stops.first?.name ?? ""
            return t("companion.notBoarded", ["name": board])
        case .nextIsYours:
            return t(d.train.mode == Mode.train ? "app.companion.nextIsYoursTrain" : "app.companion.nextIsYoursBus", ["name": name])
        case .getOffNow: return t("app.companion.getOffNowTitle")
        case .arrived: return t("companion.arrived")
        case .missed: return t("app.companion.missed", ["name": name])
        case .cancelled: return t("companion.cancelled")
        case .riding:
            if let n = p.nextStop, d.stops.indices.contains(n) { return t("companion.nextStop", ["name": d.stops[n].name]) }
            return ""
        }
    }

    /// Avancement de 0 à 1 jusqu'à la descente
    func fraction(_ p: CompanionProgress, _ d: TrainDetailResponse, alight: Int) -> Double {
        let board = max(0, d.stops.firstIndex { $0.isSelected } ?? 0)
        let total = max(1, alight - board)
        return Double(min(total, max(0, total - p.remaining + 1))) / Double(total)
    }

    // MARK: Alertes

    /// Vrai la première fois seulement, pour l'étape en cours
    private func once(_ key: String) -> Bool { alerted.insert("\(plan?.current ?? -1):\(key)").inserted }

    /// Ce qui suit la descente : prochain véhicule ou marche
    private var nextHint: String? {
        guard let p = plan, let then = p.leg(p.current + 1) else { return nil }
        if let r = then.ride ?? p.leg(p.current + 2)?.ride {
            return t("app.walk.thenRide", ["line": WalkText.line(r.line, r.mode), "time": formatTime(r.departure)])
        }
        return then.walk.map { t("app.walk.thenWalk", ["name": $0.to.name]) }
    }

    /// Alerte de descente, une fois par étape
    private func alertRide(_ tr: CompanionTracker, _ p: CompanionProgress) {
        let name = stopName(tr)
        switch p.phase {
        case .nextIsYours:
            // « Descendez maintenant » remplace « au prochain arrêt » si l'on y arrive directement
            guard !alerted.contains("\(plan?.current ?? -1):now"), once("next") else { return }
            let bus = tr.detail.train.mode != Mode.train
            notify(t("companion.getOffNext"), t(bus ? "app.companion.nextIsYoursBus" : "app.companion.nextIsYoursTrain", ["name": name]))
        case .getOffNow:
            guard once("now") else { return }
            notify(t("app.companion.getOffNowTitle"),
                   [t("app.companion.getOffNow", ["name": name]), nextHint].compactMap { $0 }.joined(separator: " "), strong: true)
        case .arrived:
            // Pas d'alerte « arrivé » si le suivi commence déjà arrivé ; à la dernière étape, celle de la destination suffit
            guard let p = plan, p.current + 1 < p.legs.count, Date().timeIntervalSince(legStartedAt) > 15, once("arrived") else { return }
            notify(t("companion.arrived"), nextHint ?? name)
        case .missed:
            guard once("missed") else { return }
            notify(t("app.companion.missed", ["name": name]), t("app.companion.missedHint"), strong: true)
        case .cancelled:
            guard once("cancelled") else { return }
            notify(t("companion.cancelled"), name)
        case .waiting, .riding: break
        }
    }

    private func notify(_ title: String, _ body: String, strong: Bool = false) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        content.userInfo = ["url": CompanionAttributes.link]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "companion-alert", content: content, trigger: nil))
        UINotificationFeedbackGenerator().notificationOccurred(strong ? .error : .warning)
        pendingAlert = (title, body)
    }

    // MARK: Live Activity

    private func startActivity() {
        // Une seule Live Activity linigo à la fois
        for a in Activity<CompanionAttributes>.activities {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
        activity = nil
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let s = CompanionAttributes.ContentState(title: plan?.destination ?? "", headline: t("companion.title"))
        lastContent = s
        activity = try? Activity.request(attributes: CompanionAttributes(), content: ActivityContent(state: s, staleDate: nil))
    }

    private func content() -> CompanionAttributes.ContentState? {
        guard let p = plan else { return nil }
        if state?.finished == true {
            return CompanionAttributes.ContentState(title: p.destination ?? "", headline: t("companion.arrived"), progress: 1, ended: true, chip: "✓")
        }
        if let walk { return walkContent(walk) }
        if let tr = tracker, let prog = ride?.progress { return rideContent(tr, prog) }
        return nil
    }

    private func walkContent(_ w: WalkUi) -> CompanionAttributes.ContentState {
        let p = w.progress
        let step = p?.step.flatMap { i in guide?.route.flatMap { $0.steps.indices.contains(i) ? $0.steps[i] : nil } }
        let headline: String
        if w.arrived {
            headline = t("app.walk.atStop", ["name": w.leg.to.name])
        } else if let m = w.marginSeconds, m > WalkGuide.early {
            headline = t("app.walk.leaveAt", ["time": formatTime(Date().addingTimeInterval(m - WalkGuide.leaveMargin))])
        } else if let step, let m = p?.toManeuver {
            headline = "\(WalkText.distance(m)) · \(WalkText.instruction(step))"
        } else {
            headline = t("app.walk.walkTo", ["name": w.leg.to.name])
        }
        let detail = [
            step == nil ? nil : w.leg.to.name,
            p.map { "\(WalkText.distance($0.metersLeft)) · \(t("companion.walkMinutes", ["minutes": WalkText.minutes($0.secondsLeft)]))" },
            w.marginSeconds.map(WalkText.margin),
        ].compactMap { $0 }.joined(separator: " · ")
        let total = max(1, guide?.length ?? Double(w.leg.meters))
        return CompanionAttributes.ContentState(
            title: detail, headline: headline,
            progress: p.map { min(1, max(0, (total - $0.metersLeft) / total)) } ?? 0,
            urgent: !w.arrived && (w.marginSeconds ?? 0) < -30,
            chip: p?.toManeuver.map(WalkText.distance) ?? p.map { t("app.walk.chipMinutes", ["minutes": WalkText.minutes($0.secondsLeft)]) } ?? "",
            line: w.leg.nextLine.map(CompanionAttributes.Line.init)
        )
    }

    private func rideContent(_ tr: CompanionTracker, _ p: CompanionProgress) -> CompanionAttributes.ContentState {
        let d = tr.detail
        let counting = p.phase == .riding || p.phase == .nextIsYours || p.phase == .getOffNow
        let chip: String
        switch p.phase {
        case .nextIsYours, .getOffNow: chip = t("app.companion.chipGetOff")
        case .riding: chip = "\(p.remaining)"
        default: chip = ""
        }
        var headline = headline(p, d, alight: tr.alightIndex)
        if p.phase == .waiting {
            let b = d.stops.indices.contains(tr.boardIndex) ? d.stops[tr.boardIndex] : nil
            headline = t("app.walk.waitFor", ["line": WalkText.line(d.train.line, d.train.mode), "time": formatTime(b?.estimatedDeparture ?? b?.scheduledDeparture)])
        }
        return CompanionAttributes.ContentState(
            title: t("companion.alightAt", ["name": stopName(tr)]),
            headline: headline,
            // Unité seule (« arrêts ») : le nombre est affiché en grand juste au-dessus
            stopsText: counting ? t("app.companion.chipStops", ["count": p.remaining])
                .replacingOccurrences(of: "\(p.remaining)", with: "").trimmingCharacters(in: .whitespaces) : "",
            remaining: counting ? p.remaining : nil,
            progress: counting ? fraction(p, d, alight: tr.alightIndex) : 0,
            arrival: p.phase == .cancelled ? nil : p.arrival,
            urgent: p.phase == .nextIsYours || p.phase == .getOffNow || p.phase == .missed,
            chip: chip,
            line: CompanionAttributes.Line(d.train.line)
        )
    }

    private func updateActivity() {
        let alert = pendingAlert
        guard let activity, let s = content() else { return }
        pendingAlert = nil
        // Rien de neuf : pas de mise à jour (le système limite leur nombre)
        if s == lastContent && alert == nil { return }
        lastContent = s
        let content = ActivityContent(state: s, staleDate: Date().addingTimeInterval(15 * 60))
        Task {
            if let alert {
                // Alerte : l'écran s'allume et la Dynamic Island s'ouvre
                await activity.update(content, alertConfiguration: AlertConfiguration(title: "\(alert.title)", body: "\(alert.body)", sound: .default))
            } else {
                await activity.update(content)
            }
            if s.ended { endLiveActivity(dismissAfter: 5 * 60) }
        }
    }

    private func endLiveActivity(dismissAfter: TimeInterval) {
        guard let a = activity else { return }
        activity = nil
        let final = lastContent.map { ActivityContent(state: $0, staleDate: nil) }
        Task {
            await a.end(final, dismissalPolicy: dismissAfter > 0 ? .after(Date().addingTimeInterval(dismissAfter)) : .immediate)
        }
    }
}

extension Fix {
    init(_ l: CLLocation) {
        self.init(lat: l.coordinate.latitude, lon: l.coordinate.longitude, accuracy: l.horizontalAccuracy,
                  speed: l.speed >= 0 ? l.speed : nil, time: l.timestamp)
    }
}

private extension CompanionAttributes.Line {
    init(_ l: LineInfo) { self.init(short: l.shortName, color: l.color, text: l.textColor) }
}
