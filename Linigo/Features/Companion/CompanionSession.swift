import Foundation
import AudioToolbox
import CoreLocation
import UserNotifications
import UIKit
import Observation

/// Étape « course » en cours.
struct RideState {
    let leg: PlanRide
    var alightIndex: Int
    var detail: TrainDetailResponse?
    var progress: CompanionProgress?
    /// Tracé de la course, pour la carte
    var shape: [LatLon] = []
    /// Dernière position du téléphone
    var me: LatLon?
    /// Véhicule sur la liste des arrêts : mon GPS si je suis sur le tracé, sinon l'opérateur, sinon l'horaire
    var vehicle: VehicleProgress?
}

/// Étape « à pied » en cours : itinéraire, position, prochaine manœuvre, marge avant le départ.
struct WalkState {
    let leg: PlanWalk
    var route: WalkRoute?
    var progress: WalkProgress?
    var me: LatLon?
    /// Cap de marche (GPS, en mouvement)
    var heading: Double?
    /// Départ du véhicule suivant, en temps réel quand il est connu (ISO)
    var nextDeparture: String?
    var nextPlatform: String?
    var nextCancelled = false
    /// Secondes d'avance à l'arrêt (négatif : en retard), si une heure de départ est connue
    var margin: Int?
    /// Itinéraire en cours de calcul
    var routing = true
    /// Pas d'itinéraire de l'API : guidage à vol d'oiseau
    var noRoute = false
    var arrived = false

    /// Prochaine manœuvre de l'itinéraire
    var step: WalkStep? {
        guard let i = progress?.step, let steps = route?.steps, steps.indices.contains(i) else { return nil }
        return steps[i]
    }

    /// Heure à laquelle partir, quand on est bien en avance
    func leaveAt(_ now: Date = Date()) -> Date? {
        guard let margin, margin > WalkGuide.early, !arrived else { return nil }
        return now.addingTimeInterval(Double(margin - WalkGuide.leaveMargin))
    }
}

/// Mode compagnon en cours (CompanionSession.kt et CompanionService.kt d'Android), étape par étape : guidage à
/// pied jusqu'à l'arrêt, attente et montée, course jusqu'à la descente, correspondances, puis marche jusqu'à la
/// destination. Suit la position du téléphone, écran éteint compris, tient la Live Activity à jour et prévient
/// des départs et de la descente. La position reste sur le téléphone, sauf pour calculer l'itinéraire à pied.
@Observable
@MainActor
final class CompanionSession: NSObject, CLLocationManagerDelegate {
    static let shared = CompanionSession()

    private(set) var plan: CompanionPlan?
    private(set) var walk: WalkState?
    private(set) var ride: RideState?
    /// Destination atteinte
    private(set) var finished = false
    /// Pas de position précise du téléphone : suivi par l'API seulement
    private(set) var noGps = false
    /// Trajet préparé, montré en résumé dans l'onglet Compagnon avant de démarrer le guidage
    var preview: CompanionPlan?

    // Course en cours, pour la page Course
    var detail: TrainDetailResponse? { ride?.detail }
    var progress: CompanionProgress? { ride?.progress }
    var alightIndex: Int { ride?.alightIndex ?? 0 }

    @ObservationIgnored private var tracker: CompanionTracker?
    @ObservationIgnored private var guide: WalkGuide?
    /// Tâches de l'étape en cours, arrêtées au passage à la suivante
    @ObservationIgnored private var legTasks: [Task<Void, Never>] = []
    @ObservationIgnored private var routeTask: Task<Void, Never>?
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var clockTask: Task<Void, Never>?
    @ObservationIgnored private var endTask: Task<Void, Never>?
    @ObservationIgnored private var lastLiveEvent = Date.distantPast
    @ObservationIgnored private var lastRouteAt = Date.distantPast
    @ObservationIgnored private var legStartedAt = Date()
    @ObservationIgnored private var alerted: Set<String> = []
    @ObservationIgnored private var vibratedSteps: Set<Int> = []
    @ObservationIgnored private var vehicleFixes = 0
    /// Guidage lancé bien avant l'heure de partir : un rappel quand elle arrive
    @ObservationIgnored private var earlyStart = false
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var rate: Rate?
    @ObservationIgnored private let live = CompanionLive()

    /// Précision demandée au GPS selon l'étape
    private enum Rate { case early, normal, high }

