import SwiftUI

/// Onglet Recherche : un seul champ pour un arrêt ou une gare, une ligne, un train, une adresse, comme la page
/// Rechercher du site. Champ vide : itinéraire, lignes et info trafic, trajets enregistrés, recherches récentes.
struct SearchView: View {
    @State private var model = SearchModel()
    @State private var demoDone = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                LogoHeader(settings: true)
                // Même panneau que l'accueil et les itinéraires : trait jaune, titre en grand, champ dessous
                YellowPanel {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(t("unifiedSearch.title"))
                            .font(lf(34, 700)).kerning(-0.5)
                            .foregroundStyle(C.text).lineLimit(1)
                            .accessibilityAddTraits(.isHeader)
                        LinigoField(
                            text: Binding(get: { model.query }, set: { model.setQuery($0) }),
                            placeholder: t("app.search.placeholder"),
                            // « Rechercher » du clavier : ouvre le premier résultat, comme Entrée sur le site
                            onSubmit: { if !model.loading, let r = first { go(r) } },
                            trailing: model.query.isEmpty ? nil : AnyView(
                                IconButton(symbol: "x", label: t("unifiedSearch.clear"), tint: C.text2, size: 16) { model.setQuery("") }
                                    .padding(.trailing, -8)
                            )
                        )
                    }
                    .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 14)
                }
                if model.searching { results } else { shortcuts }
                Spacer().frame(height: 24)
            }
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(C.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            model.onShown()
            // Captures du CI : -demoLine
            if !demoDone, let l = UserDefaults.standard.string(forKey: "demoLine") { model.setQuery(l) }
            demoDone = true
        }
        .onChange(of: phase) { _, p in if p == .active { model.onShown() } }
        .onChange(of: NetworkStatus.shared.online) { _, ok in if ok && model.failed { model.retry() } }
    }

    // MARK: Champ vide

    @ViewBuilder private var shortcuts: some View {
        VStack(spacing: 8) {
            Tile(icon: "arrowLeftRight", key: "journey") { Router.shared.push(.journeys) }
            HStack(spacing: 8) {
                Tile(icon: "route", key: "lines") { Router.shared.push(.lines(query: "")) }
                Tile(icon: "triangleAlert", key: "traffic") { Router.shared.push(.traffic) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12).padding(.top, 12)
        let trips = Store.shared.favoriteTrips
        if !trips.isEmpty {
            GroupTitle(text: t("journeys.savedTrips"))
            ForEach(trips, id: \.self) { trip in
                ResultRow(title: "\(trip.fromName) → \(trip.toName)", detail: nil) {
                    LucideIcon(name: "starFilled", size: 20, tint: C.yellowText)
                } action: {
                    Router.shared.pendingTrip = trip
                    Router.shared.push(.journeys)
                }
            }
        }
        let recent = Store.shared.searches
        if !recent.isEmpty {
            GroupTitle(text: t("unifiedSearch.recent"))
            ForEach(recent, id: \.self) { r in
                ResultRow(title: r.label, detail: r.detail) {
                    LucideIcon(name: "history", size: 20, tint: C.text2)
                } action: { go(r) }
            }
        }
    }

    // MARK: Résultats

    /// Regroupés : train, arrêts et gares, lignes (en tête pour un numéro de ligne exact), adresses
    @ViewBuilder private var results: some View {
        if let d = model.train {
            let r = RecentSearch(train: d)
            GroupTitle(text: t("app.search.train"))
            ResultRow(title: r.label, detail: r.detail) { LineBadge(line: d.train.line, small: true) } action: { go(r) }
        }
        if let found = model.results {
            let linesFirst = SearchRules.linesFirst(model.query, found.lines)
            if linesFirst { lineGroup(found.lines) }
            if !found.stops.isEmpty {
                GroupTitle(text: t("unifiedSearch.group.stops"))
                ForEach(Array(found.stops.enumerated()), id: \.offset) { _, st in
                    let r = RecentSearch(stop: st)
                    ResultRow(title: r.label, detail: r.detail) {
                        RoundIcon(name: (st.operators ?? []).contains("sncb") ? Lucide.mode(Mode.train) : "mapPin")
                    } action: { go(r) }
                }
            }
            if !linesFirst { lineGroup(found.lines) }
            if !found.addresses.isEmpty {
                GroupTitle(text: t("unifiedSearch.group.addresses"))
                ForEach(Array(found.addresses.enumerated()), id: \.offset) { _, a in
                    ResultRow(title: a.label, detail: [a.detail, t("unifiedSearch.goThere")].compactMap { $0 }.joined(separator: " — ")) {
                        RoundIcon(name: "navigation")
                    } action: { go(RecentSearch(address: a)) }
                }
            }
        }
        if model.count == 0 {
            if model.loading {
                StateMessage(text: t("unifiedSearch.loading"))
            } else if model.failed {
                StateMessage(text: t("unifiedSearch.error"), color: C.cancel)
            } else {
                StateMessage(text: t("unifiedSearch.none"))
            }
        }
    }

    @ViewBuilder private func lineGroup(_ lines: [LineSummary]) -> some View {
        if !lines.isEmpty {
            GroupTitle(text: t("unifiedSearch.group.lines"))
            ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                let r = RecentSearch(line: l)
                ResultRow(title: r.label, detail: r.detail) { LineBadge(line: l.info, small: true) } action: { go(r) }
            }
            // Un « 1 » existe dans une dizaine de réseaux : les autres sont dans la page Lignes
            if model.moreLines {
                let q = model.query.trimmingCharacters(in: .whitespaces)
                ResultRow(title: t("app.search.allLines", ["query": q]), detail: nil) {
                    LucideIcon(name: "arrowRight", size: 20, tint: C.violet)
                } action: {
                    hideKeyboard()
                    Router.shared.push(.lines(query: q))
                }
            }
        }
    }

    /// Premier résultat affiché
    private var first: RecentSearch? {
        if let d = model.train { return RecentSearch(train: d) }
        guard let r = model.results else { return nil }
        if let l = r.lines.first, SearchRules.linesFirst(model.query, r.lines) { return RecentSearch(line: l) }
        if let s = r.stops.first { return RecentSearch(stop: s) }
        if let l = r.lines.first { return RecentSearch(line: l) }
        return r.addresses.first.map { RecentSearch(address: $0) }
    }

    /// Page d'un résultat, qu'il vienne d'être trouvé ou qu'il soit dans les recherches récentes
    private func go(_ r: RecentSearch) {
        hideKeyboard()
        Store.shared.rememberSearch(r)
        switch r.type {
        case RecentSearch.stop: Router.shared.push(.stop(id: r.id, name: r.label))
        case RecentSearch.line: Router.shared.push(.line(slug: r.id))
        case RecentSearch.train: Router.shared.push(.course(ref: r.id, date: nil, stop: nil))
        // Adresse : itinéraire jusque-là
        default:
            Router.shared.pendingDestination = Place(id: r.id, name: r.label, detail: r.detail)
            Router.shared.push(.journeys)
        }
    }
}

