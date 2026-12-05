import SwiftUI

/// Accueil « À proximité » : l'arrêt où l'on se trouve en grand (le toucher ouvre la recherche) et ses
/// prochains départs. Sert aussi de page d'un arrêt (fixedId), ouverte depuis une ligne.
struct DeparturesView: View {
    var fixedId: String? = nil
    var fixedName: String? = nil

    @State private var model = DeparturesModel()
    @State private var picking = false
    @State private var now = Date()
    @State private var showInfo = false
    @State private var demoDone = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            C.bg.ignoresSafeArea()
            if picking {
                StopPicker(model: model) { picking = false }
                    .transition(.opacity)
            } else {
                home
            }
        }
        .animation(.easeOut(duration: 0.18), value: picking)
        .toolbar(.hidden, for: .navigationBar)
        .task { model.start(fixedId: fixedId, fixedName: fixedName) }
        .onChange(of: phase) { _, p in
            if p == .active {
                now = Date()
                model.onForeground()
            } else if p == .background {
                model.onBackground()
            }
        }
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { now = $0 }
    }

    // MARK: Accueil

    private var shown: [Departure] {
        guard let data = model.data else { return [] }
        // Départs déjà passés (liste d'avant une mise en veille) : retirés sans attendre le serveur
        let upcoming = data.departures.filter { d in
            guard let at = parseDate(d.estimatedTime ?? d.scheduledTime) else { return true }
            return at.timeIntervalSince(now) > -60
        }
        let f = model.operatorFilter
        return Array((f.isEmpty ? upcoming : upcoming.filter { f.contains(filterGroup($0.operator_)) }).prefix(DeparturesModel.limit))
    }

    private var home: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if !Api.shared.hasKey {
                    Text("Clé API absente : ajoutez le secret LINIGO_API_KEY au dépôt puis relancez le build.")
                        .font(T.small).foregroundStyle(C.cancel)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12).background(C.cancel.opacity(0.15))
                }
                if fixedId != nil {
                    HStack {
                        IconButton(symbol: "chevron.left", label: t("train.back")) { dismiss() }
                        Spacer()
                    }
                    .padding(.leading, 4)
                } else {
                    LogoHeader()
                }
                geoProblem
                stopPanel
                Spacer().frame(height: 14)
                departures
                let alerts = (model.detail?.alerts ?? []).filter { model.operatorFilter.isEmpty || model.operatorFilter.contains(filterGroup($0.operator_)) }
                if !alerts.isEmpty {
                    AlertsGroup(alerts: alerts).padding(.top, 12)
                }
                if model.stopId != nil { stopInfo }
                Attribution(lines: (model.data?.sources ?? []).map(\.attribution))
                Spacer().frame(height: 16)
            }
        }
        .scrollIndicators(.hidden)
        .refreshable { await model.refresh() }
        .onChange(of: shown.prefix(3).compactMap(\.train)) { _, refs in
            for tr in refs { CourseCache.prefetch(tr.ref, tr.serviceDate, model.stopId) }
            openFirstForDemo()
        }
    }

    /// Captures du CI : ouvre la première course (argument -demoOpenFirst YES)
    private func openFirstForDemo() {
        guard !demoDone, fixedId == nil, UserDefaults.standard.bool(forKey: "demoOpenFirst"),
              let tr = shown.first(where: { $0.train != nil })?.train else { return }
        demoDone = true
        Router.shared.push(.course(ref: tr.ref, date: tr.serviceDate, stop: model.stopId))
    }

    @ViewBuilder private var geoProblem: some View {
        let label: String? = {
            switch model.geo {
            case .denied: return t("search.geoDenied")
            case .unavailable: return t("search.geoUnavailable")
            default: return nil
            }
        }()
        if let label {
            HStack(spacing: 7) {
                Circle().fill(C.late).frame(width: 8, height: 8)
                Text(label).font(T.small).foregroundStyle(C.late).lineLimit(1)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .card()
            .padding(.bottom, 8)
        }
    }

    /// Panneau de l'arrêt, comme en gare : trait jaune, nom en grand, réseaux présents
    private var stopPanel: some View {
        let stop = model.data?.stop ?? model.detail?.stop
        let name = stop?.name ?? model.stopName
        let nets = FILTER_OPERATORS.filter { op in (stop?.operators ?? []).contains { filterGroup($0) == op } }
        let members = (stop?.members?.count ?? 0) - 1
        let fav = Store.shared.isFavorite(model.stopId)
        return YellowPanel {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 4) {
                    Text(name ?? t("app.home.choose"))
                        .font(lf(38, 700))
                        .kerning(-0.5)
                        .foregroundStyle(name != nil ? C.text : C.violet)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                        .id(name)
                        .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                    HStack(spacing: 0) {
                        IconButton(symbol: "location.fill", label: t("search.aroundMe"), tint: model.nearestByGps ? C.violet : C.text2) {
                            model.aroundMe()
                        }
                        if model.stopId != nil {
                            IconButton(
                                symbol: fav ? "star.fill" : "star",
                                label: t(fav ? "favorites.removeStop" : "favorites.addStop", ["name": name ?? ""]),
                                tint: fav ? C.yellow : C.text2
                            ) { model.toggleFavorite() }
                        }
                    }
                    .offset(x: 8, y: -4)
                }
                .animation(.easeOut(duration: 0.25), value: name)
                HStack(spacing: 6) {
                    if nets.count <= 1 { ForEach(nets, id: \.self) { OperatorMark(op: $0, small: true) } }
                    Text(members > 0 ? t("app.home.hubSummary", ["count": members]) : name == nil ? t("departures.changeStop") : "")
                        .font(T.small).foregroundStyle(C.text2).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "magnifyingglass").font(.system(size: 18)).foregroundStyle(C.text2)
                }
                .padding(.top, 10)
                if nets.count > 1 {
                    NetworkTabs(nets: nets, selected: model.operatorFilter) { model.setFilter($0) }
                }
            }
            .padding(.leading, 14).padding(.trailing, 12).padding(.top, 10).padding(.bottom, 12)
            .contentShape(Rectangle())
            .onTapGesture { picking = true }
            .accessibilityAction(named: t("departures.changeStop")) { picking = true }
        }
    }

    @ViewBuilder private var departures: some View {
        if model.stopId == nil {
            if model.geo == .searching {
                StateMessage(text: t("search.geoSearching"))
            } else {
                StateMessage(text: t("departures.pickStop"))
            }
        } else if model.error {
            Button { model.retry() } label: { StateMessage(text: t("departures.loadError"), color: C.cancel) }
                .buttonStyle(.plain)
        } else if model.data == nil {
            DepartureSkeleton().padding(.horizontal, 12)
        } else if shown.isEmpty {
            let f = model.operatorFilter
            StateMessage(text: f.isEmpty ? t("departures.empty")
                : t("app.home.noDepartureFor", ["operator": f.sorted().map(operatorName).joined(separator: " · ")]))
        } else {
            let list = shown
            ForEach(Array(list.enumerated()), id: \.offset) { i, d in
                Button {
                    if let tr = d.train {
                        CourseCache.prefetch(tr.ref, tr.serviceDate, model.stopId)
                        Router.shared.push(.course(ref: tr.ref, date: tr.serviceDate, stop: model.stopId))
                    }
                } label: {
                    DepartureRow(d: d, now: now, index: i)
                }
                .buttonStyle(.plain)
                .disabled(d.train == nil)
                .padding(.horizontal, 12)
            }
        }
    }

    /// Infos de l'arrêt, repliées : arrêts du pôle et lignes
    @ViewBuilder private var stopInfo: some View {
        VStack(spacing: 0) {
            Rectangle().fill(C.line).frame(height: 1).padding(.top, 8)
            Button { withAnimation(.easeOut(duration: 0.2)) { showInfo.toggle() } } label: {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle").foregroundStyle(C.text2)
                    Text(t("app.home.stopInfo")).font(lf(16, 600)).foregroundStyle(C.text)
                    Spacer()
                    Image(systemName: showInfo ? "chevron.up" : "chevron.down").font(.system(size: 14)).foregroundStyle(C.text2)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showInfo, let detail = model.detail {
                VStack(alignment: .leading, spacing: 8) {
                    let members = detail.stop.members ?? []
                    if members.count > 1 {
                        Text(t("departures.hubMembers") + " : " + members.map { t("departures.hubMember", ["name": $0.name, "meters": $0.meters]) }.joined(separator: ", "))
                            .font(T.small).foregroundStyle(C.text2)
                    }
                    let lines = detail.lines ?? []
                    if !lines.isEmpty {
                        Text(t("lines.title")).font(lf(16, 600)).foregroundStyle(C.text).padding(.top, 4)
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                            HStack(spacing: 10) {
                                ModeIcon(mode: l.mode, size: 18)
                                LineBadge(line: l.line, small: true)
                                Text(l.headsign).font(T.small).foregroundStyle(C.text).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Recherche d'un autre arrêt : autour de moi, favoris, récents.
struct StopPicker: View {
    @Bindable var model: DeparturesModel
    let close: () -> Void
    @FocusState private var focused: Bool
    private var store: Store { Store.shared }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    IconButton(symbol: "chevron.left", label: t("train.back")) { focused = false; close() }
                    LinigoField(
                        text: Binding(get: { model.query }, set: { model.setQuery($0) }),
                        placeholder: t("search.placeholder"),
                        focused: $focused,
                        trailing: model.query.isEmpty ? nil : AnyView(
                            IconButton(symbol: "xmark", label: t("map.close"), tint: C.text2, size: 16) { model.setQuery("") }
                        )
                    )
                }
                .padding(.leading, 4).padding(.trailing, 12).padding(.top, 8)

                if model.query.trimmingCharacters(in: .whitespaces).count >= 2 {
                    if model.suggestions.isEmpty && !model.searching {
                        StateMessage(text: t("search.noResult"))
                    }
                    ForEach(model.suggestions) { s in
                        Button { choose(s.id, s.name) } label: { SuggestionRow(stop: s) }.buttonStyle(.plain)
                    }
                } else {
                    PickerRow(symbol: "location.fill", label: t("search.aroundMe"), tint: C.violet) {
                        focused = false
                        model.aroundMe()
                        close()
                    }
                    let favs = store.favoriteStops
                    if !favs.isEmpty {
                        SectionTitle(text: t("favorites.stops"))
                        ForEach(favs, id: \.id) { f in
                            PickerRow(symbol: "star.fill", label: f.name, tint: C.yellow) { choose(f.id, f.name) }
                        }
                    }
                    let rec = store.recent.filter { r in !favs.contains { $0.id == r.id } }
                    if !rec.isEmpty {
                        SectionTitle(text: t("search.recent"))
                        ForEach(rec, id: \.id) { r in
                            PickerRow(symbol: "clock.arrow.circlepath", label: r.name, tint: C.text2) { choose(r.id, r.name) }
                        }
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { focused = true } }
    }

    private func choose(_ id: String, _ name: String) {
        focused = false
        model.pick(id, name)
        close()
    }
}

private struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text).font(lf(14, 600)).foregroundStyle(C.text2)
            .padding(.leading, 16).padding(.top, 18).padding(.bottom, 4)
    }
}

private struct PickerRow: View {
    let symbol: String
    let label: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(tint).frame(width: 24)
                Text(label).font(lf(17)).foregroundStyle(C.text).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct SuggestionRow: View {
    let stop: Stop

    var body: some View {
        HStack(spacing: 14) {
            ModeIcon(mode: (stop.operators ?? []).contains("sncb") ? Mode.train : Mode.bus, size: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(stop.name).font(lf(17)).foregroundStyle(C.text).lineLimit(1)
                if let city = stop.city, !city.isEmpty, city != stop.name {
                    Text(city).font(T.tiny).foregroundStyle(C.text2)
                }
            }
            Spacer(minLength: 0)
            Text(stop.id.hasPrefix("pole-") ? t("search.allNetworksTag") : (stop.operators ?? []).map(operatorName).joined(separator: " · "))
                .font(lf(13, 600)).foregroundStyle(C.text2).lineLimit(1)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 58)
        .contentShape(Rectangle())
    }
}
