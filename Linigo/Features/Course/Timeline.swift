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
                                    isAlight: i == alightIndex, isNext: i == nextIndex, pickable: canPick)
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

/// Une ligne de la liste des arrêts (Timeline de train-view.tsx) : heure, rail violet, nom et mentions.
struct TimelineRow: View {
    let s: TrainStop
    let index: Int
    let count: Int
    let mode: String
    var isAlight = false
    var isNext = false
    var pickable = false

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
                Circle().fill(C.bg)
                Circle().strokeBorder(C.violet, lineWidth: 4)
                if s.isSelected || isAlight { Circle().fill(isAlight ? C.yellow : C.violet).frame(width: 8, height: 8) }
                if isNext && !isAlight { Circle().fill(C.violet).frame(width: 10, height: 10) }
            }
            .frame(width: size, height: size)
            .padding(.top, 24 - size / 2)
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
            // Rail violet : centre à 86 + 18 pt (colonne des heures + moitié de la colonne du rail)
            VStack(spacing: 0) {
                Rectangle().fill(isFirst ? Color.clear : C.violet).frame(width: 4, height: 24)
                Rectangle().fill(isLast ? Color.clear : C.violet).frame(width: 4)
            }
            .padding(.leading, 102)
        }
        .background(isAlight ? C.yellow.opacity(0.16) : s.isSelected ? C.violet.opacity(0.15) : .clear)
        .opacity(dim ? 0.6 : 1)
    }

    private func notes(isFirst: Bool, isLast: Bool) -> [(String, Color)] {
        var n: [(String, Color)] = []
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
