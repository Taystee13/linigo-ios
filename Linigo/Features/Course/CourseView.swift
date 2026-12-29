import SwiftUI

/// Page d'une course : ligne et destination, statut à mon arrêt, perturbations, bandeau des départs de la
/// même ligne, même véhicule avant ou après, liste des arrêts centrée sur mon arrêt.
struct CourseView: View {
    let ref: String
    let date: Int?
    let stop: String?

    @State private var model = CourseModel()
    // Course affichée : celle du lien, puis celle touchée dans le bandeau (même page, sans transition)
    @State private var shownRef: String?
    @State private var shownDate: Int?
    @State private var now = Date()
    /// Choix de l'arrêt de descente (mode compagnon) en cours
    @State private var picking = false
    @State private var mapOpen = false
    private var companion: CompanionSession { CompanionSession.shared }
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss

    private var currentRef: String { shownRef ?? ref }
    private var currentDate: Int? { shownRef == nil ? date : shownDate }

    var body: some View {
        lifecycle(screen)
            // Course qui prend du retard ou est supprimée pendant qu'on la regarde : vibration d'alerte
            .sensoryFeedback(.warning, trigger: watch) { old, new in shouldWarn(old, new) }
            .onChange(of: NetworkStatus.shared.online) { _, ok in if ok { Task { await model.refresh() } } }
            // Confirmation d'un signalement d'affluence (encart du véhicule)
            .occupancyPopup()
            .fullScreenCover(isPresented: $mapOpen) {
                MapScreen(tripRef: (currentRef, currentDate, stop), onClose: { mapOpen = false })
            }
    }

