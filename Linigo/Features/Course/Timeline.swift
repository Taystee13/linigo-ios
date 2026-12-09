import SwiftUI

/// Arrêts de la course dans un encart à défilement propre. Mon arrêt (ou, en mode compagnon, le prochain
/// arrêt) est la première ligne visible ; les arrêts déjà passés restent au-dessus, d'un geste vers le haut.
struct StopsFocus: View {
    let stops: [TrainStop]
    let mode: String
    var height: CGFloat = 440
    /// Mode compagnon : arrêt de descente choisi, et prochain arrêt suivi
    var alightIndex: Int? = nil
    var nextIndex: Int? = nil
    /// Véhicule sur la ligne (API) : à quai ou entre deux arrêts
    var progress: VehicleProgress? = nil
    /// Choix de la descente en cours : arrêts que l'on peut toucher
    var pickable: (Int, TrainStop) -> Bool = { _, _ in false }
    var onPick: (Int) -> Void = { _ in }

    /// Arrêt montré en premier
    static func focus(_ stops: [TrainStop], next: Int?) -> Int {
        next ?? stops.firstIndex(where: { $0.isSelected }) ?? stops.firstIndex(where: { !$0.isPassed }) ?? 0
    }

    var body: some View {
        let focus = Self.focus(stops, next: nextIndex)
        // La ligne de mon arrêt juste sous le fondu du haut
        let anchor = UnitPoint(x: 0.5, y: 0.04)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(stops.enumerated()), id: \.offset) { i, s in
                        let canPick = pickable(i, s)
                        TimelineRow(s: s, index: i, count: stops.count, mode: mode,
                                    isAlight: i == alightIndex, isNext: i == nextIndex, pickable: canPick,
                                    vehicle: VehicleOnRow.of(progress, row: i, stops: stops))
                            // La pastille d'un véhicule entre deux arrêts déborde sur la ligne suivante
                            .zIndex(progress?.afterStop == i ? 1 : 0)
                            .contentShape(Rectangle())
                            .onTapGesture { if canPick { onPick(i) } }
                            .accessibilityAddTraits(canPick ? .isButton : [])
                            .id(i)
                    }
                }
                .padding(.top, 8)
                // Assez de place sous le terminus pour qu'il puisse, lui aussi, venir en premier
                .padding(.bottom, height - 90)
            }
            .scrollIndicators(.hidden)
            .frame(height: height)
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0), .init(color: .black, location: 0.03),
                        .init(color: .black, location: 0.88), .init(color: .clear, location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            )
            .onAppear {
                proxy.scrollTo(focus, anchor: anchor)
                DispatchQueue.main.async { proxy.scrollTo(focus, anchor: anchor) }
            }
            .onChange(of: focus) { _, f in withAnimation { proxy.scrollTo(f, anchor: anchor) } }
        }
    }
}

/// Véhicule et rail parcouru sur une ligne de la timeline (même rendu que le site et Android)
struct VehicleOnRow: Equatable {
    /// Pastille à quai sur le point de cet arrêt
    var at = false
    /// Course pas encore partie (pastille au premier arrêt)
    var waiting = false
    /// Pastille entre cet arrêt et le suivant, avancée de cette fraction
    var leaving: Double? = nil
    var gps = false
    /// Rail plein (parcouru) en haut de la ligne, en bas jusqu'à `leaving` ou entièrement
    var topDone = true
    var bottomDone = true
    /// Mention sous le nom de l'arrêt (« Le véhicule est ici », « … arrive ici »)
    var note: String? = nil
    /// Phrase lue par VoiceOver sur la pastille
    var spoken = ""

    static func of(_ p: VehicleProgress?, row i: Int, stops: [TrainStop]) -> VehicleOnRow {
        guard let p else { return VehicleOnRow() }
        let gps = p.source == "gps"
        let suffix = gps ? " · GPS" : " · " + t("train.vehicleEstimated")
        var v = VehicleOnRow(gps: gps, topDone: i <= p.afterStop, bottomDone: i < p.afterStop)
        if i == p.afterStop {
            let here = stops[i].name
            if p.atStop {
                v.at = true
                v.waiting = p.notStarted
                v.note = (p.notStarted ? t("train.vehicleWaiting") : t("companion.vehicleAt")) + suffix
                v.spoken = p.notStarted ? t("train.vehicleSrWaiting", ["stop": here]) : t("train.vehicleSrAt", ["stop": here])
            } else {
                v.leaving = p.fraction
                let next = p.nextStop.map { stops[$0].name } ?? ""
                v.spoken = t("train.vehicleSrBetween", ["from": here, "to": next])
            }
        }
        if !p.atStop, i == p.nextStop { v.note = t("companion.vehicleNext") + suffix }
        return v
    }
}

/// Pastille du véhicule : pleine avec le GPS, en contour quand la position vient des horaires
struct VehicleBadge: View {
    let mode: String
    let gps: Bool

