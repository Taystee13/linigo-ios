import SwiftUI
import Observation

// Étapes du trajet (CompanionLegs.kt d'Android), communes au résumé, à la vue d'ensemble et à « Ensuite ».

extension CompanionPlan {
    /// Marche avant le premier véhicule, en mètres ; `estimate` quand le trajet part d'un arrêt (distance inconnue)
    func walkBefore(estimate: Int? = nil) -> Int {
        let known = legs.prefix { $0.ride == nil }.compactMap { $0.walk?.meters }.reduce(0, +)
        return known == 0 ? estimate ?? 0 : known
    }

    /// Heure de départ conseillée : premier véhicule, moins la marche et la marge ; nil si l'on est déjà à l'arrêt
    func leaveAt(estimate: Int? = nil) -> Date? {
        guard legs.first?.walk != nil, let dep = parseDate(rides.first?.departure) else { return nil }
        return dep.addingTimeInterval(-Double(WalkGuide.seconds(Double(walkBefore(estimate: estimate))) + WalkGuide.leaveMargin))
    }

    /// Début du trajet : l'heure de partir, sinon le départ du premier véhicule
    func start(estimate: Int? = nil) -> Date? { leaveAt(estimate: estimate) ?? parseDate(rides.first?.departure) }

    /// Arrivée : dernier véhicule, plus la marche finale
    var end: Date? {
        guard let i = legs.lastIndex(where: { $0.ride != nil }), let at = parseDate(legs[i].ride?.arrival) else { return nil }
        let tail = legs.dropFirst(i + 1).compactMap { $0.walk?.meters }.reduce(0, +)
        return at.addingTimeInterval(Double(WalkGuide.seconds(Double(tail))))
    }
}

/// « 350 m · 4 min à pied »
func walkLabel(_ meters: Int) -> String {
    WalkText.distance(Double(meters)) + " · " + t("companion.walkMinutes", ["minutes": WalkText.minutes(WalkGuide.seconds(Double(meters)))])
}

/// Détail (temps réel, matériel, perturbations) de chaque course du trajet, relu toutes les minutes.
@Observable
@MainActor
final class PlanDetails {
    private(set) var byLeg: [Int: TrainDetailResponse] = [:]

    func follow(_ plan: CompanionPlan) async {
        byLeg = [:]
        while !Task.isCancelled {
            for (i, leg) in plan.legs.enumerated() {
                guard let r = leg.ride else { continue }
                let key = CourseCache.key(r.ref, r.date, r.board.stopId)
                if byLeg[i] == nil, let d = CourseCache.get(key) { byLeg[i] = d }
                if let d = try? await Api.shared.train(r.ref, date: r.date, stop: r.board.stopId), !Task.isCancelled {
                    CourseCache.put(key, d)
                    byLeg[i] = d
                }
            }
            try? await Task.sleep(nanoseconds: 60_000_000_000)
        }
    }
}

/// Tout le trajet : à pied (une ligne), courses (fiche complète), puis l'arrivée.
struct PlanSections: View {
    let plan: CompanionPlan
    let details: [Int: TrainDetailResponse]
    /// Étape en cours, nil avant le démarrage
    let current: Int?
    var finished = false
    var estimate: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(plan.legs.indices, id: \.self) { i in
                let done = finished || i < (current ?? 0)
                switch plan.legs[i] {
                case .walk(let w):
                    WalkSection(leg: w, first: i == 0, active: i == current && !finished, done: done,
                                time: i == 0 ? plan.leaveAt(estimate: estimate).map { formatTime($0) } : nil)
                case .ride(let r):
                    RideSection(leg: r, d: details[i], done: done)
                }
            }
            ArrivalRow(plan: plan, finished: finished)
        }
    }
}

/// Ce qui vient après l'étape en cours, dans le même format que le résumé.
struct NextSections: View {
    let plan: CompanionPlan
    let details: [Int: TrainDetailResponse]
    /// Dessin du véhicule suivant (pendant la marche jusqu'à l'arrêt)
    var vehicleFirst = false

    var body: some View {
        let next = plan.current + 1
        if next < plan.legs.count {
            VStack(alignment: .leading, spacing: 0) {
                Text(t("app.walk.after")).font(lf(14, 700)).foregroundStyle(C.text2)
                    .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 4)
                ForEach(next..<plan.legs.count, id: \.self) { i in
                    switch plan.legs[i] {
                    case .walk(let w): WalkSection(leg: w, first: false)
                    case .ride(let r): RideSection(leg: r, d: details[i], showVehicle: vehicleFirst && i == next)
                    }
                }
                ArrivalRow(plan: plan)
            }
        }
    }
}

