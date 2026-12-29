import SwiftUI
import MapKit
import CoreLocation
import Observation

/// Onglet « Compagnon » (CompanionScreen.kt d'Android), en parcours guidé : d'abord le résumé du trajet (départ
/// conseillé, étapes, arrivée), puis une étape à la fois — la marche jusqu'à l'arrêt (carte et manœuvres), l'attente du
/// véhicule, le trajet à bord — jusqu'à l'arrivée.
struct CompanionView: View {
    private var session: CompanionSession { CompanionSession.shared }

    var body: some View {
        Group {
            if let p = session.preview {
                TripSummary(initial: p, replacing: session.state.map { !$0.finished } ?? false).id(p)
            } else if let s = session.state {
                Guided(s: s)
            } else {
                EmptyCompanion()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(C.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }
}

// MARK: Sans trajet

private struct EmptyCompanion: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                HStack {
                    Text(t("companion.title")).font(lf(28, 700)).foregroundStyle(C.text).accessibilityAddTraits(.isHeader)
                    Spacer()
                    IconButton(symbol: "settings", label: t("app.nav.settings"), tint: C.text2) { Router.shared.push(.settings) }
                }
                .padding(.leading, 16).padding(.trailing, 6).padding(.top, 6)
                VStack(spacing: 0) {
                    Mascot(mode: nil, size: 128)
                    Text(t("app.companion.emptyTitle")).font(lf(22, 700)).foregroundStyle(C.text).padding(.top, 16)
                    Text(t("app.companion.emptyText")).font(T.body).foregroundStyle(C.text2)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                    PrimaryButton(title: t("app.walk.planRoute"), icon: "arrowLeftRight") { Router.shared.planJourney() }.padding(.top, 24)
                    OutlineButton(title: t("nav.nearby"), icon: "mapPin") { Router.shared.home() }.padding(.top, 10)
                }
                .multilineTextAlignment(.center)
                .padding(24)
                VStack(alignment: .leading, spacing: 16) {
                    ForEach([("footprints", "app.walk.feature1"), ("bellRing", "app.walk.feature2"), ("route", "app.walk.feature3")], id: \.1) { icon, key in
                        HStack(spacing: 12) {
                            LucideIcon(name: icon, size: 20, tint: C.violet)
                            Text(t(key)).font(T.small).foregroundStyle(C.text).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
            }
        }
    }
}

// MARK: Résumé avant de démarrer

/// Encart violet pâle : l'heure à laquelle partir, ou celle du véhicule
private struct TimeCard: View {
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            LucideIcon(name: "clock", size: 22, tint: C.violet)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(lf(17, 700)).foregroundStyle(C.text)
                if !detail.isEmpty { Text(detail).font(T.small).foregroundStyle(C.text2) }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(C.violet.opacity(0.12), in: shapeLg)
        .accessibilityElement(children: .combine)
    }
}

private struct TripSummary: View {
    let initial: CompanionPlan
    let replacing: Bool
    /// Sans la première marche quand on est déjà à la gare ou à l'arrêt
    @State private var here: CompanionPlan?
    /// Trajet qui part d'un arrêt : marche estimée depuis ma position (à vol d'oiseau, × 1,25)
    @State private var estimate: Int?
    @State private var details = RideDetails()
    @State private var now = Date()

