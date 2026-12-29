import SwiftUI
import Observation

extension PlanRide {
    func boardIndex(in d: TrainDetailResponse) -> Int {
        d.stops.firstIndex { $0.isSelected } ?? d.stops.firstIndex { $0.stopId == board.stopId } ?? 0
    }

    /// Arrêt de descente dans la course lue : index planifié, identifiant, nom, puis le plus proche du lieu de descente
    func alightIndex(in d: TrainDetailResponse, board: Int) -> Int {
        let stops = d.stops
        if let i = alightIndex, stops.indices.contains(i), i > board { return i }
        let after = stops.indices.filter { $0 > board }
        if let i = after.first(where: { stops[$0].stopId == alight.stopId }) { return i }
        if let i = after.first(where: { stops[$0].name.caseInsensitiveCompare(alight.name) == .orderedSame }) { return i }
        if let target = alight.latLon {
            let near = after.compactMap { i -> (Int, Double)? in
                guard let la = stops[i].lat, let lo = stops[i].lon else { return nil }
                return (i, RouteGeometry.distance(target, LatLon(lat: la, lon: lo)))
            }
            if let best = near.min(by: { $0.1 < $1.1 }) { return best.0 }
        }
        return max(0, stops.count - 1)
    }
}

/// Détail (temps réel, matériel, perturbations) de chaque course du trajet, relu toutes les minutes.
@Observable
@MainActor
final class RideDetails {
    private(set) var byLeg: [Int: TrainDetailResponse] = [:]

    func follow(_ legs: [PlanLeg]) async {
        byLeg = [:]
        while !Task.isCancelled {
            for (i, leg) in legs.enumerated() {
                guard let r = leg.ride else { continue }
                let key = CourseCache.key(r.ref, r.date, r.board.stopId)
                if byLeg[i] == nil, let d = CourseCache.get(key) { byLeg[i] = d }
                if let d = try? await Api.shared.train(r.ref, date: r.date, stop: r.board.stopId) {
                    if Task.isCancelled { return }
                    CourseCache.put(key, d)
                    byLeg[i] = d
                }
            }
            try? await Task.sleep(nanoseconds: 60_000_000_000)
        }
    }
}

/// Course suivie en ce moment : sa liste d'arrêts suit le véhicule
struct LiveRide {
    let index: Int
    let ui: RideUi
    let openMap: () -> Void
}

/// Une course du trajet, comme sur sa page : perturbations, dessin du matériel et équipements, puis les arrêts de la
/// montée à la descente (temps réel, véhicule sur la ligne).
struct RideSection: View {
    let leg: PlanRide
    let d: TrainDetailResponse
    var showVehicle = true
    /// Pendant le guidage : liste à défilement propre qui suit le véhicule d'arrêt en arrêt (comme la page Course)
    var live: RideUi? = nil

    var body: some View {
        let last = max(0, d.stops.count - 1)
        let board = min(leg.boardIndex(in: d), last)
        let alight = min(max(live?.alightIndex ?? leg.alightIndex(in: d, board: board), board), last)
        VStack(alignment: .leading, spacing: 4) {
            if !(d.alerts ?? []).isEmpty { AlertsGroup(alerts: d.alerts ?? [], compact: true) }
            if showVehicle {
                Group {
                    if d.train.operator_ == "sncb" && d.train.mode == Mode.bus { ReplacementBusCard(d: d) } else { CompositionCard(d: d) }
                }
                .padding(.horizontal, 12)
            }
            if let live {
                // La liste suit le véhicule dès qu'il a dépassé la montée, sinon elle montre la montée
                let vehicle = live.vehicle ?? (d.progress == "arrived" || d.progress == "cancelled" ? nil : d.vehicleProgress)
                let focus = vehicle.flatMap { $0.afterStop >= board ? $0.afterStop : nil } ?? live.progress?.nextStop ?? board
                StopsFocus(stops: d.stops, mode: d.train.mode, height: 380, alightIndex: alight, focusIndex: min(max(0, focus), last), progress: vehicle)
            } else if !d.stops.isEmpty {
                let range = (board...alight).filter { $0 == board || $0 == alight || !d.stops[$0].isSkipped }
                VStack(spacing: 0) {
                    ForEach(Array(range.enumerated()), id: \.element) { k, i in
                        TimelineRow(s: d.stops[i], index: k, count: range.count, mode: d.train.mode, isAlight: i == alight)
                    }
                }
            }
        }
        .padding(.vertical, 6)
    }
}