    var body: some View {
        ZStack {
            Circle().fill(gps ? C.violet : C.bg)
            Circle().strokeBorder(C.violet, lineWidth: gps ? 0 : 2.5)
            LucideIcon(name: Lucide.mode(mode), size: 18, tint: gps ? C.bg : C.violet)
        }
        .frame(width: 36, height: 36)
        .background(Circle().fill(C.violet.opacity(0.3)).frame(width: 44, height: 44))
    }
}

/// Rail d'une ligne : plein (parcouru) ou en pointillés (à venir), coupé à `split` (en points depuis le haut)
private struct RailSegment: View {
    let done: Bool
    var body: some View {
        GeometryReader { g in
            Path { p in
                p.move(to: CGPoint(x: 2, y: 0))
                p.addLine(to: CGPoint(x: 2, y: g.size.height))
            }
            .stroke(done ? C.violet : C.violet.opacity(0.45),
                    style: StrokeStyle(lineWidth: 4, lineCap: .butt, dash: done ? [] : [6, 5]))
        }
        .frame(width: 4)
    }
}

/// Une ligne de la liste des arrêts (Timeline de train-view.tsx) : heure, rail violet, nom et mentions.
struct TimelineRow: View {
    let s: TrainStop
    let index: Int
    let count: Int
    let mode: String
    var isAlight = false
    var isNext = false
    var pickable = false
    var vehicle = VehicleOnRow()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isLast = index == count - 1
        let isFirst = index == 0
        let schedIso = (isLast ? s.scheduledArrival : s.scheduledDeparture) ?? s.scheduledArrival ?? s.scheduledDeparture
        let estIso = isLast ? s.estimatedArrival : s.estimatedDeparture
        let sched = formatTime(schedIso)
        let est = estIso.map { formatTime($0) } ?? sched
        let late = !s.isSkipped && est != sched
        let dim = s.isPassed && !s.isSelected
        HStack(alignment: .top, spacing: 0) {
            // Heures alignées sur le contenu des encarts au-dessus (12 pt de marge + 14 pt intérieurs)
            VStack(alignment: .leading, spacing: 0) {
                Text(est)
                    .font(lf(18, late ? 700 : 600))
                    .monospacedDigit()
                    .foregroundStyle(late ? C.late : C.text)
                    .strikethrough(s.isSkipped)
                    .lineLimit(1)
                    .fixedSize()
                if late {
                    Text(sched).font(T.small).monospacedDigit().foregroundStyle(C.text2).strikethrough()
                }
            }
            .frame(width: 56, alignment: .leading)
            .padding(.leading, 26).padding(.trailing, 4).padding(.vertical, 12)

            // Point de l'arrêt sur le rail (le rail lui-même est dessiné en fond, sur toute la hauteur)
            let size: CGFloat = s.isSelected || isAlight ? 28 : 20
            ZStack {
                if vehicle.at {
                    // Véhicule à quai : sa pastille remplace le point
                    VehicleBadge(mode: mode, gps: vehicle.gps)
                        .accessibilityElement()
                        .accessibilityLabel(vehicle.spoken)
                } else if s.isPassed && !s.isSelected && !isAlight {
                    // Arrêt quitté : point plein, plus petit
                    Circle().fill(C.violet).frame(width: 14, height: 14)
                } else {
                    Circle().fill(C.bg)
                    Circle().strokeBorder(C.violet, lineWidth: 4)
                    if s.isSelected || isAlight { Circle().fill(isAlight ? C.yellow : C.violet).frame(width: 8, height: 8) }
                    if isNext && !isAlight { Circle().fill(C.violet).frame(width: 10, height: 10) }
                }
            }
            .frame(width: vehicle.at ? 36 : size, height: vehicle.at ? 36 : size)
            .padding(.top, 24 - (vehicle.at ? 18 : size / 2))
            .frame(width: 36)

            VStack(alignment: .leading, spacing: 2) {
                Text(s.name)
                    .font(lf(s.isSelected ? 21 : 18, s.isSelected ? 700 : 600))
                    .foregroundStyle(C.text)
                    .strikethrough(s.isSkipped)
                let marks = notes(isFirst: isFirst, isLast: isLast)
                if !marks.isEmpty || pickable {
                    HStack(spacing: 8) {
                        ForEach(Array(marks.enumerated()), id: \.offset) { _, n in
                            Text(n.0).font(lf(15, n.1 == C.text2 ? 400 : 600)).foregroundStyle(n.1)
                        }
                        if pickable { Text(t("companion.pickHere")).font(lf(15, 700)).foregroundStyle(C.violet) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 12).padding(.leading, 8).padding(.trailing, 12)
        }
        .background(alignment: .topLeading) {
            // Rail : centre à 86 + 18 pt (colonne des heures + moitié de la colonne du rail). Plein jusqu'au
            // véhicule, pointillés ensuite ; la distance d'un point au suivant est la hauteur de la ligne.
            GeometryReader { g in
                let h = g.size.height
                let cut = vehicle.leaving.map { 24 + h * $0 } ?? 24
                ZStack(alignment: .topLeading) {
                    if !isFirst { RailSegment(done: vehicle.topDone).frame(height: 24) }
                    if !isLast {
                        if let _ = vehicle.leaving {
                            RailSegment(done: true).frame(height: max(0, min(h, cut) - 24)).offset(y: 24)
                            RailSegment(done: false).frame(height: max(0, h - min(h, cut))).offset(y: min(h, cut))
                        } else {
                            RailSegment(done: vehicle.bottomDone).frame(height: max(0, h - 24)).offset(y: 24)
                        }
                    }
                }
                .padding(.leading, 102)
            }
        }
        .overlay(alignment: .topLeading) {
            // Véhicule entre cet arrêt et le suivant : à sa position estimée, peut déborder sur la ligne suivante
            if let f = vehicle.leaving {
                GeometryReader { g in
                    VehicleBadge(mode: mode, gps: vehicle.gps)
                        .position(x: 104, y: 24 + g.size.height * f)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.7), value: f)
                        .accessibilityElement()
                        .accessibilityLabel(vehicle.spoken)
                }
            }
        }
        .background(isAlight ? C.yellow.opacity(0.16) : s.isSelected ? C.violet.opacity(0.15) : .clear)
        .opacity(dim ? 0.6 : 1)
    }