    private var plan: CompanionPlan { here ?? initial }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        Mascot(mode: plan.faceMode, size: 56)
                        Text(plan.destination.map { t("app.walk.toward", ["name": $0]) } ?? t("companion.title"))
                            .font(lf(26, 700)).foregroundStyle(C.text).lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityAddTraits(.isHeader)
                        IconButton(symbol: "x", label: t("companion.cancel"), tint: C.text2) { CompanionSession.shared.clearPreview() }
                    }
                    .padding(.leading, 16).padding(.trailing, 6).padding(.top, 10)
                    Text(times).font(T.body).monospacedDigit().foregroundStyle(C.text2)
                        .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 12)
                    card.padding(.horizontal, 16).padding(.bottom, 12)
                    TripSteps(plan: plan, details: details.byLeg, leave: plan.leaveAt(estimate), walkMeters: estimate)
                        .padding(.bottom, 16)
                }
            }
            Rectangle().fill(C.line).frame(height: 1)
            VStack(alignment: .leading, spacing: 8) {
                if replacing { Text(t("app.walk.replaces")).font(T.tiny).foregroundStyle(C.text2) }
                PrimaryButton(title: t("app.walk.start"), icon: "navigation") { CompanionSession.shared.start(plan) }
            }
            .padding(16)
        }
        .task(id: plan.legs) { await details.follow(plan.legs) }
        .task { await locate() }
        .ticking(every: 15) { now = $0 }
    }

    private var times: String {
        let changes = max(0, plan.rides.count - 1 - plan.rides.filter(\.staySeated).count)
        var parts: [String] = []
        if let a = plan.start(estimate), let b = plan.end {
            parts = ["\(formatTime(a)) → \(formatTime(b))", formatDuration(max(0, Int(b.timeIntervalSince(a) / 60)))]
        }
        parts.append(changes == 0 ? t("journeys.direct") : t("journeys.transfers", ["count": changes]))
        return parts.joined(separator: " · ")
    }

    /// Quand partir (à pied jusqu'à l'arrêt), ou départ du véhicule si l'on y est déjà
    @ViewBuilder private var card: some View {
        if let at = plan.start(estimate) {
            let ride = plan.leaveAt(estimate) == nil ? plan.rides.first : nil
            let min = Int(at.timeIntervalSince(now) / 60)
            TimeCard(
                title: ride.map { t("app.walk.departsAt", ["line": WalkText.line($0.line, $0.mode), "time": formatTime(at)]) }
                    ?? (min <= 0 ? t("app.walk.leaveNow") : t("app.walk.leaveAt", ["time": formatTime(at)])),
                detail: [min > 0 ? WalkText.delay(min) : nil, ride.flatMap { r in r.board.platform.map { WalkText.platform(r.mode, $0) } }]
                    .compactMap { $0 }.joined(separator: " · ")
            )
        }
    }

    private func locate() async {
        guard let first = initial.legs.first?.walk, let target = first.to.latLon, LocationProvider.shared.hasPermission,
              let l = await LocationProvider.shared.current() else { return }
        let me = LatLon(lat: l.coordinate.latitude, lon: l.coordinate.longitude)
        let p = AtStop.withoutWalk(initial, me, l.horizontalAccuracy)
        if p != initial { here = p } else if first.meters == 0 { estimate = Int(RouteGeometry.distance(me, target) * 1.25) }
    }
}

// MARK: Guidage, une étape à la fois

private enum StepKind { case walk, wait, ride, done, loading }

private func kind(of s: CompanionState) -> StepKind {
    if s.finished { return .done }
    if s.walk != nil { return .walk }
    guard let r = s.ride, r.detail != nil else { return .loading }
    if s.plan.currentLeg?.ride?.staySeated == true || s.plan.boarded { return .ride }
    return r.progress == nil || r.progress?.phase == .waiting || r.progress?.phase == .cancelled ? .wait : .ride
}

private struct CourseMap: Identifiable {
    let ref: String
    let date: Int?
    let stop: String?
    var id: String { ref }
}

private struct Guided: View {
    let s: CompanionState
    @State private var details = RideDetails()
    @State private var overview = false
    @State private var map: CourseMap?