    /// Contenu de la page : course, ou retour, erreur et chargement
    private var screen: some View {
        ZStack {
            C.bg.ignoresSafeArea()
            if let d = model.detail {
                content(d).transition(.opacity)
            } else {
                VStack(spacing: 0) {
                    HStack {
                        GlassBackButton { dismiss() }
                        Spacer()
                    }
                    .padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 8)
                    if model.notFound {
                        StateMessage(text: t("train.notFound"))
                    } else if model.error {
                        StateMessage(text: t("app.course.loadError"))
                    } else {
                        DepartureSkeleton().padding(.horizontal, 12)
                    }
                    Spacer()
                }
            }
        }
        .animation(.easeOut(duration: 0.22), value: model.detail == nil)
    }

    /// Démarrage, arrêt, premier plan et horloge de la page
    private func lifecycle<V: View>(_ v: V) -> some View {
        v
        // En-tête maison : bouton retour en verre à côté du numéro de ligne (retour par glissement conservé)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { model.start(currentRef, currentDate, stop) }
        .onDisappear { model.stop() }
        .onChange(of: phase) { _, p in
            if p == .active {
                now = Date()
                model.onForeground()
            } else if p == .background {
                model.onBackground()
            }
        }
        .ticking(every: 10) { now = $0 }
    }

    private func shouldWarn(_ old: Watch, _ new: Watch) -> Bool {
        old.ref == new.ref && !old.ref.isEmpty && new.level >= old.level + 2
    }

    private func show(_ ref: String, _ date: Int) {
        shownRef = ref
        shownDate = date
        model.start(ref, date, stop)
    }

    private func content(_ d: TrainDetailResponse) -> some View {
        let following = companion.isFollowing(currentRef)
        let riding = companion.riding(currentRef)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header(d)
                Group {
                    if following {
                        VStack(spacing: 8) {
                            // Étape en cours : encart de suivi ; étape à venir du trajet : le statut habituel
                            if riding != nil {
                                CompanionPanel(d: riding?.detail ?? d)
                            } else {
                                StatusCard(d: d, now: now, hasStop: stop != nil)
                            }
                            companionLink
                        }
                    } else {
                        StatusCard(d: d, now: now, hasStop: stop != nil)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                AlertsGroup(alerts: d.alerts ?? [], compact: true)
                SiblingsStrip(trips: model.siblings, line: d.train.line) { s in
                    model.select(s)
                    show(s.train.ref, s.train.serviceDate)
                }
                if d.continuesAs != nil || d.continuedFrom != nil {
                    SameVehicleCard(d: d) { l in show(l.train.ref, l.train.serviceDate) }
                }
                // Véhicule : dessin du matériel, équipements, affluence (comme la page du site)
                Group {
                    if d.train.operator_ == "sncb" && d.train.mode == Mode.bus {
                        ReplacementBusCard(d: d)
                    } else {
                        CompositionCard(d: d)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 4)
                // Mode éditeur (Réglages) : numéro publié, matériel connu, correction et signalement
                if EditorMode.shared.active && d.train.mode != Mode.train {
                    EditorCard(d: d) { await model.refresh() }
                        .padding(.horizontal, 12).padding(.vertical, 4)
                }
                Spacer().frame(height: 12)
                if picking && !following { pickBanner }
                let shown = riding?.detail ?? d
                let board = d.stops.firstIndex { $0.isSelected } ?? -1
                StopsFocus(
                    stops: shown.stops, mode: d.train.mode,
                    alightIndex: riding?.alightIndex,
                    nextIndex: riding?.progress?.nextStop,
                    progress: d.progress == "arrived" || d.progress == "cancelled" ? nil : riding?.vehicle ?? shown.vehicleProgress,
                    pickable: { i, st in picking && !following && i > board && !st.isSkipped && st.noAlighting != true },
                    onPick: { i in
                        picking = false
                        // Résumé du trajet dans l'onglet Compagnon, qui lance le guidage
                        guard let plan = CompanionPlan.forCourse(d, board: max(0, board), alight: i, date: currentDate) else { return }
                        companion.showPreview(plan)
                        Router.shared.showCompanion()
                    }
                )
                OutlineButton(title: t("app.course.openMap"), icon: "map") { mapOpen = true }
                    .padding(.horizontal, 12).padding(.top, 12)
                if let p = d.punctuality {
                    PunctualityCard(p: p).padding(.horizontal, 12).padding(.top, 12)
                }
                Spacer().frame(height: 24)
            }
        }
        .scrollIndicators(.hidden)
        // Tirer pour actualiser : la course est relue tout de suite
        .refreshable { await model.refresh() }
    }

    /// Retard à mon arrêt (minutes), ou suppression : une vibration d'alerte quand il grandit de 2 min ou plus
    private struct Watch: Equatable {
        let ref: String
        let level: Int
    }

    private var watch: Watch {
        guard let d = model.detail else { return Watch(ref: "", level: 0) }
        if d.progress == "cancelled" { return Watch(ref: d.train.ref, level: 10_000) }
        let sel = d.stops.first(where: { $0.isSelected }) ?? d.stops.first
        let late = sel.map { minutesBetween($0.scheduledDeparture ?? $0.scheduledArrival, $0.estimatedDeparture ?? $0.estimatedArrival) } ?? 0
        return Watch(ref: d.train.ref, level: max(0, late))
    }

    private func header(_ d: TrainDetailResponse) -> some View {
        HStack(spacing: 12) {
            GlassBackButton { dismiss() }
            // Numéro de ligne en grand, destination alignée sur sa hauteur
            Text(d.train.line.shortName)
                .font(lf(24, 700))
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(Color(api: d.train.line.textColor, fallback: C.text))
                .padding(.horizontal, 10)
                .frame(minWidth: 64, minHeight: 52, maxHeight: 52)
                .background(Color(api: d.train.line.color, fallback: C.surface2), in: shapeSm)
            Destination(headsign: d.train.headsign)
                .frame(height: 52)
            if d.progress != "arrived" && d.progress != "cancelled" || companion.isFollowing(currentRef) {
                companionButton
            }
        }
        .padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 4)
    }
}

