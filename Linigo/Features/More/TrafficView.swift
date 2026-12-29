import SwiftUI

/// Info trafic : travaux, grèves et perturbations de tous les réseaux, filtrés par réseau.
struct TrafficView: View {
    @State private var alerts: [TrafficAlert]?
    @State private var failed = false
    @State private var network: String?
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                PageTitle(text: t("alerts.title"), intro: t("alerts.pageIntro"))
                if let alerts {
                    let nets = alerts.reduce(into: [String]()) { if !$0.contains($1.operator_) { $0.append($1.operator_) } }
                    if alerts.isEmpty {
                        StateMessage(text: t("alerts.emptyPage"))
                    } else if nets.count > 1 {
                        ScrollView(.horizontal) {
                            HStack(spacing: 8) {
                                FilterChip(label: t("search.allNetworksTag"), on: network == nil) { network = nil }
                                ForEach(nets, id: \.self) { op in
                                    FilterChip(label: operatorName(op), on: network == op) { network = op }
                                }
                            }
                            .padding(.horizontal, 12).padding(.vertical, 8)
                        }
                        .scrollIndicators(.hidden)
                    }
                    ForEach(alerts.filter { network == nil || $0.operator_ == network }) { a in
                        AlertsGroup(alerts: [a]).padding(.top, 6)
                        dates(a)
                    }
                } else {
                    StateMessage(text: failed ? t("departures.loadError") : t("departures.updating"), color: failed ? C.cancel : C.text2)
                }
                Spacer().frame(height: 24)
            }
        }
        .background(C.bg.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarRole(.editor)
        .task { if alerts == nil { await load() } }
        .refreshable { await load() }
        .onChange(of: NetworkStatus.shared.online) { _, ok in if ok && alerts == nil { Task { await load() } } }
    }

    private func load() async {
        do {
            alerts = try await Api.shared.alerts()
            failed = false
        } catch { failed = alerts == nil }
    }

    private func dates(_ a: TrafficAlert) -> some View {
        let parts = [
            parseDate(a.activeFrom).map { t("alerts.since", ["date": Self.format($0)]) },
            parseDate(a.activeUntil).map { t("alerts.until", ["date": Self.format($0)]) },
        ].compactMap { $0 }
        return HStack {
            Text(parts.joined(separator: " · ")).font(T.tiny).foregroundStyle(C.text2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let s = a.url, let url = URL(string: s) {
                Button { openURL(url) } label: {
                    Text(t("alerts.more")).font(lf(13, 600)).foregroundStyle(C.violet)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16).padding(.top, 2)
    }

    private static func format(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: appLang)
        f.timeZone = BRUSSELS
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: d)
    }
}