private struct ArrivalRow: View {
    let plan: CompanionPlan
    var finished = false

    var body: some View {
        HStack(spacing: 12) {
            Text(plan.end.map { formatTime($0) } ?? "").font(lf(15, 700)).monospacedDigit().foregroundStyle(C.text)
                .frame(width: 44, alignment: .leading)
            LegDot(icon: "flag", fill: finished ? C.ok : nil)
            Text(plan.destination ?? t("companion.arrived")).font(lf(14, 700)).foregroundStyle(C.text).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

private struct LegDot: View {
    let icon: String
    /// Rond plein (étape en cours, arrivée), sinon fond et filet des encarts
    var fill: Color?
    var tint: Color = C.text

    var body: some View {
        LucideIcon(name: icon, size: 18, tint: fill == nil ? tint : C.bg)
            .frame(width: 34, height: 34)
            .background(fill ?? C.surface, in: Circle())
            .overlay(Circle().stroke(fill ?? C.line, lineWidth: 1))
    }
}

/// Une étape à pied, dans le fil du trajet.
private struct WalkSection: View {
    let leg: PlanWalk
    let first: Bool
    var active = false
    var done = false
    var time: String?

    var body: some View {
        let tint = done ? C.text2 : C.text
        let sub = [leg.meters > 0 ? walkLabel(leg.meters) : nil, leg.to.platform.map { WalkText.platform($0, leg.nextMode) }].compactMap { $0 }
        HStack(spacing: 12) {
            Text(time ?? "").font(lf(15, 700)).monospacedDigit().foregroundStyle(tint)
                .frame(width: 44, alignment: .leading)
            LegDot(icon: "footprints", fill: active ? C.violet : nil, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(t(leg.meters > 0 || first ? "app.walk.walkTo" : "app.walk.transfer", ["name": leg.to.name]))
                    .font(lf(14, 600)).foregroundStyle(tint).lineLimit(2)
                if !sub.isEmpty { Text(sub.joined(separator: " · ")).font(T.tiny).foregroundStyle(C.text2) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

/// Une course du trajet, comme sur sa page : ligne et destination, perturbations, matériel, puis les arrêts de
/// la montée à la descente.
private struct RideSection: View {
    let leg: PlanRide
    let d: TrainDetailResponse?
    var done = false
    var showVehicle = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.horizontal, 12).padding(.vertical, 8)
            if let d, !d.stops.isEmpty {
                AlertsGroup(alerts: d.alerts ?? [], compact: true).padding(.bottom, 4)
                if showVehicle && !done { RideVehicle(d: d) }
                stops(d).padding(.top, 4).padding(.bottom, 8)
            } else {
                // Pas encore lue : l'horaire du planificateur
                Text("\(formatTime(leg.departure)) \(leg.board.name) → \(formatTime(leg.arrival)) \(leg.alight.name)")
                    .font(T.small).foregroundStyle(C.text2)
                    .padding(.horizontal, 12).padding(.bottom, 12)
            }
        }
        .padding(.vertical, 6)
    }

    private var header: some View {
        HStack(spacing: 10) {
            if let l = d?.train.line ?? leg.line { LineBadge(line: l) } else { LucideIcon(name: Lucide.mode(leg.mode), size: 22) }
            VStack(alignment: .leading, spacing: 0) {
                Text(d?.train.headsign ?? leg.headsign).font(lf(17, 700)).foregroundStyle(done ? C.text2 : C.text).lineLimit(2)
                if leg.staySeated { Text(t("app.walk.staySeated")).font(lf(13, 700)).foregroundStyle(C.violet) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private func stops(_ d: TrainDetailResponse) -> some View {
        let board = leg.boardIndex(in: d)
        let alight = max(board, leg.alightIndex(in: d, board: board))
        let shown = (board...alight).filter { $0 == board || $0 == alight || !d.stops[$0].isGone }
        return VStack(spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element) { k, i in
                TimelineRow(s: d.stops[i], index: k, count: shown.count, mode: d.train.mode, isAlight: i == alight)
            }
        }
    }
}

/// Dessin du matériel, équipements et affluence, comme sur la page Course
struct RideVehicle: View {
    let d: TrainDetailResponse

    var body: some View {
        Group {
            if d.train.operator_ == "sncb" && d.train.mode == Mode.bus {
                ReplacementBusCard(d: d)
            } else {
                CompositionCard(d: d)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
    }
}
