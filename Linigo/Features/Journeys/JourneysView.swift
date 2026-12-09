import SwiftUI

/// Itinéraires : même construction que l'accueil (logo, panneau à trait jaune), trajet de A à B ou
/// recherche par ligne ; ensuite l'heure et la recherche, sur toute la largeur.
struct JourneysView: View {
    @State private var model = JourneysModel()
    @State private var lines = LineSearchModel()
    @State private var lineMode = false
    @State private var pickingTime = false
    @State private var draftTime = Date()
    @State private var demoDone = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                LogoHeader()
                panel
                if lineMode {
                    LineResults(model: lines)
                } else {
                    suggestionsList
                    whenBlock
                    results
                }
                Spacer().frame(height: 24)
            }
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(C.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: lineMode) { _, on in if on { lines.load() } }
        .sheet(isPresented: $pickingTime) { timeSheet }
        .task { runDemo() }
    }

    /// Captures du CI : -demoFrom / -demoTo (« lat,lon ») ou -demoLine
    private func runDemo() {
        guard !demoDone else { return }
        demoDone = true
        let d = UserDefaults.standard
        if let l = d.string(forKey: "demoLine") {
            lineMode = true
            lines.load()
            lines.setQuery(l)
        } else if let f = d.string(forKey: "demoFrom"), let to = d.string(forKey: "demoTo") {
            model.set(from: Place(id: f, name: f), to: Place(id: to, name: to))
        }
    }

    // MARK: Panneau

    private var panel: some View {
        let saved = Store.shared.isSaved(from: model.from?.id, to: model.to?.id)
        return YellowPanel {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(t("nav.routes"))
                        .font(lf(34, 700)).kerning(-0.5)
                        .foregroundStyle(C.text)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                    // Trajet enregistré : l'étoile à la même place que celle de l'arrêt sur l'accueil
                    if !lineMode && model.from != nil && model.to != nil {
                        IconButton(symbol: saved ? "starFilled" : "star", label: t(saved ? "journeys.unsaveTrip" : "journeys.saveTrip"), tint: saved ? C.yellow : C.text2) {
                            model.toggleSaved()
                        }
                    }
                }
                Segmented(options: [t("app.journeys.modeTrip"), t("app.journeys.modeLine")], selected: lineMode ? 1 : 0) { i in
                    hideKeyboard()
                    lineMode = i == 1
                }
                .padding(.top, 8).padding(.trailing, 10)
                Spacer().frame(height: 10)
                if lineMode {
                    LinigoField(text: Binding(get: { lines.query }, set: { lines.setQuery($0) }), placeholder: t("app.journeys.linePlaceholder"))
                        .padding(.trailing, 10)
                    NetworkTabs(nets: FILTER_OPERATORS, selected: lines.networks) { lines.networks = $0 }
                        .padding(.trailing, 10)
                } else {
                    HStack(spacing: 0) {
                        VStack(spacing: 8) {
                            placeField(0)
                            placeField(1)
                        }
                        IconButton(symbol: "arrowUpDown", label: t("journeys.swap"), tint: C.text2) { model.swap() }
                    }
                    // Réseaux à prendre, comme le filtre de l'accueil
                    NetworkTabs(nets: FILTER_OPERATORS, selected: model.networks) { model.setNetworks($0) }
                        .padding(.trailing, 10)
                }
            }
            .padding(.leading, 14).padding(.trailing, 4).padding(.top, 10).padding(.bottom, 14)
        }
    }

    private func placeField(_ field: Int) -> some View {
        let text = field == 0 ? model.fromText : model.toText
        let binding = Binding<String>(get: { field == 0 ? model.fromText : model.toText }, set: { model.edit(field, $0) })
        // « Ma position » seulement dans un champ vide : pas d'icône en double à côté d'un lieu choisi
        let locate: AnyView? = text.isEmpty ? AnyView(
            IconButton(symbol: "locateFixed", label: t("journeys.myPosition"), tint: C.violet, size: 16) {
                hideKeyboard()
                model.myPosition(field)
            }
        ) : nil
        return LinigoField(
            text: binding,
            placeholder: t(field == 0 ? "journeys.fromPlaceholder" : "journeys.toPlaceholder"),
            leading: field == 0 ? "circleDot" : "mapPin",
            trailing: locate,
            onFocus: { on in if on { model.edit(field) } }
        )
    }

    @ViewBuilder private var suggestionsList: some View {
        if model.editing != nil && !model.suggestions.isEmpty {
            VStack(spacing: 0) {
                ForEach(model.suggestions, id: \.self) { s in
                    Button {
                        hideKeyboard()
                        model.pick(s)
                    } label: {
                        HStack(spacing: 10) {
                            LucideIcon(name: s.isAddress ? "mapPin" : Lucide.mode(s.operators.contains("sncb") ? Mode.train : Mode.bus), size: 18, tint: C.text2)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(s.place.name).font(T.body).foregroundStyle(C.text).lineLimit(1)
                                let sub = s.isAddress
                                    ? [t("journeys.address"), s.place.detail].compactMap { $0 }.joined(separator: " · ")
                                    : [s.place.detail, s.operators.isEmpty ? nil : s.operators.map(operatorName).joined(separator: ", ")].compactMap { $0 }.joined(separator: " · ")
                                if !sub.isEmpty { Text(sub).font(T.tiny).foregroundStyle(C.text2).lineLimit(1) }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .frame(minHeight: 52)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .card()
            .padding(.horizontal, 12).padding(.vertical, 6)
        }
    }

    // MARK: Heure et recherche

    private var whenBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            Segmented(options: [t("journeys.when"), t("journeys.arriveBy")], selected: model.arriveBy ? 1 : 0) { model.setArriveBy($0 == 1) }
            HStack(spacing: 8) {
                TimeChip(label: t("journeys.now"), on: model.time == nil) { model.setTime(nil) }
                TimeChip(label: model.time.map { formatTime($0) } ?? t("app.journeys.pickTime"), on: model.time != nil, icon: "clock") {
                    draftTime = model.time ?? Date()
                    pickingTime = true
                }
            }
            .padding(.top, 8)
            PrimaryButton(title: t("journeys.search"), icon: "search") {
                hideKeyboard()
                model.search()
            }
            .padding(.top, 12)
            if model.locating { Text(t("journeys.locating")).font(T.small).foregroundStyle(C.text2).padding(.top, 6) }
            if model.geoDenied { Text(t("journeys.geoDenied")).font(T.small).foregroundStyle(C.late).padding(.top, 6) }
            let trips = Store.shared.favoriteTrips
            if !trips.isEmpty && model.data == nil {
                Text(t("journeys.savedTrips")).font(lf(14, 600)).foregroundStyle(C.text).padding(.top, 16).padding(.bottom, 6)
                ForEach(trips, id: \.self) { trip in
                    Button { model.use(trip) } label: {
                        HStack(spacing: 8) {
                            LucideIcon(name: "starFilled", size: 18, tint: C.yellow)
                            Text("\(trip.fromName) → \(trip.toName)").font(T.body).foregroundStyle(C.text).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 12)
    }

    private var timeSheet: some View {
        VStack(spacing: 16) {
            DatePicker("", selection: $draftTime, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .environment(\.timeZone, BRUSSELS)
                .environment(\.locale, Locale(identifier: "fr_BE"))
            PrimaryButton(title: "OK") {
                var d = draftTime
                // Heure déjà passée de plus d'une heure : demain
                if d < Date().addingTimeInterval(-3600) { d = d.addingTimeInterval(86400) }
                pickingTime = false
                model.setTime(d)
            }
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 20)
        .presentationDetents([.height(320)])
        .presentationBackground(C.surface)
    }

    // MARK: Résultats

    @ViewBuilder private var results: some View {
        let msg: String? = {
            switch model.status {
            case .loading: return t("journeys.searching")
            case .error: return t("journeys.error")
            case .pick: return t("journeys.pickBoth")
            case .same: return t("journeys.samePlace")
            case .tooFar: return t("journeys.tooFar")
            case .noResult: return t("journeys.noResult")
            default: return model.data == nil ? t("journeys.empty") : nil
            }
        }()
        if let msg { StateMessage(text: msg, color: model.status == .error ? C.cancel : C.text2) }
        if let data = model.data, !data.journeys.isEmpty {
            Rectangle().fill(C.line).frame(height: 1)
            Text(data.arriveBefore.map { t("journeys.arriveByResult", ["time": formatTime($0)]) } ?? t("journeys.resultsLabel"))
                .font(lf(14, 600)).foregroundStyle(C.text2)
                .padding(.leading, 12).padding(.top, 14).padding(.bottom, 8)
            if model.arriveBy && data.earlierArriveBefore != nil {
                OutlineButton(title: t("journeys.earlier"), icon: "chevronUp") { model.more() }
                    .padding(.horizontal, 12).padding(.vertical, 4)
            }
            ForEach(data.journeys) { j in
                JourneyCard(j: j, open: model.expanded == j.id) {
                    withAnimation(.easeOut(duration: 0.2)) { model.expand(j.id) }
                }
            }
            if !model.arriveBy && data.nextDepartureAfter != nil {
                OutlineButton(title: model.status == .more ? t("journeys.searching") : t("journeys.later"), icon: "chevronDown") { model.more() }
                    .padding(12)
            }
        }
    }
}

private struct TimeChip: View {
    let label: String
    let on: Bool
    var icon: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { LucideIcon(name: icon, size: 18, tint: on ? C.violet : C.text2) }
                Text(label).font(lf(15, on ? 700 : 500)).monospacedDigit().foregroundStyle(C.text)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .card(on ? C.violet.opacity(0.16) : C.surface, border: on ? C.violet : C.line)
        }
        .buttonStyle(.plain)
    }
}

/// Un trajet : heures, durée, lignes ; déplié, les étapes.
private struct JourneyCard: View {
    let j: Journey
    let open: Bool
    let toggle: () -> Void

    var body: some View {
        let rides = j.rides
        let cancelled = rides.contains { $0.cancelled == true }
        let late = rides.first.map { minutesBetween($0.from.scheduledTime, $0.from.estimatedTime ?? $0.from.scheduledTime) } ?? 0
        // Rester à bord (même véhicule qui change de numéro) n'est pas une correspondance
        let changes = max(0, j.transfers - rides.filter { $0.staySeated == true }.count)
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("\(formatTime(j.departureTime)) → \(formatTime(j.arrivalTime))")
                            .font(T.countdown).monospacedDigit()
                            .foregroundStyle(cancelled ? C.text2 : C.text)
                            .strikethrough(cancelled)
                        Spacer()
                        Text(formatDuration(j.durationMinutes)).font(lf(17, 600)).monospacedDigit().foregroundStyle(C.text)
                    }
                    HStack(spacing: 0) {
                        ScrollView(.horizontal) {
                            HStack(spacing: 4) {
                                ForEach(Array(rides.enumerated()), id: \.offset) { i, r in
                                    if i > 0 { LucideIcon(name: "chevronRight", size: 15, tint: C.text2) }
                                    LineBadge(line: r.line, small: true)
                                }
                            }
                        }
                        .scrollIndicators(.hidden)
                        if late >= 1 { Text(t("journeys.delayed", ["minutes": late])).font(lf(14, 600)).foregroundStyle(C.late).padding(.leading, 8) }
                        if cancelled { Text(t("journeys.cancelled")).font(lf(14, 600)).foregroundStyle(C.cancel).padding(.leading, 8) }
                        Text(changes == 0 ? t("journeys.direct") : t("journeys.transfers", ["count": changes]))
                            .font(T.small).foregroundStyle(C.text2).padding(.leading, 8).fixedSize()
                        LucideIcon(name: open ? "chevronUp" : "chevronDown", size: 18, tint: C.text2).padding(.leading, 4)
                    }
                }
                .padding(14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                Rectangle().fill(C.line).frame(height: 1)
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(j.legs.enumerated()), id: \.offset) { _, leg in
                        switch leg {
                        case .ride(let r):
                            if r.staySeated == true {
                                StaySeated(leg: r)
                            } else if let c = r.connection {
                                ConnectionInfo(conn: c)
                            }
                            RideLeg(leg: r)
                        case .walk(let w):
                            HStack(spacing: 8) {
                                LucideIcon(name: "footprints", size: 19, tint: C.text2)
                                Text(t("journeys.walk", ["minutes": minutesBetween(w.departureTime, w.arrivalTime), "meters": w.distanceMeters ?? 0]))
                                    .font(T.small).foregroundStyle(C.text2)
                            }
                            .padding(.leading, 4)
                        }
                    }
                }
                .padding(14)
            }
        }
        .card()
        .padding(.horizontal, 12).padding(.vertical, 5)
    }
}

