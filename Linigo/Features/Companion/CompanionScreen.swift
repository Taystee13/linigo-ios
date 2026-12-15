import SwiftUI
import CoreLocation

/// Onglet « Compagnon » (CompanionScreen.kt d'Android), en parcours guidé : d'abord le résumé du trajet (départ
/// conseillé, étapes, arrivée), puis une étape à la fois — la marche jusqu'à l'arrêt, l'attente du véhicule, le
/// trajet à bord — jusqu'à l'arrivée.
struct CompanionScreen: View {
    private var session: CompanionSession { CompanionSession.shared }

    var body: some View {
        ZStack {
            C.bg.ignoresSafeArea()
            if let p = session.preview {
                CompanionSummary(plan: p, replacing: session.isActive && !session.finished)
            } else if let p = session.plan {
                CompanionGuided(plan: p)
            } else {
                CompanionEmpty()
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .occupancyPopup()
        .task { await CompanionDemo.run() }
    }
}

// MARK: Sans trajet

private struct CompanionEmpty: View {
    private let features = [("footprints", "app.walk.feature1"), ("bellRing", "app.walk.feature2"), ("route", "app.walk.feature3")]

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Text(t("companion.title")).font(lf(34, 700)).foregroundStyle(C.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 10).padding(.bottom, 28)
                LucideIcon(name: "navigation", size: 34, tint: C.violet)
                    .frame(width: 72, height: 72)
                    .background(C.violet.opacity(0.14), in: Circle())
                Text(t("app.companion.emptyTitle")).font(lf(22, 700)).foregroundStyle(C.text)
                    .multilineTextAlignment(.center).padding(.top, 16)
                Text(t("app.companion.emptyText")).font(T.body).foregroundStyle(C.text2)
                    .multilineTextAlignment(.center).padding(.top, 8)
                PrimaryButton(title: t("app.walk.planRoute"), icon: "arrowLeftRight") { Router.shared.tab = 1 }
                    .padding(.top, 24)
                OutlineButton(title: t("nav.nearby"), icon: "mapPin") { Router.shared.tab = 0 }
                    .padding(.top, 10)
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(features.indices, id: \.self) { i in
                        HStack(spacing: 12) {
                            LucideIcon(name: features[i].0, size: 20, tint: C.violet)
                            Text(t(features[i].1)).font(T.small).foregroundStyle(C.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.vertical, 28)
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
    }
}

// MARK: Résumé avant de démarrer

private struct CompanionSummary: View {
    let plan: CompanionPlan
    let replacing: Bool
    @State private var rides = PlanDetails()
    @State private var now = Date()
    /// Trajet qui part d'un arrêt : marche estimée depuis ma position (à vol d'oiseau, majorée d'un quart)
    @State private var estimate: Int?

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    heading
                    chips.padding(.vertical, 10)
                    LeaveCard(plan: plan, estimate: estimate, now: now).padding(.vertical, 4)
                }
                .padding(.horizontal, 16)
                PlanSections(plan: plan, details: rides.byLeg, current: nil, estimate: estimate)
                    .padding(.vertical, 12)
            }
            .scrollIndicators(.hidden)
            Rectangle().fill(C.line).frame(height: 1)
            VStack(alignment: .leading, spacing: 8) {
                if replacing { Text(t("app.walk.replaces")).font(T.tiny).foregroundStyle(C.text2) }
                PrimaryButton(title: t("app.walk.start"), icon: "navigation") { CompanionSession.shared.start(plan) }
            }
            .padding(16)
        }
        .ticking(every: 15) { now = $0 }
        .task(id: plan.legs) { await rides.follow(plan) }
        .task(id: plan.legs) { await estimateWalk() }
    }

    @ViewBuilder private var heading: some View {
        HStack {
            Text(t("app.walk.summaryTitle")).font(lf(14, 700)).foregroundStyle(C.violet)
            Spacer()
            IconButton(symbol: "x", label: t("companion.cancel"), tint: C.text2) { CompanionSession.shared.preview = nil }
                .padding(.trailing, -10)
        }
        Text(plan.destination.map { t("app.walk.toward", ["name": $0]) } ?? t("companion.title"))
            .font(lf(26, 700)).foregroundStyle(C.text).lineLimit(2)
            .accessibilityAddTraits(.isHeader)
        if let a = plan.start(estimate: estimate), let b = plan.end {
            Text("\(formatTime(a)) → \(formatTime(b)) · \(formatDuration(Int(b.timeIntervalSince(a) / 60)))")
                .font(lf(20, 700)).monospacedDigit().foregroundStyle(C.text).padding(.top, 6)
        }
    }

    private var chips: some View {
        let changes = max(0, plan.rides.count - 1 - plan.rides.filter { $0.staySeated }.count)
        let walk = plan.legs.compactMap { $0.walk?.meters }.reduce(0, +)
        return HStack(spacing: 8) {
            chip("route", changes == 0 ? t("journeys.direct") : t("journeys.transfers", ["count": changes]))
            if walk > 0 { chip("footprints", walkLabel(walk)) }
        }
    }

    private func chip(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            LucideIcon(name: icon, size: 15, tint: C.text2)
            Text(text).font(T.small).foregroundStyle(C.text).lineLimit(1)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .card()
    }

    private func estimateWalk() async {
        guard let first = plan.legs.first?.walk, first.meters == 0, let target = first.to.latLon,
              LocationProvider.shared.hasPermission, let l = await LocationProvider.shared.current() else { return }
        estimate = Int(RouteGeometry.distance(LatLon(lat: l.coordinate.latitude, lon: l.coordinate.longitude), target) * 1.25)
    }
}

