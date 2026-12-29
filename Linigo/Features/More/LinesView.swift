import SwiftUI

/// Titre d'une page ouverte par-dessus un onglet, avec son trait jaune
struct PageTitle: View {
    let text: String
    var intro: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text).font(lf(28, 700)).foregroundStyle(C.text).accessibilityAddTraits(.isHeader)
            TitleBar()
            if let intro {
                Text(intro).font(T.small).foregroundStyle(C.text2).padding(.top, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 6)
    }
}

/// Filtre d'une liste (réseau) : violet quand il est choisi
struct FilterChip: View {
    let label: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label).font(lf(15, on ? 700 : 500)).foregroundStyle(C.text)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .card(on ? C.violet.opacity(0.16) : C.surface, border: on ? C.violet : C.line, shape: shapeSm)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Toutes les lignes de bus, tram et métro : celles de la région du voyageur en premier, recherche et réseau.
struct LinesView: View {
    @State private var query: String
    @State private var network: String?
    @State private var lines: [LineSummary]?
    @State private var failed = false
    @State private var here: LatLon?

    init(query: String) { _query = State(initialValue: query) }

    private var shown: [LineSummary] {
        guard let lines else { return [] }
        guard query.trimmingCharacters(in: .whitespaces).isEmpty else {
            return SearchRules.matchLines(lines, query, networks: network.map { [$0] } ?? [], here: here)
        }
        let list = lines.filter { network == nil || $0.operator_ == network }
        let regions = Proximity.regions(here)
        guard !regions.isEmpty else { return Array(list.prefix(300)) }
        return list.enumerated().map { ($0.offset, Proximity.of($0.element, regions), $0.element) }
            .sorted { ($0.1, $0.0) < ($1.1, $1.0) }
            .prefix(300).map { $0.2 }
    }

    var body: some View {
        let list = shown
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                PageTitle(text: t("seoLine.indexTitle"), intro: t("seoLine.indexIntro"))
                LinigoField(text: $query, placeholder: t("line.searchPlaceholder"))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        FilterChip(label: t("line.allNetworks"), on: network == nil) { network = nil }
                        ForEach(["tec", "stib", "delijn"], id: \.self) { op in
                            FilterChip(label: operatorName(op), on: network == op) { network = op }
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                }
                .scrollIndicators(.hidden)
                if lines == nil {
                    StateMessage(text: failed ? t("line.unavailable") : t("departures.updating"), color: failed ? C.cancel : C.text2)
                } else {
                    if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text(t("line.results", ["count": list.count])).font(T.tiny).foregroundStyle(C.text2)
                            .padding(.horizontal, 16).padding(.vertical, 4)
                    }
                    ForEach(Array(list.enumerated()), id: \.offset) { _, l in row(l) }
                }
                Spacer().frame(height: 24)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .background(C.bg.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarRole(.editor)
        .task { await load() }
        .onChange(of: NetworkStatus.shared.online) { _, ok in if ok && lines == nil { Task { await load() } } }
    }

    private func load() async {
        if here == nil { Task { here = await hereIfAllowed() } }
        guard lines == nil else { return }
        lines = await LineCatalogue.load()
        failed = lines == nil
    }

    private func row(_ l: LineSummary) -> some View {
        Button { Router.shared.push(.line(slug: l.slug)) } label: {
            HStack(spacing: 12) {
                LineBadge(line: l.info, small: true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(l.title).font(lf(16, 600)).foregroundStyle(C.text).lineLimit(1)
                    Text("\(t("seoLine.mode.\(l.mode ?? Mode.bus)")) · \(l.network)").font(T.tiny).foregroundStyle(C.text2).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Rectangle().fill(C.line).frame(height: 1) }
    }
}