extension RecentSearch {
    init(stop s: Stop) {
        let city = s.city.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty || $0 == s.name ? nil : $0 }
        let ops = (s.operators ?? []).map(operatorName).joined(separator: " · ")
        let detail = [city, ops.isEmpty ? nil : ops].compactMap { $0 }.joined(separator: " — ")
        self.init(type: Self.stop, id: s.id, label: s.name, detail: detail.isEmpty ? nil : detail)
    }

    init(line l: LineSummary) {
        self.init(type: Self.line, id: l.slug, label: "\(t("unifiedSearch.line", ["name": l.shortName])) · \(l.network)", detail: l.title)
    }

    init(train d: TrainDetailResponse) {
        self.init(type: Self.train, id: d.train.ref, label: "\(d.train.tripName ?? d.train.line.shortName) → \(d.train.headsign)",
                  detail: operatorName(d.train.operator_))
    }

    init(address a: Address) {
        self.init(type: Self.address, id: coords(a.lat, a.lon), label: a.label, detail: a.detail)
    }
}

private struct GroupTitle: View {
    let text: String
    var body: some View {
        Text(text).font(lf(14, 600)).foregroundStyle(C.text2)
            .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct RoundIcon: View {
    let name: String
    var body: some View {
        LucideIcon(name: name, size: 18, tint: C.text)
            .frame(width: 36, height: 36)
            .background(C.surface2, in: Circle())
    }
}

/// Une ligne de résultat ; les textes restent alignés, que la ligne commence par une icône ou un numéro
private struct ResultRow<Leading: View>: View {
    let title: String
    let detail: String?
    @ViewBuilder let leading: Leading
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                leading.frame(minWidth: 52, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(lf(17, 600)).foregroundStyle(C.text).lineLimit(1)
                    if let detail, !detail.isEmpty { Text(detail).font(T.tiny).foregroundStyle(C.text2).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Tuile sous le champ : ce qu'on peut faire d'autre, en clair (textes du site)
private struct Tile: View {
    let icon: String
    let key: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                LucideIcon(name: icon, size: 24, tint: C.violet)
                Text(t("unifiedSearch.tile.\(key).title")).font(lf(17, 700)).foregroundStyle(C.text)
                Text(t("unifiedSearch.tile.\(key).text")).font(T.small).foregroundStyle(C.text2)
                    .multilineTextAlignment(.leading)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .card(shape: shapeMd)
            .contentShape(shapeMd)
        }
        .buttonStyle(.plain)
    }
}