    private static let maxDuration: TimeInterval = 4 * 3600
    /// Onglet Compagnon, ouvert depuis la Live Activity et les alertes
    private static let url = "linigo://companion"
    private static let savedKey = "companionPlan.v2"

    override init() {
        super.init()
        manager.delegate = self
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    var isActive: Bool { plan != nil }

    /// Course de l'étape en cours
    func isRiding(_ ref: String) -> Bool { ride?.leg.ref == ref }

    /// Course du trajet suivi (étape en cours ou à venir)
    func isFollowing(_ ref: String) -> Bool { plan?.rides.contains { $0.ref == ref } == true }

    // MARK: Commandes

    /// Démarre le guidage ; demande d'abord les notifications et la position (le suivi démarre aussi sans elles)
    func start(_ p: CompanionPlan) {
        reset()
        preview = nil
        // Durée maximale comptée depuis le démarrage, pas depuis la préparation du trajet
        plan = CompanionPlan(legs: p.legs, startedAt: Date(), destination: p.destination)
        // Retour immédiat à l'écran, avant les demandes d'autorisation
        if let r = p.legs.first?.ride { ride = RideState(leg: r, alightIndex: r.alightIndex ?? 0) }
        save()
        startTask = Task {
            // Captures du CI : pas de demande à l'écran
            if CompanionDemo.step == nil {
                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            }
            let located = await LocationProvider.shared.requestPermission()
            if located && manager.accuracyAuthorization == .reducedAccuracy {
                try? await manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: "Companion")
            }
            guard !Task.isCancelled else { return }
            begin()
        }
    }

    /// Ouverture de l'app : trajet interrompu (app fermée) repris à l'étape où il en était, pendant 4 h
    func restore() {
        guard plan == nil else { return }
        let saved = UserDefaults.standard.data(forKey: Self.savedKey).flatMap { try? JSONDecoder().decode(CompanionPlan.self, from: $0) }
        guard let saved, Date().timeIntervalSince(saved.startedAt) < Self.maxDuration else {
            clearSaved()
            // Live Activity d'un suivi dont il ne reste rien
            live.endAll()
            return
        }
        plan = saved
        begin()
    }

    /// « Je suis à bord » : le voyageur confirme lui-même la montée (y compris pendant la marche vers l'arrêt)
    func confirmBoarded() {
        guard let p = plan, !finished else { return }
        if p.currentLeg?.walk != nil {
            if p.leg(p.current + 1)?.ride != nil { enterLeg(p.current + 1, boarded: true) }
        } else {
            tracker?.confirmBoarded()
            plan?.boarded = true
            save()
            refreshRide()
        }
    }

    /// Étape suivante sans attendre (marche inutile, correspondance prise autrement)
    func skip() {
        guard let p = plan, !finished else { return }
        enterLeg(p.current + 1)
    }

    /// Autre départ de la même ligne pendant l'attente (bus raté, ou un plus tôt)
    func switchRide(ref: String, date: Int?, departure: String?) {
        guard var p = plan, !finished, var leg = p.currentLeg?.ride else { return }
        leg.ref = ref
        leg.date = date
        leg.departure = departure ?? leg.departure
        leg.alightIndex = nil
        p.legs[p.current] = .ride(leg)
        plan = p
        let prefix = "\(p.current):"
        alerted = alerted.filter { !$0.hasPrefix(prefix) }
        enterLeg(p.current)
    }

    /// Course relue tout de suite (après une correction du mode éditeur, le matériel affiché change)
    func reload() async {
        guard let leg = ride?.leg, let d = try? await Api.shared.train(leg.ref, date: leg.date, stop: leg.board.stopId),
              ride?.leg.ref == leg.ref else { return }
        tracker?.updateDetail(d)
        refreshRide()
    }

    func stop() {
        reset()
        clearSaved()
        live.end(after: 0)
        plan = nil
    }

    // MARK: Étapes

