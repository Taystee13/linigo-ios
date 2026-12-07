import Foundation
import CoreLocation
import UserNotifications
import UIKit
import Observation
import ActivityKit

/// Mode compagnon en cours (CompanionSession.kt + CompanionService.kt d'Android) : suit la position du
/// téléphone, écran éteint compris, tient la Live Activity à jour et prévient de la descente.
/// La position reste sur le téléphone ; seule la course est relue auprès de l'API.
@Observable
@MainActor
final class CompanionSession: NSObject, CLLocationManagerDelegate {
    static let shared = CompanionSession()

    private(set) var ref: String?
    private(set) var date: Int?
    private(set) var boardStopId: String?
    private(set) var alightIndex = 0
    private(set) var detail: TrainDetailResponse?
    private(set) var progress: CompanionProgress?
    /// Pas d'autorisation de localisation : suivi par l'API seulement
    private(set) var noGps = false

    @ObservationIgnored private var tracker: CompanionTracker?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var finishTask: Task<Void, Never>?
    @ObservationIgnored private var lastLiveEvent = Date.distantPast
    @ObservationIgnored private var startedAt = Date()
    @ObservationIgnored private var alerted: Set<String> = []
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var highRate: Bool?
    @ObservationIgnored private var activity: Activity<CompanionAttributes>?
    @ObservationIgnored private var lastState: CompanionAttributes.ContentState?

    private static let maxDuration: TimeInterval = 3 * 3600