/// Le trajet en quelques lignes : où monter, dans quoi, où descendre (CompanionSteps.kt d'Android). Une course tient en
/// trois lignes ; son nombre d'arrêts se touche pour voir le véhicule et tous les arrêts.
struct TripSteps: View {
    let plan: CompanionPlan
    let details: [Int: TrainDetailResponse]
    /// Première étape montrée (les précédentes sont faites)
    var from = 0
    /// Étape en cours, en violet (nil : trajet pas commencé)
    var current: Int? = nil
    var finished = false
    /// Heure à laquelle partir à pied, et distance estimée si l'itinéraire ne la donne pas
    var leave: Date? = nil
    var walkMeters: Int? = nil
    var live: LiveRide? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(plan.legs.enumerated()).filter { $0.offset >= from }, id: \.offset) { i, leg in
                let done = finished || current.map { i < $0 } ?? false
                let active = i == current && !finished
                switch leg {
                case .walk(let w):
                    WalkRow(leg: w, first: i == 0, last: i == plan.legs.count - 1, active: active, done: done,
                            time: i == 0 ? leave : nil, estimate: i == 0 ? walkMeters : nil)
                case .ride(let r):
                    RideRows(leg: r, d: live.flatMap { $0.index == i ? $0.ui.detail : nil } ?? details[i], active: active, done: done,
                             live: live.flatMap { $0.index == i ? $0 : nil })
                }
            }
            // Fin à pied : l'heure d'arrivée ; sinon la descente du dernier véhicule la donne déjà
            if plan.legs.last?.walk != nil {
                StepRow(time: plan.end.map { formatTime($0) }, icon: "flag", line: false) {
                    Text(plan.destination ?? t("companion.arrived")).font(lf(16, 700)).foregroundStyle(C.text).lineLimit(2)
                }
            }
        }
    }
}

private struct WalkRow: View {
    let leg: PlanWalk
    let first: Bool
    let last: Bool
    let active: Bool
    let done: Bool
    let time: Date?
    let estimate: Int?

    var body: some View {
        let meters = leg.meters > 0 ? leg.meters : estimate.flatMap { $0 > 0 ? $0 : nil }
        StepRow(time: time.map { formatTime($0) }, icon: "footprints", active: active, dim: done) {
            VStack(alignment: .leading, spacing: 1) {
                Text(t(meters != nil || first || last ? "app.walk.walkTo" : "app.walk.transfer", ["name": leg.to.name]))
                    .font(lf(15, 600)).foregroundStyle(done ? C.text2 : C.text).lineLimit(2)
                if let meters {
                    Text("\(WalkText.distance(Double(meters))) · \(t("companion.walkMinutes", ["minutes": WalkText.minutes(Double(meters) / WalkGuide.speed)]))")
                        .font(T.small).foregroundStyle(C.text2)
                }
            }
        }
    }
}