/// Le véhicule change de numéro sans qu'on descende (E82 qui continue en 827) : pas de correspondance.
private struct StaySeated: View {
    let leg: JourneyRideLeg

    var body: some View {
        HStack(spacing: 8) {
            LucideIcon(name: Lucide.mode(leg.mode), size: 19, tint: C.violet)
            Text(t("app.journeys.staySeated", ["line": leg.line.shortName])).font(lf(14, 600)).foregroundStyle(C.text)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(C.violet.opacity(0.12), in: square2)
    }
}

/// Correspondance : marge, plan B direct.
private struct ConnectionInfo: View {
    let conn: JourneyConnection

    var body: some View {
        let secs = abs(conn.marginSeconds ?? 0)
        let margin = secs >= 60 ? "\(secs / 60) min" : "\(secs) s"
        let color: Color = conn.status == "missed" || conn.status == "cancelled" ? C.cancel : conn.status == "tight" ? C.late : C.text
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                Text(t("journeys.connection.\(conn.status)", ["margin": margin])).font(lf(14, 600)).foregroundStyle(color)
                if conn.status != "cancelled" && conn.realtime != true {
                    Text("  " + t("journeys.connection.schedule")).font(T.small).foregroundStyle(C.text2)
                }
            }
            if let f = conn.fallback {
                HStack(spacing: 6) {
                    Text(t("journeys.connection.fallback")).font(lf(14, 600)).foregroundStyle(C.text)
                    LineBadge(line: f.line, small: true)
                    Text("\(f.headsign) · \(formatTime(f.departureTime)) → \(formatTime(f.arrivalTime))")
                        .font(T.small).monospacedDigit().foregroundStyle(C.text).lineLimit(2)
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(C.surface2)
    }
}

/// Étape en véhicule : filet coloré de la ligne, montée, ligne et direction, arrêts, descente.
private struct RideLeg: View {
    let leg: JourneyRideLeg
    @State private var showStops = false