    override init() {
        super.init()
        manager.delegate = self
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    var isActive: Bool { ref != nil }

    func isFollowing(_ ref: String) -> Bool { self.ref == ref }

    /// Lance le suivi jusqu'à l'arrêt de descente choisi dans la liste des arrêts
    func start(ref: String, date: Int?, boardStopId: String?, alightIndex: Int, detail: TrainDetailResponse?) {
        stopTracking(endActivity: true)
        self.ref = ref
        self.date = date
        self.boardStopId = boardStopId
        self.alightIndex = alightIndex
        self.detail = detail
        progress = nil
        alerted = []
        startedAt = Date()
        highRate = nil

        Task {
            // Autorisations : notifications (alertes de descente) et position (suivi écran éteint)
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            let located = await LocationProvider.shared.requestPermission()
            noGps = !located
            if located {
                manager.allowsBackgroundLocationUpdates = true
                manager.showsBackgroundLocationIndicator = true
            }
        }

        tasks.append(Task {
            var d = detail
            while d == nil && !Task.isCancelled {
                d = try? await Api.shared.train(ref, date: date, stop: boardStopId)
                if d == nil { try? await Task.sleep(nanoseconds: 5_000_000_000) }
            }
            guard let d, !Task.isCancelled, self.ref == ref else { return }
            let shape = ((try? await Api.shared.trainShape(ref, date: date))?.coordinates ?? [])
                .compactMap { c in c.count >= 2 ? LatLon(lat: c[1], lon: c[0]) : nil }
            guard self.ref == ref else { return }
            let board = max(0, d.stops.firstIndex { $0.isSelected } ?? 0)
            let alight = d.stops.indices.contains(alightIndex) ? alightIndex : d.stops.count - 1
            self.alightIndex = alight
            tracker = CompanionTracker(detail: d, shape: shape, boardIndex: board, alightIndex: alight)
            startActivity(d)
            refresh()
            follow(ref, date, boardStopId)
            // Horloge : heure d'arrivée et progression par l'API recalculées toutes les 10 s
            tasks.append(Task {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 10_000_000_000)
                    refresh()
                    if Date().timeIntervalSince(startedAt) > Self.maxDuration { stop() }
                }
            })
        })
    }

    /// « Je suis à bord » : le voyageur confirme lui-même la montée
    func confirmBoarded() {
        tracker?.confirmBoarded()
        refresh()
    }

    func stop() {
        stopTracking(endActivity: true)
        ref = nil
        detail = nil
        progress = nil
    }

    private func stopTracking(endActivity: Bool) {
        tasks.forEach { $0.cancel() }
        tasks = []
        finishTask?.cancel()
        finishTask = nil
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        tracker = nil
        if endActivity { endLiveActivity(dismissAfter: 0) }
    }

    /// Course relue par le flux continu de l'API, avec relecture de secours si le flux se tait
    private func follow(_ ref: String, _ date: Int?, _ board: String?) {
        let key = [ref, date.map(String.init) ?? "", board ?? ""].joined(separator: "~").trimmingCharacters(in: CharacterSet(charactersIn: "~"))
        tasks.append(Task {
            for await ev in Api.shared.live([("trains", key)]) {
                if Task.isCancelled { break }
                guard ev.type == "train", let d = try? Api.shared.decoder.decode(TrainDetailResponse.self, from: ev.data) else { continue }
                lastLiveEvent = Date()
                onDetail(d)
            }
        })
        tasks.append(Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                if Date().timeIntervalSince(lastLiveEvent) > 60, let d = try? await Api.shared.train(ref, date: date, stop: board) {
                    onDetail(d)
                }
            }
        })
    }

    private func onDetail(_ d: TrainDetailResponse) {
        tracker?.updateDetail(d)
        refresh()
    }

    /// GPS du téléphone : précision fine à l'approche de la descente, plus économe en route
    private func followLocation(high: Bool) {
        guard !noGps, highRate != high else { return }
        highRate = high
        manager.desiredAccuracy = high ? kCLLocationAccuracyBestForNavigation : kCLLocationAccuracyBest
        manager.distanceFilter = high ? kCLDistanceFilterNone : 10
        manager.startUpdatingLocation()
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let fixes = locations.map {
            Fix(lat: $0.coordinate.latitude, lon: $0.coordinate.longitude, accuracy: $0.horizontalAccuracy,
                speed: $0.speed >= 0 ? $0.speed : nil, time: $0.timestamp)
        }
        Task { @MainActor in
            for f in fixes { self.tracker?.onFix(f) }
            self.refresh()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    private func refresh() {
        guard let tr = tracker else { return }
        let p = tr.progress()
        progress = p
        detail = tr.detail
        let finished = p.phase == .arrived || p.phase == .cancelled
        if !finished {
            let near = (0...2).contains(p.remaining) || (p.metersLeft ?? .greatestFiniteMagnitude) < 2_000
            followLocation(high: near)
        }
        let alert = alertIfNeeded(tr, p)
        updateActivity(tr, p, alert: alert)
        if finished && finishTask == nil {
            manager.stopUpdatingLocation()
            finishTask = Task {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                if !Task.isCancelled { stop() }
            }
        }
    }

    // MARK: Textes

    private func stopName(_ tr: CompanionTracker) -> String {
        tr.detail.stops.indices.contains(tr.alightIndex) ? tr.detail.stops[tr.alightIndex].name : ""
    }

    /// Ligne principale, la même dans l'app et sur la Live Activity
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

    /// Alerte de descente (une fois par étape) : notification, vibration ; renvoie le texte pour la Live Activity
    private func alertIfNeeded(_ tr: CompanionTracker, _ p: CompanionProgress) -> (String, String)? {
        let key: String
        switch p.phase {
        case .nextIsYours: key = "next"
        case .getOffNow: key = "now"
        case .arrived: key = "arrived"
        case .missed: key = "missed"
        case .cancelled: key = "cancelled"
        default: return nil
        }
        let firstEver = alerted.isEmpty
        guard alerted.insert(key).inserted else { return nil }
        // « Descendez maintenant » remplace « au prochain arrêt » si l'on y arrive directement
        if key == "next" && alerted.contains("now") { return nil }
        // Pas d'alerte « arrivé » si le suivi commence déjà arrivé
        if key == "arrived" && firstEver && Date().timeIntervalSince(startedAt) < 15 { return nil }
        let name = stopName(tr)
        let bus = tr.detail.train.mode != Mode.train
        let title: String, body: String
        switch p.phase {
        case .nextIsYours:
            title = t("companion.getOffNext")
            body = t(bus ? "app.companion.nextIsYoursBus" : "app.companion.nextIsYoursTrain", ["name": name])
        case .getOffNow:
            title = t("app.companion.getOffNowTitle")
            body = t("app.companion.getOffNow", ["name": name])
        case .arrived:
            title = t("companion.arrived")
            body = name
        case .missed:
            title = t("app.companion.missed", ["name": name])
            body = t("app.companion.missedHint")
        default:
            title = t("companion.cancelled")
            body = name
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        content.userInfo = ["url": courseURL(tr)]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "companion-alert", content: content, trigger: nil))
        let haptic = UINotificationFeedbackGenerator()
        haptic.notificationOccurred(p.phase == .getOffNow || p.phase == .missed ? .error : .warning)
        return (title, body)
    }

    private func courseURL(_ tr: CompanionTracker) -> String {
        var c = URLComponents()
        c.scheme = "linigo"
        c.host = "course"
        c.queryItems = [
            URLQueryItem(name: "ref", value: ref),
            URLQueryItem(name: "date", value: date.map(String.init)),
            URLQueryItem(name: "stop", value: boardStopId),
        ]
        return c.url?.absoluteString ?? "linigo://"
    }

    // MARK: Live Activity

    private func startActivity(_ d: TrainDetailResponse) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled, let tr = tracker else { return }
        // Une seule Live Activity linigo à la fois
        for a in Activity<CompanionAttributes>.activities {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
        let attrs = CompanionAttributes(
            lineShort: d.train.line.shortName, lineColor: d.train.line.color, lineText: d.train.line.textColor,
            mode: d.train.mode, alightName: stopName(tr), url: courseURL(tr)
        )
        let state = contentState(tr, tr.progress())
        lastState = state
        activity = try? Activity.request(attributes: attrs, content: ActivityContent(state: state, staleDate: nil))
    }

    private func contentState(_ tr: CompanionTracker, _ p: CompanionProgress) -> CompanionAttributes.ContentState {
        let d = tr.detail
        let counting = p.phase == .riding || p.phase == .nextIsYours || p.phase == .getOffNow
        let urgent = p.phase == .nextIsYours || p.phase == .getOffNow || p.phase == .missed
        let chip: String
        switch p.phase {
        case .nextIsYours, .getOffNow: chip = t("app.companion.chipGetOff")
        case .riding: chip = "\(p.remaining)"
        case .arrived: chip = "✓"
        default: chip = ""
        }
        return CompanionAttributes.ContentState(
            title: t("companion.alightAt", ["name": stopName(tr)]),
            headline: headline(p, d, alight: tr.alightIndex),
            // Unité seule (« arrêts ») : le nombre est affiché en grand juste au-dessus
            stopsText: counting ? t("app.companion.chipStops", ["count": p.remaining])
                .replacingOccurrences(of: "\(p.remaining)", with: "").trimmingCharacters(in: .whitespaces) : "",
            remaining: counting ? p.remaining : nil,
            progress: counting ? fraction(p, d, alight: tr.alightIndex) : (p.phase == .arrived ? 1 : 0),
            arrival: p.arrival,
            urgent: urgent,
            ended: p.phase == .arrived || p.phase == .cancelled,
            chip: chip
        )
    }

    private func updateActivity(_ tr: CompanionTracker, _ p: CompanionProgress, alert: (String, String)?) {
        guard let activity else { return }
        let state = contentState(tr, p)
        // Rien de neuf : pas de mise à jour (le système limite leur nombre)
        if state == lastState && alert == nil { return }
        lastState = state
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(15 * 60))
        Task {
            if let alert {
                // Alerte : l'écran s'allume et la Dynamic Island s'ouvre
                await activity.update(content, alertConfiguration: AlertConfiguration(title: "\(alert.0)", body: "\(alert.1)", sound: .default))
            } else {
                await activity.update(content)
            }
            if state.ended { endLiveActivity(dismissAfter: 5 * 60) }
        }
    }

    private func endLiveActivity(dismissAfter: TimeInterval) {
        guard let a = activity else { return }
        activity = nil
        let final = lastState.map { ActivityContent(state: $0, staleDate: nil) }
        Task {
            await a.end(final, dismissalPolicy: dismissAfter > 0 ? .after(Date().addingTimeInterval(dismissAfter)) : .immediate)
        }
    }
}