    private func begin() {
        guard let p = plan else { return }
        noGps = !(LocationProvider.shared.hasPermission && manager.accuracyAuthorization == .fullAccuracy)
        if !noGps {
            manager.allowsBackgroundLocationUpdates = true
            manager.showsBackgroundLocationIndicator = true
        }
        clockTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                if !Task.isCancelled, let s = plan?.startedAt, Date().timeIntervalSince(s) > Self.maxDuration { stop() }
            }
        }
        enterLeg(p.current, boarded: p.boarded)
    }

    /// Arrête tout ce qui tourne, sans toucher au trajet enregistré
    private func reset() {
        startTask?.cancel()
        clockTask?.cancel()
        endTask?.cancel()
        startTask = nil
        clockTask = nil
        endTask = nil
        clearLeg()
        stopLocation()
        alerted = []
        finished = false
    }

    private func clearLeg() {
        legTasks.forEach { $0.cancel() }
        legTasks = []
        routeTask?.cancel()
        routeTask = nil
        walk = nil
        ride = nil
        guide = nil
        tracker = nil
        vibratedSteps = []
        vehicleFixes = 0
        earlyStart = false
        lastRouteAt = .distantPast
        lastLiveEvent = .distantPast
    }

    private func enterLeg(_ index: Int, boarded: Bool = false) {
        guard var p = plan else { return }
        guard let leg = p.leg(index) else {
            arrivedAtDestination()
            return
        }
        endTask?.cancel()
        endTask = nil
        clearLeg()
        legStartedAt = Date()
        p.current = index
        p.boarded = boarded
        plan = p
        save()
        switch leg {
        case .walk(let w): startWalk(w)
        case .ride(let r): startRide(r)
        }
    }

    /// Relance une action à intervalle régulier pendant l'étape en cours
    private func every(_ seconds: Double, _ action: @escaping @MainActor () async -> Void) {
        legTasks.append(Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                if Task.isCancelled { return }
                await action()
            }
        })
    }

    // MARK: À pied

    private func startWalk(_ leg: PlanWalk) {
        guard let p = plan else { return }
        // Sans position du téléphone ni lieu connu, pas de guidage à pied : étape suivante
        guard leg.to.latLon != nil, !noGps else {
            enterLeg(p.current + 1)
            return
        }
        walk = WalkState(leg: leg, nextDeparture: leg.deadline, nextPlatform: leg.to.platform)
        followLocation(.high)
        refreshWalk()
        every(5) { [weak self] in self?.refreshWalk() }
        // Véhicule suivant relu en temps réel : retard, quai, suppression
        guard let next = p.leg(p.current + 1)?.ride else { return }
        legTasks.append(Task {
            while !Task.isCancelled {
                if let d = try? await Api.shared.train(next.ref, date: next.date, stop: next.board.stopId), !Task.isCancelled {
                    updateNext(next, d)
                }
                // Départ encore loin (plus d'une demi-heure) : relu toutes les 2 min
                let wait: UInt64 = (walk?.margin ?? 0) > 1_800 ? 120 : 30
                try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
            }
        })
    }

    private func updateNext(_ next: PlanRide, _ d: TrainDetailResponse) {
        guard var w = walk else { return }
        let i = next.boardIndex(in: d)
        let s = d.stops.indices.contains(i) ? d.stops[i] : nil
        w.nextDeparture = s?.estimatedDeparture ?? s?.scheduledDeparture ?? w.nextDeparture
        w.nextPlatform = s?.platform ?? w.nextPlatform
        w.nextCancelled = s?.isGone == true || d.progress == "cancelled"
        walk = w
        refreshWalk()
    }

    private func onWalkFix(_ loc: CLLocation) {
        // Position gardée en mémoire par le système : trop ancienne pour guider
        guard var w = walk, let target = w.leg.to.latLon, -loc.timestamp.timeIntervalSinceNow < 30 else { return }
        let me = LatLon(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude)
        // Vitesse de véhicule pendant la marche (déjà monté, ou guidage lancé à bord) : on passe à la course
        vehicleFixes = loc.speed > 5 && loc.horizontalAccuracy < 50 ? vehicleFixes + 1 : 0
        if vehicleFixes >= 3, let p = plan, p.leg(p.current + 1)?.ride != nil {
            confirmBoarded()
            return
        }
        let g = guide ?? WalkGuide(route: nil, target: target)
        let prog = g.update(me, accuracy: loc.horizontalAccuracy)
        w.me = me
        w.progress = prog
        if loc.course >= 0 && loc.speed > 0.7 { w.heading = loc.course }
        walk = w
        // Premier calcul, sortie d'itinéraire (position assez précise), ou nouvel essai chaque minute sans réponse
        let since = Date().timeIntervalSince(lastRouteAt)
        let left = g.needsReroute && loc.horizontalAccuracy < 65 && since > 15
        if routeTask == nil, guide == nil || left || (w.noRoute && since > 60) { requestRoute(me, target) }
        // Virage à l'approche : courte vibration, une fois par manœuvre
        if let step = w.step, let i = prog.step, let m = prog.toManeuver, m < 20, WalkText.isTurn(step), !vibratedSteps.contains(i) {
            vibratedSteps.insert(i)
            AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        }
        refreshWalk()
        if prog.arrived { onWalkArrived() }
    }

    private func requestRoute(_ me: LatLon, _ target: LatLon) {
        lastRouteAt = Date()
        if guide == nil { walk?.routing = true }
        routeTask = Task {
            let route = try? await Api.shared.walk(from: me, to: target)
            // Étape terminée entre-temps : clearLeg a annulé cette tâche
            guard !Task.isCancelled else { return }
            routeTask = nil
            guard var w = walk else { return }
            w.routing = false
            if let route {
                let g = WalkGuide(route: route, target: target)
                guide = g
                w.route = route
                w.noRoute = false
                // Les index de l'ancien itinéraire ne valent plus rien
                w.progress = g.update(w.me ?? me, accuracy: 10)
                vibratedSteps = []
            } else if guide == nil {
                // Pas encore d'itinéraire : à vol d'oiseau en attendant le prochain essai
                guide = WalkGuide(route: nil, target: target)
                w.noRoute = true
            }
            walk = w
            refreshWalk()
        }
    }

    private func refreshWalk() {
        guard var w = walk, !w.arrived else { return }
        let eta = w.progress?.secondsLeft ?? WalkGuide.seconds(Double(w.leg.meters))
        let margin = parseDate(w.nextDeparture).map { Int($0.timeIntervalSinceNow) - eta }
        w.margin = margin
        walk = w
        if let margin {
            // Bien en avance : position approximative (batterie) ; à l'approche du départ, guidage fin
            followLocation(margin > WalkGuide.early + 600 ? .early : .high)
            if margin > WalkGuide.early { earlyStart = true }
        }
        publish(walkAlert(w, eta: eta))
    }

    private func walkAlert(_ w: WalkState, eta: Int) -> CompanionAlert? {
        let line = WalkText.line(w.leg.nextLine, w.leg.nextMode)
        if w.nextCancelled {
            return once("nextCancelled") ? CompanionAlert(title: t("companion.cancelled"), body: line) : nil
        }
        guard let margin = w.margin, w.progress?.arrived != true else { return nil }
        let time = formatTime(w.nextDeparture)
        // Le véhicule risque de partir avant l'arrivée à l'arrêt
        if margin < -30 && w.progress != nil {
            guard once("late") else { return nil }
            return CompanionAlert(title: t("app.walk.lateTitle", ["line": line]),
                                  body: t("app.walk.lateBody", ["time": time, "minutes": WalkText.minutes(eta)]), urgent: true)
        }
        // Heure de partir atteinte (guidage lancé en avance) : rappel
        if earlyStart && margin <= WalkGuide.leaveMargin && once("leave") {
            return CompanionAlert(title: t("app.walk.leaveTitle"), body: t("app.walk.leaveBody", [
                "minutes": WalkText.minutes(eta), "name": w.leg.to.name, "line": line, "time": time,
            ]))
        }
        return nil
    }

    private func onWalkArrived() {
        guard let p = plan, let w = walk, !w.arrived else { return }
        walk?.arrived = true
        // À l'arrêt (sauf si l'on y était déjà en lançant le guidage) : ligne, départ et quai
        if let next = p.leg(p.current + 1)?.ride, Date().timeIntervalSince(legStartedAt) > 20, once("atStop") {
            let dep = w.nextDeparture ?? next.departure
            var parts = [WalkText.line(next.line, next.mode) + " → " + next.headsign]
            if let dep { parts.append(formatTime(dep) + " (" + t("app.walk.inMinutes", ["minutes": minutesUntil(dep)]) + ")") }
            if let q = w.nextPlatform ?? next.board.platform { parts.append(WalkText.platform(q, next.mode)) }
            notify(CompanionAlert(title: t("app.walk.atStop", ["name": w.leg.to.name]), body: parts.joined(separator: " · ")))
        }
        enterLeg(p.current + 1)
    }

    // MARK: En course

    private func startRide(_ leg: PlanRide) {
        ride = RideState(leg: leg, alightIndex: leg.alightIndex ?? 0)
        if !noGps { followLocation(.normal) }
        publish()
        legTasks.append(Task {
            var found: TrainDetailResponse?
            while found == nil && !Task.isCancelled {
                found = try? await Api.shared.train(leg.ref, date: leg.date, stop: leg.board.stopId)
                if found == nil { try? await Task.sleep(nanoseconds: 5_000_000_000) }
            }
            guard let d = found, !d.stops.isEmpty, !Task.isCancelled else { return }
            let coordinates = (try? await Api.shared.trainShape(leg.ref, date: leg.date))?.coordinates ?? []
            guard !Task.isCancelled else { return }
            let shape = coordinates.compactMap { $0.count >= 2 ? LatLon(lat: $0[1], lon: $0[0]) : nil }
            track(leg, d, shape)
        })
    }

    private func track(_ leg: PlanRide, _ d: TrainDetailResponse, _ shape: [LatLon]) {
        let board = leg.boardIndex(in: d)
        let alight = leg.alightIndex(in: d, board: board)
        let tr = CompanionTracker(detail: d, shape: shape, boardIndex: board, alightIndex: alight)
        // Montée déjà confirmée, ou même véhicule que l'étape précédente : à bord
        if plan?.boarded == true || leg.staySeated { tr.confirmBoarded() }
        tracker = tr
        var r = RideState(leg: leg, alightIndex: alight)
        r.detail = d
        r.shape = shape
        ride = r
        follow(leg)
        // Horloge : heure d'arrivée et progression par l'API recalculées toutes les 10 s
        every(10) { [weak self] in self?.refreshRide() }
        refreshRide()
    }

    /// Course relue par le flux continu de l'API, avec relecture de secours si le flux se tait
    private func follow(_ leg: PlanRide) {
        let key = [leg.ref, leg.date.map { String($0) } ?? "", leg.board.stopId ?? ""]
            .joined(separator: "~").trimmingCharacters(in: CharacterSet(charactersIn: "~"))
        legTasks.append(Task {
            for await ev in Api.shared.live([("trains", key)]) {
                if Task.isCancelled { break }
                guard ev.type == "train", let d = try? Api.shared.decoder.decode(TrainDetailResponse.self, from: ev.data) else { continue }
                lastLiveEvent = Date()
                tracker?.updateDetail(d)
                refreshRide()
            }
        })
        every(30) { [weak self] in
            guard let self, Date().timeIntervalSince(self.lastLiveEvent) > 60,
                  let d = try? await Api.shared.train(leg.ref, date: leg.date, stop: leg.board.stopId), !Task.isCancelled else { return }
            self.tracker?.updateDetail(d)
            self.refreshRide()
        }
    }

    private func refreshRide() {
        guard let tr = tracker, let p = plan, var r = ride, !finished else { return }
        let prog = tr.progress(Date())
        r.progress = prog
        r.detail = tr.detail
        r.vehicle = tr.vehicleOnLine()
        ride = r
        if tr.boarded && !p.boarded {
            plan?.boarded = true
            save()
        }
        let alert = rideAlert(tr, prog)
        switch prog.phase {
        case .arrived:
            if let alert { notify(alert) }
            enterLeg(p.current + 1)
            return
        case .cancelled:
            // Laisse le temps de choisir un autre départ, sans GPS, puis le suivi se ferme
            stopLocation()
            if endTask == nil { endLater(10 * 60) }
        default:
            endTask?.cancel()
            endTask = nil
            let near = (0...2).contains(prog.remaining) || (prog.metersLeft ?? .greatestFiniteMagnitude) < 2_000
            followLocation(near ? .high : .normal)
        }
        publish(alert)
    }

    private func arrivedAtDestination() {
        guard let p = plan, !finished else { return }
        finished = true
        // Fin voulue : rien à reprendre à la prochaine ouverture
        clearSaved()
        stopLocation()
        legTasks.forEach { $0.cancel() }
        legTasks = []
        routeTask?.cancel()
        // Descente à destination : l'alerte d'arrivée de la course a déjà prévenu
        if ride == nil && Date().timeIntervalSince(legStartedAt) > 15 && once("destination") {
            notify(CompanionAlert(title: t("companion.arrived"), body: p.destination ?? ""))
        }
        publish()
        live.end(after: 5 * 60)
        endLater(60)
    }

    private func endLater(_ seconds: Double) {
        endTask?.cancel()
        endTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !Task.isCancelled { stop() }
        }
    }

    // MARK: Position

    /// GPS du téléphone, au rythme demandé par l'étape. Il reste actif même bien en avance : c'est lui qui
    /// garde l'app éveillée écran éteint, et permet donc les rappels.
    private func followLocation(_ r: Rate) {
        guard !noGps, rate != r else { return }
        rate = r
        switch r {
        case .early: manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        case .normal: manager.desiredAccuracy = kCLLocationAccuracyBest
        case .high: manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        }
        manager.distanceFilter = kCLDistanceFilterNone
        manager.startUpdatingLocation()
    }

    private func stopLocation() {
        rate = nil
        manager.stopUpdatingLocation()
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            for l in locations { self.onLocation(l) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    private func onLocation(_ l: CLLocation) {
        guard !finished, l.horizontalAccuracy >= 0 else { return }
        if walk != nil {
            onWalkFix(l)
        } else if let tr = tracker {
            tr.onFix(Fix(lat: l.coordinate.latitude, lon: l.coordinate.longitude, accuracy: l.horizontalAccuracy,
                         speed: l.speed >= 0 ? l.speed : nil, time: l.timestamp))
            ride?.me = LatLon(lat: l.coordinate.latitude, lon: l.coordinate.longitude)
            refreshRide()
        }
    }

    // MARK: Textes

    /// Ligne principale de l'encart de la page Course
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

    /// Vrai la première fois seulement pour cette étape
    private func once(_ key: String) -> Bool { alerted.insert("\(plan?.current ?? 0):\(key)").inserted }

    /// Alerte de la course, une fois par phase ; à la descente, elle annonce aussi la suite du trajet
    private func rideAlert(_ tr: CompanionTracker, _ p: CompanionProgress) -> CompanionAlert? {
        guard let pl = plan else { return nil }
        let stops = tr.detail.stops
        let name = stops.indices.contains(tr.alightIndex) ? stops[tr.alightIndex].name : ""
        let train = tr.detail.train.mode == Mode.train
        switch p.phase {
        case .nextIsYours:
            // « Descendez maintenant » remplace « au prochain arrêt » si l'on y arrive directement
            guard !alerted.contains("\(pl.current):now"), once("next") else { return nil }
            return CompanionAlert(title: t("companion.getOffNext"),
                                  body: t(train ? "app.companion.nextIsYoursTrain" : "app.companion.nextIsYoursBus", ["name": name]))
        case .getOffNow:
            guard once("now") else { return nil }
            var body = t("app.companion.getOffNow", ["name": name])
            if let hint = nextHint(pl) { body += " " + hint }
            return CompanionAlert(title: t("app.companion.getOffNowTitle"), body: body, urgent: true)
        case .arrived:
            // Pas d'alerte « arrivé » si l'étape commence déjà arrivée
            guard Date().timeIntervalSince(legStartedAt) > 15, once("arrived") else { return nil }
            return CompanionAlert(title: t("companion.arrived"), body: nextHint(pl) ?? name)
        case .missed:
            guard once("missed") else { return nil }
            return CompanionAlert(title: t("app.companion.missed", ["name": name]), body: t("app.companion.missedHint"), urgent: true)
        case .cancelled:
            guard once("cancelled") else { return nil }
            return CompanionAlert(title: t("companion.cancelled"), body: name)
        case .waiting, .riding:
            return nil
        }
    }

    /// Ce qui suit la descente : « Ensuite : bus 4 à 12:34 »
    private func nextHint(_ p: CompanionPlan) -> String? {
        let after = p.leg(p.current + 1)
        if let r = after?.ride ?? p.leg(p.current + 2)?.ride {
            return t("app.walk.thenRide", ["line": WalkText.line(r.line, r.mode), "time": formatTime(r.departure)])
        }
        guard let w = after?.walk else { return nil }
        return t("app.walk.thenWalk", ["name": w.to.name])
    }

    private func notify(_ a: CompanionAlert) {
        let content = UNMutableNotificationContent()
        content.title = a.title
        content.body = a.body
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        content.userInfo = ["url": Self.url]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "companion-alert", content: content, trigger: nil))
        UINotificationFeedbackGenerator().notificationOccurred(a.urgent ? .error : .warning)
    }

    // MARK: Live Activity

    private func publish(_ alert: CompanionAlert? = nil) {
        if let alert { notify(alert) }
        guard let p = plan else { return }
        var s = CompanionAttributes.ContentState(title: p.destination ?? "", headline: t("companion.title"), url: Self.url)
        if finished {
            s.setLine(p.rides.last)
            s.headline = t("companion.arrived")
            s.progress = 1
            s.ended = true
            s.chip = "✓"
        } else if let w = walk {
            s.setLine(p.nextRide)
            fill(&s, walk: w)
        } else if let r = ride {
            s.setLine(r.leg)
            fill(&s, ride: r)
        }
        live.update(s, alert: alert)
    }

    private func fill(_ s: inout CompanionAttributes.ContentState, walk w: WalkState) {
        s.walking = true
        let left = w.progress?.metersLeft ?? Double(w.leg.meters)
        if let leave = w.leaveAt() {
            s.headline = t("app.walk.leaveAt", ["time": formatTime(leave)])
            s.chip = formatTime(leave)
        } else if let step = w.step, let m = w.progress?.toManeuver {
            s.headline = WalkText.distance(m) + " · " + WalkText.instruction(step)
            s.chip = WalkText.distance(m)
        } else {
            s.headline = t("app.walk.walkTo", ["name": w.leg.to.name])
            if let p = w.progress { s.chip = t("app.walk.chipMinutes", ["minutes": WalkText.minutes(p.secondsLeft)]) }
        }
        var parts: [String] = []
        if w.step != nil { parts.append(w.leg.to.name) }
        if left > 0 { parts.append(WalkText.distance(left)) }
        if let m = w.margin { parts.append(WalkText.margin(m)) }
        s.title = parts.joined(separator: " · ")
        let total = max(1, guide?.length ?? Double(w.leg.meters))
        s.progress = w.progress == nil ? 0 : min(1, max(0, (total - left) / total))
        s.urgent = (w.margin ?? 0) < -30
    }

    private func fill(_ s: inout CompanionAttributes.ContentState, ride r: RideState) {
        s.title = t("companion.alightAt", ["name": r.leg.alight.name])
        guard let d = r.detail, let p = r.progress else { return }
        if d.stops.indices.contains(r.alightIndex) {
            s.title = t("companion.alightAt", ["name": d.stops[r.alightIndex].name])
        }
        s.headline = headline(p, d, alight: r.alightIndex)
        s.arrival = p.arrival
        switch p.phase {
        case .riding, .nextIsYours, .getOffNow:
            s.urgent = p.phase != .riding
            s.remaining = p.remaining
            // Unité seule (« arrêts ») : le nombre est affiché en grand juste au-dessus
            s.stopsText = t("app.companion.chipStops", ["count": p.remaining])
                .replacingOccurrences(of: "\(p.remaining)", with: "").trimmingCharacters(in: .whitespaces)
            s.progress = fraction(p, d, alight: r.alightIndex)
            s.chip = p.phase == .riding ? "\(p.remaining)" : t("app.companion.chipGetOff")
        case .waiting:
            let board = d.stops.first { $0.isSelected }
            let dep = board?.estimatedDeparture ?? board?.scheduledDeparture ?? r.leg.departure
            s.headline = t("app.walk.waitFor", ["line": WalkText.line(d.train.line, d.train.mode), "time": formatTime(dep)])
            if let dep { s.chip = formatTime(dep) }
        case .missed:
            s.urgent = true
            s.chip = "!"
        case .cancelled:
            s.chip = "✕"
        case .arrived:
            s.chip = "✓"
        }
    }

    // MARK: Reprise

    private func save() {
        guard let plan, let data = try? JSONEncoder().encode(plan) else { return }
        UserDefaults.standard.set(data, forKey: Self.savedKey)
    }

    private func clearSaved() { UserDefaults.standard.removeObject(forKey: Self.savedKey) }
}

private extension CompanionAttributes.ContentState {
    mutating func setLine(_ r: PlanRide?) {
        lineShort = r?.line?.shortName ?? ""
        lineColor = r?.line?.color
        lineText = r?.line?.textColor
    }
}