    var body: some View {
        let color = Color(api: leg.line.color, fallback: C.violet)
        let stops = leg.intermediate ?? []
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 0) {
                Circle().strokeBorder(color, lineWidth: 3).background(Circle().fill(C.surface)).frame(width: 14, height: 14)
                Rectangle().fill(color).frame(width: 4)
                Circle().strokeBorder(color, lineWidth: 3).background(Circle().fill(C.surface)).frame(width: 14, height: 14)
            }
            .frame(width: 18)
            .padding(.top, 4)
            VStack(alignment: .leading, spacing: 0) {
                CallLine(call: leg.from, mode: leg.mode)
                HStack(spacing: 8) {
                    ModeIcon(mode: leg.mode, size: 16)
                    LineBadge(line: leg.line, small: true)
                    Text([leg.tripName, t("journeys.towards", ["headsign": leg.headsign])].compactMap { $0 }.joined(separator: " "))
                        .font(lf(15)).foregroundStyle(C.text2).lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if leg.cancelled == true { Text(t("journeys.cancelled")).font(lf(14, 600)).foregroundStyle(C.cancel) }
                }
                .padding(.vertical, 8)
                // Itinéraire affiché : sa course est préchargée pour « Voir le trajet »
                .onAppear { if let tr = leg.train { CourseCache.prefetch(tr.ref, tr.serviceDate, leg.from.place.stopId) } }
                HStack(spacing: 14) {
                    Button { if !stops.isEmpty { withAnimation { showStops.toggle() } } } label: {
                        Text(t("journeys.stops", ["count": stops.count])).font(lf(14, 600)).foregroundStyle(C.text2).padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    if let tr = leg.train {
                        Button {
                            Router.shared.push(.course(ref: tr.ref, date: tr.serviceDate, stop: leg.from.place.stopId))
                        } label: {
                            Text(t("journeys.seeTrain")).font(lf(14, 600)).foregroundStyle(C.violet).padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                    }
                }
                if showStops {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(stops.enumerated()), id: \.offset) { _, c in
                            HStack(spacing: 0) {
                                Text(formatTime(c.scheduledTime)).font(T.small).monospacedDigit().foregroundStyle(C.text2).frame(width: 48, alignment: .leading)
                                Text(c.place.name).font(T.small).foregroundStyle(C.text2).lineLimit(1)
                            }
                            .frame(height: 22)
                        }
                    }
                    .padding(.vertical, 4)
                }
                CallLine(call: leg.to, mode: leg.mode)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct CallLine: View {
    let call: JourneyCall
    let mode: String

    var body: some View {
        let late = call.estimatedTime.map { minutesBetween(call.scheduledTime, $0) } ?? 0
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            HStack(spacing: 4) {
                Text(formatTime(call.scheduledTime)).font(lf(17, 700)).monospacedDigit().foregroundStyle(C.text)
                if late >= 1 { Text(t("journeys.delayed", ["minutes": late])).font(lf(14, 600)).foregroundStyle(C.late) }
            }
            Text(call.place.name).font(lf(17, 600)).foregroundStyle(C.text).lineLimit(2)
            if let p = call.platform {
                Text(t(mode == Mode.train ? "journeys.platform" : "journeys.platformBus", ["code": p])).font(T.small).foregroundStyle(C.text2)
            }
            Spacer(minLength: 0)
        }
    }
}

/// Résultats de la recherche par ligne : le train trouvé par son numéro, puis les lignes de bus, tram, métro.
private struct LineResults: View {
    let model: LineSearchModel

