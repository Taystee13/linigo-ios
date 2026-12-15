import Foundation

/// Où en est le piéton sur son itinéraire.
struct WalkProgress: Equatable {
    /// Distance restante (le long de l'itinéraire ; à vol d'oiseau majorée sans itinéraire)
    let metersLeft: Double
    let secondsLeft: Int
    /// Prochaine manœuvre (index dans route.steps), nil sans itinéraire
    let step: Int?
    /// Distance jusqu'à cette manœuvre
    let toManeuver: Double?
    let offRoute: Bool
    /// Cap à vol d'oiseau vers la cible (flèche de secours)
    let bearingToTarget: Double
    let arrived: Bool
}

/// Guidage à pied le long de l'itinéraire de /v1/walk (WalkGuide.kt d'Android) : position projetée sur le
/// tracé, prochaine manœuvre, sortie d'itinéraire (recalcul demandé après deux positions de suite hors du
/// tracé). Sans itinéraire (API indisponible), guidage à vol d'oiseau vers la cible.
final class WalkGuide {
    /// 80 m/min, comme l'API et le site
    static let speed = 80.0 / 60.0
    /// Marge gardée avant le départ du véhicule pour annoncer l'heure à laquelle partir (secondes)
    static let leaveMargin = 180
    /// Au-delà de cette avance, on est « en avance » : heure de départ affichée, GPS ménagé
    static let early = leaveMargin + 300
    private static let arriveMeters = 20.0
    private static let offRouteMeters = 30.0
    private static let passedMeters = 3.0

    let route: WalkRoute?
    let target: LatLon
    private let geometry: RouteGeometry?
    /// Position de chaque manœuvre le long du tracé, dans l'ordre (jamais en arrière)
    private let stepAlong: [Double]
    private var lastAlong: Double?
    private var offCount = 0

    init(route: WalkRoute?, target: LatLon) {
        self.route = route
        self.target = target
        let path = (route?.coordinates ?? []).compactMap { $0.count >= 2 ? LatLon(lat: $0[1], lon: $0[0]) : nil }
        let g = RouteGeometry(path: path, stops: [])
        geometry = g.isUsable ? g : nil
        var last = 0.0
        var along: [Double] = []
        if g.isUsable, let route {
            for s in route.steps {
                last = max(last, g.project(LatLon(lat: s.lat, lon: s.lon), lastAlong: last).along)
                along.append(last)
            }
        }
        stepAlong = along
    }

    var length: Double? { geometry?.length }

    /// Deux positions de suite à l'écart du tracé : il faut un nouvel itinéraire
    var needsReroute: Bool { geometry != nil && offCount >= 2 }

    static func seconds(_ meters: Double) -> Int { Int(meters / speed) }

    func update(_ me: LatLon, accuracy: Double) -> WalkProgress {
        let straight = RouteGeometry.distance(me, target)
        let bearing = RouteGeometry.bearing(me, target)
        guard let g = geometry else {
            // Les rues ne vont pas en ligne droite : distance majorée d'un quart
            let left = straight * 1.25
            return WalkProgress(metersLeft: left, secondsLeft: Self.seconds(left), step: nil, toManeuver: nil,
                                offRoute: false, bearingToTarget: bearing, arrived: straight < Self.arriveMeters)
        }
        let p = g.project(me, lastAlong: lastAlong)
        let off = p.offset > Self.offRouteMeters + min(accuracy, 40)
        offCount = off ? offCount + 1 : 0
        // Hors du tracé, on garde la dernière position connue dessus
        let along = off ? (lastAlong ?? p.along) : p.along
        lastAlong = along
        let left = max(0, g.length - along) + (off ? p.offset : 0)
        let next = stepAlong.indices.first { $0 >= 1 && stepAlong[$0] > along + Self.passedMeters }
        let arrived = straight < Self.arriveMeters || (!off && g.length - along < 10)
        return WalkProgress(metersLeft: left, secondsLeft: Self.seconds(left), step: next,
                            toManeuver: next.map { max(0, stepAlong[$0] - along) },
                            offRoute: off, bearingToTarget: bearing, arrived: arrived)
    }
}

/// Textes du guidage à pied, composés dans la langue de l'app à partir des étapes structurées de l'API.
enum WalkText {
    /// « dans 4 h 05 » ou « dans 35 min » : délai avant de partir
    static func delay(_ minutes: Int) -> String {
        minutes >= 60
            ? t("app.walk.inHours", ["hours": minutes / 60, "minutes": String(format: "%02d", minutes % 60)])
            : t("app.walk.inMinutes", ["minutes": max(0, minutes)])
    }

    static func instruction(_ s: WalkStep) -> String {
        if s.maneuver == "arrive" { return t("app.walk.arrive") }
        if s.way == "crossing" { return t("app.walk.cross") }
        if s.way == "steps" { return t("app.walk.takeSteps") }
        let key = "app.walk.m.\(s.maneuver)"
        return t(Messages.shared.has(key) ? key : "app.walk.m.continue", ["target": s.name ?? t("app.walk.way.\(s.way)")])
    }

    /// « 50 m » (arrondi à 5 m sous 100 m), « 850 m », « 1,2 km »
    static func distance(_ meters: Double, lang: String = appLang) -> String {
        if meters < 100 { return "\(max(5, Int((meters / 5).rounded()) * 5)) m" }
        if meters < 1_000 { return "\(Int((meters / 10).rounded()) * 10) m" }
        return String(format: "%.1f km", locale: Locale(identifier: lang), meters / 1_000)
    }

    /// Minutes à pied, au moins 1
    static func minutes(_ seconds: Int) -> Int { max(1, (seconds + 30) / 60) }

    /// Manœuvre qui mérite une vibration à l'approche (pas « tout droit »)
    static func isTurn(_ s: WalkStep) -> Bool { !["depart", "continue", "arrive"].contains(s.maneuver) }

    /// « bus 4 », « train IC »
    static func line(_ line: LineInfo?, _ mode: String?) -> String {
        let kind = ["train", "tram", "metro"].contains(mode ?? "") ? mode! : "bus"
        return [t("app.walk.mode.\(kind)"), line?.shortName].compactMap { $0 }.joined(separator: " ")
    }

    /// « Voie 7 » pour un train, « Quai B » pour un bus ou un tram
    static func platform(_ platform: String, _ mode: String?) -> String {
        t(mode == Mode.train ? "app.walk.track" : "app.walk.platform", ["platform": platform])
    }

    /// Avance à l'arrêt, en secondes (négative : en retard)
    static func margin(_ seconds: Int) -> String {
        if seconds < -30 { return t("app.walk.marginLate") }
        if seconds < 60 { return t("app.walk.marginTight") }
        return t("app.walk.marginAhead", ["minutes": seconds / 60])
    }
}