private struct RideRows: View {
    let leg: PlanRide
    let d: TrainDetailResponse?
    let active: Bool
    let done: Bool
    let live: LiveRide?
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let boardAt = d.map { leg.boardIndex(in: $0) }
        let alightAt = d.flatMap { d in boardAt.map { live?.ui.alightIndex ?? leg.alightIndex(in: d, board: $0) } }
        let board = stop(boardAt), alight = stop(alightAt)
        let color = done ? C.text2 : C.text
        let shown = open && d != nil
        if let d, let alerts = d.alerts, !alerts.isEmpty, !done, !shown {
            AlertsGroup(alerts: alerts, compact: true).padding(.vertical, 4)
        }
        // Où monter
        StepRow(time: formatTime(board.flatMap { $0.estimatedDeparture ?? $0.scheduledDeparture } ?? leg.departure), active: active, dim: done, ride: true,
                late: isLate(board?.scheduledDeparture, board?.estimatedDeparture)) {
            place(leg.board.name, board?.platform ?? leg.board.platform, color)
        }
        // Dans quoi, et combien d'arrêts : toucher pour le détail
        StepRow(active: active, dim: done, ride: true, dot: false) {
            Button { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.24)) { open.toggle() } } label: { vehicle(count(boardAt, alightAt), color, shown) }
                .buttonStyle(.plain)
                .allowsHitTesting(d != nil) // pas `disabled`, qui estomperait la carte le temps du chargement
                .accessibilityHint(t("app.walk.nextStops"))
        }
        if shown, let d {
            VStack(spacing: 0) {
                RideSection(leg: leg, d: d, live: live?.ui)
                if let live {
                    OutlineButton(title: t("app.course.openMap"), icon: "map", action: live.openMap)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                }
            }
            .transition(.opacity)
        }
        // Où descendre
        StepRow(time: formatTime(alight.flatMap { $0.estimatedArrival ?? $0.scheduledArrival } ?? leg.arrival), active: active, dim: done, line: false,
                joined: !shown, late: isLate(alight?.scheduledArrival, alight?.estimatedArrival)) {
            place(leg.alight.name, alight?.platform ?? leg.alight.platform, color)
        }
    }

    private func stop(_ i: Int?) -> TrainStop? {
        guard let d, let i, d.stops.indices.contains(i) else { return nil }
        return d.stops[i]
    }

    private func isLate(_ scheduled: String?, _ estimated: String?) -> Bool {
        estimated != nil && formatTime(estimated) != formatTime(scheduled)
    }

    private func count(_ board: Int?, _ alight: Int?) -> Int {
        guard let d, let board, let alight, alight > board, alight < d.stops.count else { return leg.stops }
        return ((board + 1)...alight).filter { !d.stops[$0].isSkipped || $0 == alight }.count
    }

    private func vehicle(_ stops: Int, _ color: Color, _ shown: Bool) -> some View {
        HStack(spacing: 10) {
            if let line = d?.train.line ?? leg.line { LineBadge(line: line, small: true) } else { LucideIcon(name: Lucide.mode(leg.mode), size: 20) }
            VStack(alignment: .leading, spacing: 1) {
                Text(d?.train.headsign ?? leg.headsign).font(lf(15, 600)).foregroundStyle(color).lineLimit(1)
                let sub = [leg.staySeated ? t("app.walk.staySeated") : nil, stops > 0 ? t("app.companion.chipStops", ["count": stops]) : nil].compactMap { $0 }
                if !sub.isEmpty { Text(sub.joined(separator: " · ")).font(T.small).foregroundStyle(C.text2) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if d != nil { LucideIcon(name: shown ? "chevronUp" : "chevronDown", size: 18, tint: C.text2) }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(minHeight: 48)
        .background(C.surface2.opacity(0.6), in: shapeSm)
        .contentShape(shapeSm)
    }

    /// Nom de l'arrêt en gras, voie ou quai à droite
    @ViewBuilder private func place(_ name: String, _ platform: String?, _ color: Color) -> some View {
        Text(name).font(lf(18, 700)).foregroundStyle(color).lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
        if let platform {
            Text(WalkText.platform(leg.mode, platform)).font(lf(14, 600)).foregroundStyle(C.text2).lineLimit(1)
        }
    }
}

/// Une ligne du fil : heure, point (ou pictogramme) sur le trait, contenu.
private struct StepRow<Content: View>: View {
    var time: String? = nil
    var icon: String? = nil
    var active = false
    var dim = false
    /// Trait vers la ligne suivante
    var line = true
    /// Trait plein : à bord
    var ride = false
    var dot = true
    /// Suite d'une course : le trait arrive jusqu'au point
    var joined = false
    var late = false
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Text(time ?? "")
                .font(lf(16, 700)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(dim ? C.text2 : late ? C.late : C.text)
                .frame(width: 54, alignment: .leading)
                .padding(.top, 14)
            HStack(spacing: 8) { content }
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                .padding(.vertical, 7)
                .padding(.leading, 40)
        }
        .background(alignment: .topLeading) { rail.frame(width: 28).padding(.leading, 54) }
        .padding(.horizontal, 16)
    }

    private var rail: some View {
        let color = dim ? C.line : C.violet
        return ZStack(alignment: .top) {
            if line {
                Rectangle().fill(ride ? color : C.line).frame(width: ride ? 4 : 2)
                    .frame(maxHeight: .infinity)
                    .padding(.top, dot ? 24 : 0)
            }
            if joined { Rectangle().fill(color).frame(width: 4, height: 18) }
            if let icon {
                LucideIcon(name: icon, size: 16, tint: active ? C.bg : dim ? C.text2 : C.text)
                    .frame(width: 28, height: 28)
                    .background(active ? C.violet : C.surface2, in: Circle())
                    .padding(.top, 10)
            } else if dot {
                Circle().fill(active ? color : C.bg)
                    .overlay(Circle().strokeBorder(color, lineWidth: 4))
                    .frame(width: 16, height: 16)
                    .padding(.top, 16)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityHidden(true)
    }
}