    var body: some View {
        let kind = kind(of: s)
        VStack(spacing: 0) {
            header(kind)
            Rectangle().fill(C.line).frame(height: 1)
            Group {
                switch kind {
                case .walk: if let w = s.walk { WalkStepView(s: s, w: w, details: details.byLeg) }
                case .wait: WaitStepView(s: s, details: details.byLeg, openMap: openMap)
                case .ride: RideStepView(s: s, details: details.byLeg, openMap: openMap)
                case .done: DoneView(plan: s.plan)
                case .loading: ProgressView().tint(C.violet)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: s.plan.legs) { await details.follow(s.plan.legs) }
        .sheet(isPresented: $overview) { sheet }
        .fullScreenCover(item: $map) { m in MapScreen(tripRef: (m.ref, m.date, m.stop), onClose: { map = nil }) }
    }

    private func openMap() {
        if let r = s.ride { map = CourseMap(ref: r.ref, date: r.date, stop: r.boardStopId) }
    }

    /// Barre du haut : où l'on va, avancement, trajet complet, quitter
    private func header(_ kind: StepKind) -> some View {
        let total = s.plan.legs.count
        let step = t("app.walk.stepOf", ["n": min(s.plan.current + 1, total), "total": total])
        return HStack(spacing: 0) {
            Button { overview = true } label: {
                HStack(spacing: 10) {
                    Mascot(mode: s.plan.faceMode, size: 40, worried: s.worrying)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(kind == .done ? t("companion.arrived") : s.plan.destination.map { t("app.walk.toward", ["name": $0]) } ?? step)
                            .font(lf(16, 700)).foregroundStyle(C.text).lineLimit(1)
                        if total > 1 {
                            HStack(spacing: 4) {
                                ForEach(0..<total, id: \.self) { i in
                                    Capsule().fill(s.finished || i <= s.plan.current ? C.violet : C.surface2)
                                        .frame(width: i == s.plan.current && !s.finished ? 22 : 12, height: 4)
                                }
                            }
                            .accessibilityElement()
                            .accessibilityLabel(step)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    LucideIcon(name: "list", size: 18, tint: C.text2)
                    Text(t("app.walk.trip")).font(T.small).foregroundStyle(C.text2).lineLimit(1).fixedSize()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            IconButton(symbol: "x", label: t("companion.stop"), tint: C.text2) { CompanionSession.shared.stop() }
        }
        .padding(.leading, 16).padding(.trailing, 4).padding(.vertical, 6)
    }

    private var sheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(t("app.walk.trip")).font(lf(22, 700)).foregroundStyle(C.text).padding(16).accessibilityAddTraits(.isHeader)
                TripSteps(plan: s.plan, details: details.byLeg, current: s.plan.current, finished: s.finished, leave: s.plan.leaveAt())
                if !s.finished && s.plan.current < s.plan.legs.count - 1 {
                    OutlineButton(title: t("app.walk.skip"), icon: "chevronRight") {
                        CompanionSession.shared.skip()
                        overview = false
                    }
                    .padding(16)
                }
            }
            .padding(.vertical, 12)
        }
        .background(C.bg.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// Ce qui vient après l'étape en cours, dans le même format que le résumé
private struct NextSteps: View {
    let s: CompanionState
    let details: [Int: TrainDetailResponse]

    var body: some View {
        if s.plan.current < s.plan.legs.count - 1 {
            Text(t("app.walk.after")).font(lf(14, 700)).foregroundStyle(C.text2)
                .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            TripSteps(plan: s.plan, details: details, from: s.plan.current + 1)
        }
    }
}

// MARK: À pied

/// Boussole, seulement quand il n'y a pas d'itinéraire à suivre (flèche vers l'arrêt)
@Observable
@MainActor
private final class Compass: NSObject, CLLocationManagerDelegate {
    private(set) var heading: Double?
    @ObservationIgnored private let manager = CLLocationManager()

    func start() {
        manager.delegate = self
        manager.headingFilter = 3
        manager.startUpdatingHeading()
    }

    func stop() { manager.stopUpdatingHeading() }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateHeading h: CLHeading) {
        let deg = h.trueHeading >= 0 ? h.trueHeading : h.magneticHeading
        Task { @MainActor in self.heading = deg }
    }
}

private struct WalkStepView: View {
    let s: CompanionState
    let w: WalkUi
    let details: [Int: TrainDetailResponse]
    @State private var position: MapCameraPosition = .automatic
    @State private var compass = Compass()

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                map.frame(height: geo.size.height * 0.54)
                Rectangle().fill(C.line).frame(height: 1)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        info.padding(16)
                        NextSteps(s: s, details: details)
                    }
                    .padding(.bottom, 16)
                }
            }
        }
        .onAppear {
            compass.start()
            center()
        }
        .onDisappear { compass.stop() }
        .onChange(of: w.me) { _, _ in if !position.positionedByUser { withAnimation(.easeInOut(duration: 0.6)) { center() } } }
    }

    private func center() {
        guard let at = w.me ?? w.leg.to.latLon else { return }
        position = .camera(MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: at.lat, longitude: at.lon), distance: w.me == nil ? 1_400 : 650))
    }

    private var map: some View {
        Map(position: $position) {
            UserAnnotation()
            let path = (w.route?.coordinates ?? []).compactMap { $0.count >= 2 ? CLLocationCoordinate2D(latitude: $0[1], longitude: $0[0]) : nil }
            if path.count >= 2 {
                MapPolyline(coordinates: path).stroke(C.bg, style: StrokeStyle(lineWidth: 10, lineCap: .round, lineJoin: .round))
                MapPolyline(coordinates: path).stroke(C.violet, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            }
            if let to = w.leg.to.latLon {
                Annotation(w.leg.to.name, coordinate: CLLocationCoordinate2D(latitude: to.lat, longitude: to.lon), anchor: .center) {
                    LucideIcon(name: "flag", size: 18, tint: C.onYellow)
                        .frame(width: 34, height: 34)
                        .background(C.yellow, in: Circle())
                        .overlay(Circle().strokeBorder(C.bg, lineWidth: 3))
                }
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll, showsTraffic: false))
        .overlay(alignment: .top) { ManeuverCard(w: w, heading: w.heading ?? compass.heading).padding(10) }
        .overlay(alignment: .bottomTrailing) {
            if position.positionedByUser {
                Button { withAnimation { center() } } label: {
                    HStack(spacing: 6) {
                        LucideIcon(name: "locateFixed", size: 18, tint: C.violet)
                        Text(t("app.walk.recenter")).font(lf(14, 700)).foregroundStyle(C.violet)
                    }
                    .padding(.horizontal, 14).frame(minHeight: 44)
                    .background(C.bg, in: Capsule())
                    .overlay(Capsule().strokeBorder(C.line, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .padding(12)
            }
        }
    }

    @ViewBuilder private var info: some View {
        let seconds = w.progress?.secondsLeft ?? Double(w.leg.meters) / WalkGuide.speed
        VStack(alignment: .leading, spacing: 12) {
            // Bien en avance : l'heure à laquelle partir, en premier
            if let m = w.marginSeconds, m > WalkGuide.early, !w.arrived {
                let wait = m - WalkGuide.leaveMargin
                TimeCard(title: t("app.walk.leaveAt", ["time": formatTime(Date().addingTimeInterval(wait))]),
                         detail: "\(WalkText.delay(Int(wait / 60))) · \(t("app.walk.leaveReminder"))")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(t("app.walk.walkTo", ["name": w.leg.to.name])).font(lf(17, 700)).foregroundStyle(C.text).lineLimit(2)
                Text([
                    WalkText.distance(w.progress?.metersLeft ?? Double(w.leg.meters)),
                    t("companion.walkMinutes", ["minutes": WalkText.minutes(seconds)]),
                    t("app.walk.arrival", ["time": formatTime(Date().addingTimeInterval(seconds))]),
                ].joined(separator: " · "))
                .font(T.small).monospacedDigit().foregroundStyle(C.text2)
            }
            if let next = s.plan.nextRide {
                // Ce qui attend à l'arrêt : une ligne, et la marge
                HStack(spacing: 8) {
                    if let line = next.line { LineBadge(line: line, small: true) } else { LucideIcon(name: Lucide.mode(next.mode), size: 18) }
                    Text([formatTime(w.nextDeparture ?? next.departure), (w.nextPlatform ?? next.board.platform).map { WalkText.platform(next.mode, $0) }]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(lf(14, 600)).monospacedDigit()
                        .foregroundStyle(w.nextCancelled ? C.cancel : C.text).strikethrough(w.nextCancelled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let m = w.marginSeconds { MarginChip(seconds: m) }
                }
            }
            if w.noRoute && !w.routing { Text(t("app.walk.noRoute")).font(T.tiny).foregroundStyle(C.text2) }
            if s.plan.nextRide != nil {
                Button { CompanionSession.shared.skip() } label: {
                    Text(t("app.walk.alreadyThere")).font(lf(14, 600)).foregroundStyle(C.violet)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MarginChip: View {
    let seconds: Double

    var body: some View {
        let late = seconds < -30, tight = seconds < 60
        let fg = late ? C.late : tight ? C.yellowText : C.ok
        HStack(spacing: 5) {
            LucideIcon(name: "clock", size: 13, tint: fg)
            Text(WalkText.margin(seconds)).font(lf(13, 700)).foregroundStyle(fg)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background((late ? C.late : tight ? C.yellow : C.ok).opacity(0.16), in: shapeXs)
    }
}

/// Prochaine manœuvre à pied, comme une application de navigation : flèche, distance, consigne, puis la suivante.
private struct ManeuverCard: View {
    let w: WalkUi
    let heading: Double?

    private func step(_ i: Int?) -> WalkStep? {
        guard let i, let r = w.route, r.steps.indices.contains(i) else { return nil }
        return r.steps[i]
    }

    var body: some View {
        let p = w.progress
        let next = step(p?.step), after = step(p?.step.map { $0 + 1 })
        let urgent = (w.marginSeconds ?? 0) < -30 && !w.arrived
        let fg = urgent ? C.onYellow : C.bg
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Group {
                    if p == nil || (w.routing && w.route == nil) { ProgressView().tint(fg) }
                    else if w.arrived || p?.arrived == true { LucideIcon(name: "circleCheck", size: 38, tint: fg) }
                    else if let next { LucideIcon(name: Lucide.maneuver(next.maneuver), size: 40, tint: fg) }
                    // La flèche Lucide pointe vers le haut à droite : 45° de moins
                    else { LucideIcon(name: "navigation", size: 34, tint: fg).rotationEffect(.degrees((p?.bearingToTarget ?? 0) - (heading ?? 0) - 45)) }
                }
                .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 0) {
                    if let p, !(w.routing && w.route == nil) {
                        if w.arrived || p.arrived {
                            Text(t("app.walk.atStop", ["name": w.leg.to.name])).font(lf(18, 700))
                        } else if let next, let m = p.toManeuver {
                            Text(WalkText.distance(m)).font(lf(28, 700)).monospacedDigit()
                            Text(WalkText.instruction(next)).font(lf(18, 700)).lineLimit(2)
                        } else {
                            Text(WalkText.distance(p.metersLeft)).font(lf(28, 700)).monospacedDigit()
                            Text(t("app.walk.straight", ["name": w.leg.to.name])).font(lf(16, 700)).lineLimit(2)
                        }
                    } else {
                        Text(t("app.walk.routing")).font(lf(16, 700))
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            if let next, let after, (next.distanceMeters ?? .max) < 120, !w.arrived {
                HStack(spacing: 8) {
                    Text(t("app.walk.then")).font(T.small).opacity(0.85)
                    LucideIcon(name: Lucide.maneuver(after.maneuver), size: 18, tint: fg)
                    Text(WalkText.instruction(after)).font(lf(14, 600)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Color.black.opacity(0.12))
            }
        }
        .foregroundStyle(fg)
        .background(urgent ? C.yellow : C.violet)
        .clipShape(shapeLg)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

// MARK: À l'arrêt

/// Le véhicule à attendre (temps réel, quai), les prochains départs, le matériel et les arrêts.
private struct WaitStepView: View {
    let s: CompanionState
    let details: [Int: TrainDetailResponse]
    let openMap: () -> Void
    @State private var siblings: [TripSibling] = []
    @State private var others = false
    @State private var now = Date()

    var body: some View {
        if let r = s.ride, let d = r.detail, let leg = s.plan.currentLeg?.ride {
            let at = leg.boardIndex(in: d)
            let board = d.stops.indices.contains(at) ? d.stops[at] : nil
            let cancelled = d.progress == "cancelled" || board?.isSkipped == true
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        card(leg, d, board, cancelled).padding(.horizontal, 12).padding(.bottom, 12)
                        // Où descendre et la suite ; véhicule et arrêts au toucher
                        TripSteps(plan: s.plan, details: details, from: s.plan.current, current: s.plan.current,
                                  live: LiveRide(index: s.plan.current, ui: r, openMap: openMap))
                        if siblings.count >= 2 { otherDepartures(d, cancelled) }
                    }
                    .padding(.vertical, 12)
                }
                if !cancelled {
                    Rectangle().fill(C.line).frame(height: 1)
                    VStack(spacing: 6) {
                        PrimaryButton(title: t("app.companion.boarded"), icon: "circleCheck") { CompanionSession.shared.confirmBoarded() }
                        Text(t("app.walk.boardHint")).font(T.tiny).foregroundStyle(C.text2).multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                }
            }
            .ticking(every: 5) { now = $0 }
            // Prochains départs de la même ligne à cet arrêt, relus chaque minute
            .task(id: leg.ref) {
                while !Task.isCancelled {
                    if let x = try? await Api.shared.trainSiblings(leg.ref, date: leg.date, stop: leg.board.stopId) { siblings = x.trips }
                    try? await Task.sleep(nanoseconds: 60_000_000_000)
                }
            }
        }
    }

    /// Compte à rebours, heure en temps réel, quai
    private func card(_ leg: PlanRide, _ d: TrainDetailResponse, _ board: TrainStop?, _ cancelled: Bool) -> some View {
        let dep = board.flatMap { $0.estimatedDeparture ?? $0.scheduledDeparture } ?? leg.departure
        let late = (board?.delaySeconds ?? 0) >= 60
        let seconds = parseDate(dep).map { Int($0.timeIntervalSince(now)) }
        return VStack(alignment: .leading, spacing: 10) {
            if cancelled {
                Text(t("app.walk.cancelled")).font(lf(22, 700)).foregroundStyle(C.cancel)
                if siblings.count >= 2 { Text(t("app.walk.cancelledHint")).font(T.small).foregroundStyle(C.text2) }
            } else {
                HStack(alignment: .bottom) {
                    Text(seconds.map { $0 < 60 ? t("app.walk.departing") : t("app.walk.inMinutes", ["minutes": $0 / 60]) } ?? formatTime(dep))
                        .font(lf(32, 700)).monospacedDigit().minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .trailing, spacing: 0) {
                        if late { Text(formatTime(board?.scheduledDeparture)).font(T.small).foregroundStyle(C.text2).strikethrough() }
                        Text(formatTime(dep)).font(lf(26, 700)).monospacedDigit()
                    }
                }
                .foregroundStyle(late ? C.late : C.text)
                HStack(spacing: 6) {
                    LucideIcon(name: "mapPin", size: 16, tint: C.text2)
                    Text([board?.name ?? leg.board.name, (board?.platform ?? leg.board.platform).map { WalkText.platform(d.train.mode, $0) }]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(lf(14, 600)).foregroundStyle(C.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if board?.platformChanged == true { Text(t("app.walk.platformChanged")).font(lf(13, 700)).foregroundStyle(C.yellowText) }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(cancelled ? C.cancel.opacity(0.12) : C.surface, border: cancelled ? C.cancel : C.line)
    }

    /// Autres départs de la ligne : repliés, sauf si celui-ci est supprimé. Un appui suit ce départ-là
    @ViewBuilder private func otherDepartures(_ d: TrainDetailResponse, _ cancelled: Bool) -> some View {
        let shown = others || cancelled
        Button { withAnimation(.easeOut(duration: 0.2)) { others.toggle() } } label: {
            HStack {
                Text(t("app.walk.nextDepartures")).font(lf(14, 700)).foregroundStyle(C.text2)
                Spacer()
                if !cancelled { LucideIcon(name: shown ? "chevronUp" : "chevronDown", size: 18, tint: C.text2) }
            }
            .padding(.horizontal, 16).frame(minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(cancelled)
        if shown {
            SiblingsStrip(trips: siblings, line: d.train.line) { x in
                CompanionSession.shared.switchRide(x.train.ref, x.train.serviceDate, x.estimatedTime ?? x.scheduledTime)
            }
        }
    }
}

// MARK: À bord

/// L'encart (arrêts restants, descente), puis les arrêts qui défilent et la suite.
private struct RideStepView: View {
    let s: CompanionState
    let details: [Int: TrainDetailResponse]
    let openMap: () -> Void

    var body: some View {
        if let r = s.ride, let d = r.detail, let leg = s.plan.currentLeg?.ride {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        LineBadge(line: d.train.line)
                        Text(d.train.headsign).font(lf(22, 700)).foregroundStyle(C.text).lineLimit(2)
                    }
                    .padding(.horizontal, 12).padding(.bottom, 10)
                    CompanionPanel(d: d).padding(.horizontal, 12)
                    RideSection(leg: leg, d: d, showVehicle: false, live: r)
                    OutlineButton(title: t("app.course.openMap"), icon: "map", action: openMap).padding(.horizontal, 12).padding(.top, 6)
                    NextSteps(s: s, details: details)
                }
                .padding(.top, 10).padding(.bottom, 16)
            }
        }
    }
}

private struct DoneView: View {
    let plan: CompanionPlan

    var body: some View {
        VStack(spacing: 8) {
            Mascot(mode: plan.faceMode, size: 140)
            Text(t("companion.arrived")).font(lf(28, 700)).foregroundStyle(C.text).padding(.top, 8)
            if let to = plan.destination { Text(to).font(T.body).foregroundStyle(C.text2) }
            PrimaryButton(title: t("app.walk.finish")) { CompanionSession.shared.stop() }.padding(.top, 16)
        }
        .multilineTextAlignment(.center)
        .padding(24)
    }
}