extension CourseView {
    /// Mode compagnon : pastille à droite de la destination. Au repos : fond violet pâle, cloche et
    /// « Compagnon » en violet (flèche GPS, comme sur le site) ; en cours de choix : violet plein ; actif :
    /// violet plein, la flèche pulse doucement et un point vert dit que le suivi tourne.
    fileprivate var companionButton: some View {
        let following = companion.isFollowing(currentRef)
        let active = following || picking
        return Button {
            if following {
                Router.shared.showCompanion()
                return
            }
            withAnimation(.easeOut(duration: 0.2)) { picking.toggle() }
        } label: {
            VStack(spacing: 4) {
                LucideIcon(name: "navigation", size: 20, tint: active ? C.bg : C.violet, stroke: 2.2)
                    .companionPulse(following)
                Text(t(following ? "app.course.companionOn" : "app.course.companionShort"))
                    .font(lf(11, 700)).lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(active ? C.bg : C.violet)
            }
            .padding(.horizontal, 8)
            .frame(minWidth: 64, minHeight: 52, maxHeight: 52)
            .background(active ? C.violet : C.violet.opacity(0.14), in: shapeSm)
            .overlay(alignment: .topTrailing) {
                if following {
                    Circle().fill(C.ok).frame(width: 9, height: 9)
                        .overlay(Circle().stroke(C.bg, lineWidth: 2))
                        .offset(x: 3, y: -3)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(t("companion.title"))
        .accessibilityValue(following ? t("app.course.companionOn") : "")
    }

    /// Le guidage complet est dans son onglet
    fileprivate var companionLink: some View {
        Button { Router.shared.showCompanion() } label: {
            HStack(spacing: 8) {
                LucideIcon(name: "navigation", size: 18, tint: C.violet)
                Text(t("app.companion.openGuide")).font(lf(14, 700)).foregroundStyle(C.violet)
                Spacer(minLength: 0)
                LucideIcon(name: "chevronRight", size: 18, tint: C.violet)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(C.violet.opacity(0.12), in: shapeSm)
            .contentShape(shapeSm)
        }
        .buttonStyle(.plain)
    }

    /// Consigne discrète au-dessus de la liste pendant le choix de la descente
    fileprivate var pickBanner: some View {
        HStack(spacing: 8) {
            LucideIcon(name: "navigation", size: 20, tint: C.violet)
            Text(t("companion.pickHint")).font(lf(14, 600)).foregroundStyle(C.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            IconButton(symbol: "x", label: t("companion.cancel"), tint: C.text2, size: 18) { picking = false }
        }
        .padding(.leading, 12)
        .background(C.violet.opacity(0.16), in: shapeSm)
        .padding(.horizontal, 12).padding(.bottom, 8)
    }
}

/// Destination sur la hauteur du numéro de ligne : en une ligne si elle tient, sinon le premier mot
/// (la ville, ex. « SCLESSIN ») en grand et le reste en dessous, plus petit.
private struct Destination: View {
    let headsign: String

    var body: some View {
        let h = headsign.trimmingCharacters(in: .whitespaces)
        let parts = h.split(separator: " ", maxSplits: 1).map(String.init)
        ViewThatFits(in: .horizontal) {
            Text(h).font(lf(24, 700)).foregroundStyle(C.text).lineLimit(1).fixedSize()
            VStack(alignment: .leading, spacing: 0) {
                Text(parts.first ?? h).font(lf(24, 700)).foregroundStyle(C.text).lineLimit(1)
                if parts.count > 1 {
                    Text(parts[1]).font(lf(15)).foregroundStyle(C.text2).lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Encart de statut (StatusCard de train-view.tsx), repris dans l'aperçu d'une course sur la carte.
struct StatusCard: View {
    let d: TrainDetailResponse
    let now: Date
    let hasStop: Bool

    var body: some View {
        if let sel = d.stops.first(where: { $0.isSelected }) ?? d.stops.first, let first = d.stops.first, let last = d.stops.last {
            let cancelled = d.progress == "cancelled"
            let est = sel.estimatedDeparture ?? sel.scheduledDeparture ?? sel.scheduledArrival
            let sched = sel.scheduledDeparture ?? sel.scheduledArrival
            let late = formatTime(est) != formatTime(sched)
            HStack(spacing: 10) {
                if d.progress == "approaching" || d.progress == "at_stop" {
                    ArrivingVehicle(mode: d.train.mode, size: 22)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(cancelled && d.train.mode != Mode.train ? t("train.cancelledTrip") : t("train.status.\(d.progress)"))
                        .font(lf(17, 600))
                        .foregroundStyle(cancelled ? C.cancel : C.text)
                    let s = sub(sel: sel, first: first, last: last)
                    if !s.isEmpty { Text(s).font(lf(15)).foregroundStyle(C.text2) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 0) {
                    if late {
                        Text(formatTime(sched)).font(T.small).monospacedDigit().foregroundStyle(C.text2).strikethrough()
                    }
                    HStack(alignment: .top, spacing: 1) {
                        Text(formatTime(est))
                            .font(lf(30, 700))
                            .monospacedDigit()
                            .foregroundStyle(late ? C.late : C.text)
                            .strikethrough(cancelled)
                        if !cancelled && sel.estimatedDeparture != nil { LiveIcon(size: 16) }
                    }
                    if !hasStop { Text(d.originName).font(T.small).foregroundStyle(C.text2) }
                }
            }
            .padding(14)
            .card(border: cancelled ? C.cancel : C.line)
        }
    }

    private func sub(sel: TrainStop, first: TrainStop, last: TrainStop) -> String {
        switch d.progress {
        case "cancelled":
            return t(d.train.mode == Mode.train ? "train.cancelledSub" : "train.cancelledTripSub")
        case "not_started":
            if hasStop && sel.stopId == first.stopId { return t("train.fromYourStop") }
            return t("train.fromOrigin", ["origin": d.originName, "time": formatTime(first.estimatedDeparture ?? first.scheduledDeparture)])
        case "approaching":
            if hasStop {
                let m = minutesUntil(sel.estimatedArrival ?? sel.scheduledArrival ?? sel.scheduledDeparture, now: now)
                return m <= 0 ? t("app.course.arrivingNow") : t("app.course.arrivesIn", ["minutes": m])
            }
            return d.nextStopName.map { t("train.nextStop", ["name": $0]) } ?? ""
        case "at_stop":
            return d.nextStopName.map { t("train.nextStop", ["name": $0]) } ?? ""
        case "departed":
            return d.nextStopName.map { t("train.nextStop", ["name": $0]) } ?? t("train.leftYourStop")
        default:
            return t("train.terminus", ["name": last.name])
        }
    }
}

/// Même véhicule : la course qu'il fait juste après (on peut rester à bord) et celle d'où il arrive.
private struct SameVehicleCard: View {
    let d: TrainDetailResponse
    let onOpen: (LinkedTrip) -> Void

    var body: some View {
        let key = d.train.mode == Mode.tram ? "app.course.sameTram" : d.train.mode == Mode.metro ? "app.course.sameMetro" : "app.course.sameBus"
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                LucideIcon(name: Lucide.mode(d.train.mode), size: 19, tint: C.violet)
                Text(t(key)).font(lf(14, 600)).foregroundStyle(C.violet)
            }
            .padding(.horizontal, 14).padding(.top, 10)
            if let l = d.continuedFrom {
                row(t("app.course.comesFrom", ["stop": l.stopName ?? "", "time": formatTime(l.time)]), l)
            }
            if let l = d.continuesAs {
                row(t("app.course.continuesAs", ["stop": l.stopName ?? "", "time": formatTime(l.time)]), l)
            }
            Spacer().frame(height: 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .padding(.horizontal, 12).padding(.vertical, 4)
    }

    private func row(_ label: String, _ l: LinkedTrip) -> some View {
        Button { onOpen(l) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(label).font(T.small).foregroundStyle(C.text2)
                    HStack(spacing: 8) {
                        LineBadge(line: l.line, small: true)
                        Text(l.headsign ?? "").font(lf(16, 600)).foregroundStyle(C.text).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                LucideIcon(name: "chevronRight", size: 18, tint: C.text2)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Fiabilité de la course sur les derniers jours
private struct PunctualityCard: View {
    let p: TrainPunctuality

    var body: some View {
        let rate = Int(p.onTimeRate.rounded())  // déjà en % dans l’API (87 = 87 %)
        HStack(spacing: 12) {
            Text("\(rate) %").font(lf(26, 700)).monospacedDigit().foregroundStyle(rate >= 85 ? C.ok : rate >= 65 ? C.late : C.cancel)
            VStack(alignment: .leading, spacing: 2) {
                Text(t("app.course.onTime")).font(lf(16, 600)).foregroundStyle(C.text)
                Text(t("app.course.punctualitySub", ["days": p.days, "delay": String(format: "%.1f", p.averageDelayMinutes ?? 0)]))
                    .font(T.small).foregroundStyle(C.text2)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .card()
    }
}

private extension View {
    /// Flèche qui pulse doucement toutes les quelques secondes pendant le suivi
    @ViewBuilder func companionPulse(_ on: Bool) -> some View {
        if on {
            modifier(CompanionPulse())
        } else {
            self
        }
    }
}

private struct CompanionPulse: ViewModifier {
    @State private var scale: Double = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale)
            .task {
                // Animations réduites (réglage d'accessibilité) : flèche immobile
                while !Task.isCancelled && !reduceMotion {
                    for v in [1.22, 1.0] {
                        withAnimation(.easeInOut(duration: 0.35)) { scale = v }
                        try? await Task.sleep(nanoseconds: 350_000_000)
                    }
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                }
            }
    }
}