    private func notes(isFirst: Bool, isLast: Bool) -> [(String, Color)] {
        var n: [(String, Color)] = []
        if let v = vehicle.note { n.append((v, C.violet)) }
        if isAlight { n.append((t("companion.alightLabel"), C.text)) }
        if s.isSelected { n.append((t("train.yourStopLabel"), C.violet)) }
        if s.isSkipped {
            n.append((t("train.skipped"), C.cancel))
        } else if let p = s.platform {
            n.append((t(mode == Mode.train ? "departures.platformTrain" : "departures.platformBus", ["code": p]), s.platformChanged == true ? C.late : C.text2))
        }
        if !s.isSkipped && s.noBoarding == true && !isLast { n.append((t("train.alightOnly"), C.text2)) }
        if !s.isSkipped && s.noAlighting == true && !isFirst { n.append((t("train.boardOnly"), C.text2)) }
        if isLast { n.append((t("train.arrival"), C.text2)) }
        return n
    }
}

/// Bandeau « Départs » : courses précédentes et suivantes de la même ligne, dans le même sens, à l'arrêt
/// consulté. La course ouverte est en couleur de ligne ; une autre s'affiche d'un appui, sur cette page.
struct SiblingsStrip: View {
    let trips: [TripSibling]
    let line: LineInfo
    let onOpen: (TripSibling) -> Void
    @State private var placed = false

    var body: some View {
        if trips.count >= 2 {
            let current = trips.firstIndex { $0.current == true }
            let bg = Color(api: line.color, fallback: C.violet)
            let fg = Color(api: line.textColor, fallback: C.text)
            VStack(alignment: .leading, spacing: 8) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 8) {
                            ForEach(Array(trips.enumerated()), id: \.offset) { i, s in
                                chip(s, bg: bg, fg: fg).id(i)
                            }
                        }
                        .padding(.horizontal, 14)
                    }
                    .scrollIndicators(.hidden)
                    .onAppear {
                        // À l'ouverture : la course en vue avec une course précédente à sa gauche
                        if !placed, let c = current {
                            placed = true
                            proxy.scrollTo(max(0, c - 1), anchor: .leading)
                        }
                    }
                    .onChange(of: current) { _, c in
                        guard let c else { return }
                        if !placed {
                            placed = true
                            proxy.scrollTo(max(0, c - 1), anchor: .leading)
                        }
                    }
                }
            }
            // Encart comme les autres : fond, filet, 14 pt dedans et 12 pt sur les côtés
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
            .padding(.horizontal, 12).padding(.vertical, 4)
        }
    }

    private func chip(_ s: TripSibling, bg: Color, fg: Color) -> some View {
        let isCurrent = s.current == true
        let cancelled = s.status == Status.cancelled
        let late = !cancelled && s.estimatedTime != nil && formatTime(s.estimatedTime) != formatTime(s.scheduledTime)
        let time = formatTime(late ? s.estimatedTime : s.scheduledTime)
        let day = formatDay(s.scheduledTime)
        let color: Color = isCurrent ? fg : cancelled ? C.cancel : late ? C.late : C.text
        return Button { if !isCurrent { onOpen(s) } } label: {
            VStack(spacing: 0) {
                Text(day).font(T.tiny).monospacedDigit().foregroundStyle(isCurrent ? fg : C.text2)
                Text(time).font(lf(20, 700)).monospacedDigit().foregroundStyle(color).strikethrough(cancelled)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(minWidth: 76)
            .background(isCurrent ? bg : C.surface2, in: square2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(t("app.course.departureAt", ["time": time, "date": day]) + (cancelled ? ", " + t("departures.cancelled") : ""))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}