    var body: some View {
        let train = model.train.flatMap { model.networks.isEmpty || model.networks.contains("sncb") ? $0 : nil }
        let found = model.matches()
        VStack(alignment: .leading, spacing: 0) {
            Spacer().frame(height: 10)
            if let tr = train?.train {
                ResultRow(mode: tr.mode, line: tr.line, title: [tr.tripName, tr.headsign].compactMap { $0 }.joined(separator: " → "), subtitle: operatorName(tr.operator_)) {
                    Router.shared.push(.course(ref: tr.ref, date: tr.serviceDate, stop: nil))
                }
            }
            // Par position : deux lignes au même identifiant ne doivent pas se confondre
            ForEach(Array(found.enumerated()), id: \.offset) { _, l in
                ResultRow(
                    mode: l.mode ?? Mode.bus, line: l.info,
                    title: (l.directions ?? []).map(\.headsign).joined(separator: " \u{2194}\u{FE0E} ").ifEmpty(l.longName ?? ""),
                    subtitle: [l.operatorName, l.region].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                ) {
                    Router.shared.push(.line(slug: l.slug))
                }
            }
            if model.query.trimmingCharacters(in: .whitespaces).isEmpty {
                StateMessage(text: t("app.journeys.lineHint"))
            } else if model.lines == nil && !model.linesError {
                StateMessage(text: t("departures.updating"))
            } else if train == nil && found.isEmpty {
                StateMessage(text: t("search.noResult"))
            }
        }
    }
}

private struct ResultRow: View {
    let mode: String
    let line: LineInfo
    let title: String
    let subtitle: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ModeIcon(mode: mode)
                LineBadge(line: line, small: true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(T.body).foregroundStyle(C.text).lineLimit(2).multilineTextAlignment(.leading)
                    if !subtitle.isEmpty { Text(subtitle).font(T.tiny).foregroundStyle(C.text2).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24).padding(.vertical, 8)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Rectangle().fill(C.line).frame(height: 1).padding(.horizontal, 12) }
    }
}

extension String {
    func ifEmpty(_ other: String) -> String { isEmpty ? other : self }
}
