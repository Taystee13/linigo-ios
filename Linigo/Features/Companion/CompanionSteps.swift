import SwiftUI
import MapKit

// MARK: À pied

/// Étape à pied jusqu'à l'arrêt, la gare ou la destination : carte et prochaine manœuvre en haut, marge et
/// suite du trajet en dessous.
struct WalkStepView: View {
    let plan: CompanionPlan
    let w: WalkState
    let details: [Int: TrainDetailResponse]
    @State private var position: MapCameraPosition = .automatic
    @State private var compass = Compass()
    @State private var now = Date()

    private var next: PlanRide? { plan.leg(plan.current + 1)?.ride }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                map.frame(height: geo.size.height * 0.54)
                Rectangle().fill(C.line).frame(height: 1)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        info.padding(16)
                        NextSections(plan: plan, details: details, vehicleFirst: true)
                            .padding(.bottom, 16)
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
        .ticking(every: 10) { now = $0 }
        .onAppear {
            follow()
            compass.start()
        }
        .onDisappear { compass.stop() }
    }

    /// Carte orientée comme le téléphone ; l'arrêt visé tant que ma position n'est pas connue
    private func follow() {
        let target = w.leg.to.latLon ?? LatLon(lat: 50.85, lon: 4.35)
        let region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: target.lat, longitude: target.lon),
                                        latitudinalMeters: 400, longitudinalMeters: 400)
        position = .userLocation(followsHeading: true, fallback: .region(region))
    }

    private var map: some View {
        let path = (w.route?.coordinates ?? []).compactMap {
            $0.count >= 2 ? CLLocationCoordinate2D(latitude: $0[1], longitude: $0[0]) : nil
        }
        return Map(position: $position) {
            if path.count >= 2 {
                MapPolyline(coordinates: path).stroke(C.bg.opacity(0.6), style: StrokeStyle(lineWidth: 10, lineCap: .round, lineJoin: .round))
                MapPolyline(coordinates: path).stroke(C.violet, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            }
            if let p = w.leg.to.latLon {
                Annotation(w.leg.to.name, coordinate: CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon), anchor: .center) {
                    LucideIcon(name: next == nil ? "flag" : Lucide.mode(next?.mode), size: 18, tint: C.onYellow)
                        .frame(width: 34, height: 34)
                        .background(C.yellow, in: Circle())
                        .overlay(Circle().stroke(C.bg, lineWidth: 2))
                }
            }
            UserAnnotation()
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll, showsTraffic: false))
        .mapControlVisibility(.hidden)
        .overlay(alignment: .top) {
            ManeuverCard(w: w, heading: w.heading ?? compass.heading).padding(10)
        }
        .overlay(alignment: .bottomTrailing) {
            // Carte déplacée à la main : elle ne me suit plus
            if position.positionedByUser { recenter.padding(12) }
        }
    }

    private var recenter: some View {
        Button { withAnimation(.easeOut(duration: 0.4)) { follow() } } label: {
            HStack(spacing: 6) {
                LucideIcon(name: "crosshair", size: 18, tint: C.violet)
                Text(t("app.walk.recenter")).font(lf(14, 700)).foregroundStyle(C.violet)
            }
            .padding(.horizontal, 14).frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassSurface(radius: 22, interactive: true)
    }

    private var info: some View {
        let meters = w.progress?.metersLeft ?? Double(w.leg.meters)
        let seconds = w.progress?.secondsLeft ?? WalkGuide.seconds(Double(w.leg.meters))
        let line = [
            WalkText.distance(meters),
            t("companion.walkMinutes", ["minutes": WalkText.minutes(seconds)]),
            t("app.walk.arrival", ["time": formatTime(now.addingTimeInterval(Double(seconds)))]),
        ].joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 0) {
            // Bien en avance : l'heure à laquelle partir, en premier
            if let leave = w.leaveAt(now) { leaveCard(leave).padding(.bottom, 12) }
            Text(t("app.walk.walkTo", ["name": w.leg.to.name])).font(lf(17, 700)).foregroundStyle(C.text).lineLimit(2)
            Text(line).font(T.small).monospacedDigit().foregroundStyle(C.text2)
            if let next { vehicle(next).padding(.top, 12) }
            if w.noRoute && !w.routing {
                Text(t("app.walk.noRoute")).font(T.tiny).foregroundStyle(C.text2).padding(.top, 8)
            }
            if next != nil {
                Button { CompanionSession.shared.skip() } label: {
                    Text(t("app.walk.alreadyThere")).font(lf(14, 600)).foregroundStyle(C.violet)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func leaveCard(_ leave: Date) -> some View {
        HStack(spacing: 12) {
            LucideIcon(name: "clock", size: 22, tint: C.violet)
            VStack(alignment: .leading, spacing: 2) {
                Text(t("app.walk.leaveAt", ["time": formatTime(leave)])).font(lf(17, 700)).foregroundStyle(C.text)
                Text(WalkText.delay(Int(leave.timeIntervalSince(now) / 60)) + " · " + t("app.walk.leaveReminder"))
                    .font(T.small).foregroundStyle(C.text2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(C.violet.opacity(0.12), in: square2)
        .accessibilityElement(children: .combine)
    }

    /// Ce qui attend à l'arrêt : une ligne, et la marge
    private func vehicle(_ next: PlanRide) -> some View {
        var parts = [formatTime(w.nextDeparture ?? next.departure)]
        if let p = w.nextPlatform ?? next.board.platform { parts.append(WalkText.platform(p, next.mode)) }
        return HStack(spacing: 8) {
            if let l = next.line { LineBadge(line: l, small: true) } else { LucideIcon(name: Lucide.mode(next.mode), size: 18) }
            Text(parts.joined(separator: " · ")).font(lf(14, 600)).monospacedDigit()
                .foregroundStyle(w.nextCancelled ? C.cancel : C.text)
                .strikethrough(w.nextCancelled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let m = w.margin, !w.nextCancelled { MarginChip(seconds: m) }
        }
    }
}

private struct MarginChip: View {
    let seconds: Int

    var body: some View {
        let late = seconds < -30, tight = seconds < 60
        let fg = late ? C.late : tight ? C.yellowText : C.ok
        let bg = late ? C.late.opacity(0.16) : tight ? C.yellow.opacity(0.2) : C.ok.opacity(0.16)
        HStack(spacing: 5) {
            LucideIcon(name: "clock", size: 13, tint: fg)
            Text(WalkText.margin(seconds)).font(lf(13, 700)).foregroundStyle(fg)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(bg, in: square2)
    }
}

/// Prochaine manœuvre, comme une application de navigation : flèche, distance, consigne, puis la suivante.
private struct ManeuverCard: View {
    let w: WalkState
    let heading: Double?

    private var loading: Bool { w.progress == nil || (w.routing && w.route == nil) }
    private var arrived: Bool { w.arrived || w.progress?.arrived == true }

    var body: some View {
        let urgent = (w.margin ?? 0) < -30 && !arrived
        let fg = urgent ? C.onYellow : C.bg
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                icon(fg).frame(width: 48, height: 48)
                text.foregroundStyle(fg).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            if let after { then(after, fg) }
        }
        .background(urgent ? C.yellow : C.violet)
        .clipShape(square2)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func icon(_ fg: Color) -> some View {
        if loading {
            ProgressView().tint(fg)
        } else if arrived {
            LucideIcon(name: "circleCheck", size: 38, tint: fg)
        } else if let s = w.step {
            LucideIcon(name: Lucide.maneuver(s.maneuver), size: 40, tint: fg)
        } else {
            // Le dessin de la flèche pointe vers le nord-est : 45° de moins
            LucideIcon(name: "navigation", size: 34, tint: fg)
                .rotationEffect(.degrees((w.progress?.bearingToTarget ?? 0) - (heading ?? 0) - 45))
        }
    }

    @ViewBuilder private var text: some View {
        if loading {
            Text(t("app.walk.routing")).font(lf(16, 700))
        } else if arrived {
            Text(t("app.walk.atStop", ["name": w.leg.to.name])).font(lf(18, 700))
        } else {
            VStack(alignment: .leading, spacing: 0) {
                let s = w.step
                Text(WalkText.distance((s == nil ? nil : w.progress?.toManeuver) ?? w.progress?.metersLeft ?? 0))
                    .font(lf(28, 700)).monospacedDigit()
                Text(s.map { WalkText.instruction($0) } ?? t("app.walk.straight", ["name": w.leg.to.name]))
                    .font(lf(18, 700)).lineLimit(2)
            }
        }
    }

    /// Manœuvre suivante, si elle vient peu après celle-ci
    private var after: WalkStep? {
        guard !arrived, let s = w.step, s.distanceMeters < 120, let i = w.progress?.step, let steps = w.route?.steps,
              steps.indices.contains(i + 1) else { return nil }
        return steps[i + 1]
    }

    private func then(_ s: WalkStep, _ fg: Color) -> some View {
        HStack(spacing: 8) {
            Text(t("app.walk.then")).font(T.small).foregroundStyle(fg.opacity(0.85))
            LucideIcon(name: Lucide.maneuver(s.maneuver), size: 18, tint: fg)
            Text(WalkText.instruction(s)).font(lf(14, 600)).foregroundStyle(fg).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.black.opacity(0.12))
    }
}

/// Cap de la boussole, pour la flèche du guidage à vol d'oiseau (à l'arrêt, le GPS ne donne pas de cap)
@Observable
@MainActor
final class Compass: NSObject, CLLocationManagerDelegate {
    private(set) var heading: Double?
    @ObservationIgnored private let manager = CLLocationManager()

    func start() {
        manager.delegate = self
        manager.headingFilter = 5
        manager.startUpdatingHeading()
    }

    func stop() { manager.stopUpdatingHeading() }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        let h = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
        Task { @MainActor in self.heading = h }
    }
}

// MARK: À l'arrêt

/// Le véhicule à attendre (temps réel, quai), les prochains départs de la ligne, le matériel et les arrêts.
struct WaitStepView: View {
    let plan: CompanionPlan
    let r: RideState
    let d: TrainDetailResponse
    let details: [Int: TrainDetailResponse]
    @State private var siblings: [TripSibling] = []
    @State private var now = Date()

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    RideHeader(line: d.train.line, headsign: d.train.headsign,
                               caption: t("app.walk.waitTitle", ["mode": WalkText.line(nil, d.train.mode)]))
                        .padding(.horizontal, 12).padding(.vertical, 12)
                    WaitCard(leg: r.leg, d: d, now: now).padding(.horizontal, 12)
                    if siblings.count >= 2 {
                        Text(t("app.walk.nextDepartures")).font(lf(14, 700)).foregroundStyle(C.text2)
                            .padding(.horizontal, 16).padding(.top, 14)
                        // Un appui suit ce départ-là
                        SiblingsStrip(trips: siblings, line: d.train.line) { s in
                            CompanionSession.shared.switchRide(ref: s.train.ref, date: s.train.serviceDate, departure: s.estimatedTime ?? s.scheduledTime)
                        }
                    }
                    CurrentRide(r: r, d: d)
                    NextSections(plan: plan, details: details).padding(.bottom, 16)
                }
            }
            .scrollIndicators(.hidden)
            Rectangle().fill(C.line).frame(height: 1)
            VStack(spacing: 6) {
                PrimaryButton(title: t("app.companion.boarded"), icon: "circleCheck") { CompanionSession.shared.confirmBoarded() }
                Text(t("app.walk.boardHint")).font(T.tiny).foregroundStyle(C.text2).multilineTextAlignment(.center)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
        }
        .ticking(every: 5) { now = $0 }
        // Prochains départs de la même ligne à cet arrêt, relus chaque minute
        .task(id: r.leg.ref) {
            while !Task.isCancelled {
                if let s = try? await Api.shared.trainSiblings(r.leg.ref, date: r.leg.date, stop: r.leg.board.stopId) { siblings = s.trips }
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
    }
}

/// Compte à rebours, heure en temps réel et quai du véhicule attendu
private struct WaitCard: View {
    let leg: PlanRide
    let d: TrainDetailResponse
    let now: Date

    private var board: TrainStop? {
        let i = leg.boardIndex(in: d)
        return d.stops.indices.contains(i) ? d.stops[i] : nil
    }

    var body: some View {
        let cancelled = d.progress == "cancelled" || board?.isGone == true
        VStack(alignment: .leading, spacing: 10) {
            if cancelled {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("app.walk.cancelled")).font(lf(22, 700)).foregroundStyle(C.cancel)
                    Text(t("app.walk.cancelledHint")).font(T.small).foregroundStyle(C.text2)
                }
            } else {
                countdown
                place
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .card(cancelled ? C.cancel.opacity(0.12) : C.surface, border: cancelled ? C.cancel : C.line)
        .accessibilityElement(children: .combine)
    }

    private var countdown: some View {
        let scheduled = board?.scheduledDeparture
        let dep = board?.estimatedDeparture ?? scheduled ?? leg.departure
        let late = scheduled != nil && minutesBetween(scheduled, dep) > 0
        let seconds = parseDate(dep).map { Int($0.timeIntervalSince(now)) }
        let label = seconds.map { $0 < 60 ? t("app.walk.departing") : t("app.walk.inMinutes", ["minutes": $0 / 60]) } ?? formatTime(dep)
        return HStack(alignment: .lastTextBaseline) {
            Text(label).font(lf(32, 700)).minimumScaleFactor(0.6).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if late { Text(formatTime(scheduled)).font(T.small).foregroundStyle(C.text2).strikethrough() }
            Text(formatTime(dep)).font(lf(26, 700))
        }
        .monospacedDigit()
        .foregroundStyle(late ? C.late : C.text)
    }

    private var place: some View {
        var parts = [board?.name ?? leg.board.name]
        if let p = board?.platform ?? leg.board.platform { parts.append(WalkText.platform(p, d.train.mode)) }
        return HStack(spacing: 6) {
            LucideIcon(name: "mapPin", size: 16, tint: C.text2)
            Text(parts.joined(separator: " · ")).font(lf(14, 600)).foregroundStyle(C.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            if board?.platformChanged == true {
                Text(t("app.walk.platformChanged")).font(lf(13, 700)).foregroundStyle(C.yellowText)
            }
        }
    }
}

// MARK: À bord

/// L'encart (arrêts restants, descente), puis le matériel, les arrêts qui défilent et la suite.
struct RideStepView: View {
    let plan: CompanionPlan
    let r: RideState
    let d: TrainDetailResponse
    let details: [Int: TrainDetailResponse]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                RideHeader(line: d.train.line, headsign: d.train.headsign).padding(12)
                // « Quitter » est déjà dans la barre du haut
                CompanionPanel(d: d, showStop: false).padding(.horizontal, 12)
                CurrentRide(r: r, d: d)
                NextSections(plan: plan, details: details).padding(.bottom, 16)
            }
        }
        .scrollIndicators(.hidden)
    }
}

/// Ligne et destination, comme l'en-tête de la page Course
private struct RideHeader: View {
    let line: LineInfo
    let headsign: String
    var caption: String?

    var body: some View {
        HStack(spacing: 12) {
            LineBadge(line: line)
            VStack(alignment: .leading, spacing: 0) {
                if let caption { Text(caption).font(lf(13, 700)).foregroundStyle(C.violet) }
                Text(headsign).font(lf(22, 700)).foregroundStyle(C.text).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Course de l'étape en cours : perturbations, matériel, mode éditeur, arrêts qui suivent le véhicule, carte.
private struct CurrentRide: View {
    let r: RideState
    let d: TrainDetailResponse
    @State private var mapOpen = false

    var body: some View {
        VStack(spacing: 0) {
            AlertsGroup(alerts: d.alerts ?? [], compact: true).padding(.top, 8)
            RideVehicle(d: d)
            // Mode éditeur (Réglages) : numéro publié, matériel connu, correction et signalement
            if EditorMode.shared.active && d.train.mode != Mode.train {
                EditorCard(d: d) { await CompanionSession.shared.reload() }
                    .padding(.horizontal, 12).padding(.vertical, 4)
            }
            StopsFocus(stops: d.stops, mode: d.train.mode, height: 380, alightIndex: r.alightIndex,
                       nextIndex: r.progress?.phase == .waiting ? nil : r.progress?.nextStop, progress: r.vehicle)
                .padding(.top, 8)
            OutlineButton(title: t("app.course.openMap"), icon: "map") { mapOpen = true }
                .padding(.horizontal, 12).padding(.top, 6)
        }
        .fullScreenCover(isPresented: $mapOpen) {
            MapScreen(tripRef: (r.leg.ref, r.leg.date, r.leg.board.stopId), onClose: { mapOpen = false })
        }
    }
}