/// Quand partir (à pied jusqu'à l'arrêt), ou départ du véhicule si l'on y est déjà
private struct LeaveCard: View {
    let plan: CompanionPlan
    let estimate: Int?
    let now: Date

    var body: some View {
        if let ride = plan.rides.first, let at = plan.start(estimate: estimate) {
            let walking = plan.leaveAt(estimate: estimate) != nil
            let minutes = Int(at.timeIntervalSince(now) / 60)
            HStack(spacing: 12) {
                LucideIcon(name: "clock", size: 22, tint: C.violet)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(ride, at, walking: walking, minutes: minutes)).font(lf(17, 700)).foregroundStyle(C.text)
                    if let sub = subtitle(ride, walking: walking, minutes: minutes) {
                        Text(sub).font(T.small).foregroundStyle(C.text2)
                    }
                    // D'où vient cette heure : la marche jusqu'à l'arrêt et la marge
                    if walking, let stop = plan.legs.first?.walk?.to.name {
                        Text(t("app.walk.leaveDetail", [
                            "walk": WalkText.minutes(WalkGuide.seconds(Double(plan.walkBefore(estimate: estimate)))),
                            "name": stop, "margin": WalkGuide.leaveMargin / 60, "time": formatTime(ride.departure),
                        ]))
                        .font(T.tiny).foregroundStyle(C.text2).padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .background(C.violet.opacity(0.12), in: square2)
            .accessibilityElement(children: .combine)
        }
    }

    private func title(_ ride: PlanRide, _ at: Date, walking: Bool, minutes: Int) -> String {
        if !walking { return t("app.walk.departsAt", ["line": WalkText.line(ride.line, ride.mode), "time": formatTime(at)]) }
        return minutes <= 0 ? t("app.walk.leaveNow") : t("app.walk.leaveAt", ["time": formatTime(at)])
    }

    private func subtitle(_ ride: PlanRide, walking: Bool, minutes: Int) -> String? {
        var parts: [String] = []
        if minutes > 0 { parts.append(WalkText.delay(minutes)) }
        if !walking, let p = ride.board.platform { parts.append(WalkText.platform(p, ride.mode)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

// MARK: Guidage, une étape à la fois

private struct CompanionGuided: View {
    let plan: CompanionPlan
    @State private var rides = PlanDetails()
    @State private var overview = false
    private var session: CompanionSession { CompanionSession.shared }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Rectangle().fill(C.line).frame(height: 1)
            step.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: plan.legs) { await rides.follow(plan) }
        .sheet(isPresented: $overview) { overviewSheet }
    }

    @ViewBuilder private var step: some View {
        if session.finished {
            CompanionDone(destination: plan.destination)
        } else if let w = session.walk {
            WalkStepView(plan: plan, w: w, details: rides.byLeg)
                // Nouvelle étape à pied : la carte repart sur ma position
                .id(plan.current)
        } else if let r = session.ride, let d = r.detail {
            if waiting(r) {
                WaitStepView(plan: plan, r: r, d: d, details: rides.byLeg)
            } else {
                RideStepView(plan: plan, r: r, d: d, details: rides.byLeg)
            }
        } else {
            ProgressView().tint(C.violet)
        }
    }

    private func waiting(_ r: RideState) -> Bool {
        if r.leg.staySeated || plan.boarded { return false }
        guard let phase = r.progress?.phase else { return true }
        // Course supprimée : on reste sur l'attente, qui propose les autres départs
        return phase == .waiting || phase == .cancelled
    }

    /// Barre du haut : étape n sur N, trajet complet, quitter
    private var topBar: some View {
        HStack(spacing: 0) {
            Button { overview = true } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(session.finished ? t("companion.arrived")
                             : t("app.walk.stepOf", ["n": min(plan.current + 1, plan.legs.count), "total": plan.legs.count]))
                            .font(lf(14, 700)).foregroundStyle(C.violet)
                        dots
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    LucideIcon(name: "list", size: 18, tint: C.text2)
                    Text(t("app.walk.trip")).font(T.small).foregroundStyle(C.text2)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            IconButton(symbol: "x", label: t("companion.stop"), tint: C.text2) { session.stop() }
        }
        .padding(.leading, 16).padding(.trailing, 4).padding(.vertical, 4)
    }

    private var dots: some View {
        HStack(spacing: 4) {
            ForEach(plan.legs.indices, id: \.self) { i in
                Capsule()
                    .fill(session.finished || i <= plan.current ? C.violet : C.surface2)
                    .frame(width: i == plan.current && !session.finished ? 22 : 12, height: 4)
            }
        }
        .accessibilityHidden(true)
    }

    /// Trajet complet, étapes faites comprises
    private var overviewSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(t("app.walk.trip")).font(lf(22, 700)).foregroundStyle(C.text)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 16).padding(.top, 24).padding(.bottom, 12)
                PlanSections(plan: plan, details: rides.byLeg, current: plan.current, finished: session.finished)
                if !session.finished && plan.current < plan.legs.count - 1 {
                    OutlineButton(title: t("app.walk.skip"), icon: "chevronRight") {
                        session.skip()
                        overview = false
                    }
                    .padding(16)
                }
            }
        }
        .background(C.bg.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

private struct CompanionDone: View {
    let destination: String?

    var body: some View {
        VStack(spacing: 0) {
            LucideIcon(name: "circleCheck", size: 46, tint: C.ok)
                .frame(width: 88, height: 88)
                .background(C.ok.opacity(0.16), in: Circle())
            Text(t("companion.arrived")).font(lf(28, 700)).foregroundStyle(C.text)
                .multilineTextAlignment(.center).padding(.top, 16)
                .accessibilityAddTraits(.isHeader)
            if let destination {
                Text(destination).font(T.body).foregroundStyle(C.text2).multilineTextAlignment(.center)
            }
            PrimaryButton(title: t("app.walk.finish")) { CompanionSession.shared.stop() }.padding(.top, 24)
        }
        .padding(24)
    }
}

// MARK: Captures

/// Captures du CI : -demoCompanion summary, walk, wait, ride ou done, avec -demoFrom et -demoTo (« lat,lon »)
@MainActor
enum CompanionDemo {
    private static var done = false
    static var step: String? { UserDefaults.standard.string(forKey: "demoCompanion") }

    static func run() async {
        let d = UserDefaults.standard
        guard !done, let step, let from = d.string(forKey: "demoFrom"), let to = d.string(forKey: "demoTo") else { return }
        done = true
        guard let r = try? await Api.shared.journeys(from: from, to: to, departAfter: nil, arriveBefore: nil, operators: nil),
              let plan = r.journeys.lazy.compactMap({ CompanionPlan.forJourney($0, destination: r.to.name) }).first else { return }
        let session = CompanionSession.shared
        session.preview = plan
        if step == "summary" { return }
        session.start(plan)
        while true {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let boarded = session.plan?.boarded == true
            if step == "walk" || session.finished || session.plan == nil { return }
            if step == "done" || session.walk != nil {
                session.skip()
            } else if session.ride?.detail != nil {
                if step == "ride" && !boarded { session.confirmBoarded() }
                return
            }
        }
    }
}
