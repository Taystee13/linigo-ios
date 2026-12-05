import SwiftUI

/// Page d'une ligne (depuis la recherche par ligne) : ses directions et leurs arrêts ; un arrêt ouvre ses départs.
struct LineView: View {
    let slug: String
    @State private var detail: LineDetailResponse?
    @State private var failed = false
    @State private var direction = 0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    IconButton(symbol: "chevron.left", label: t("train.back")) { dismiss() }
                        .padding(.trailing, -12)
                    if let l = detail?.line {
                        LineBadge(line: l.info)
                        Text(l.longName?.ifEmpty(l.operatorName ?? "") ?? (l.operatorName ?? ""))
                            .font(lf(20, 700)).foregroundStyle(C.text).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 4).padding(.trailing, 12).padding(.top, 8).padding(.bottom, 8)

                if let d = detail {
                    let dirs = d.directions ?? d.line.directions ?? []
                    if dirs.count > 1 {
                        Segmented(options: dirs.map { "→ " + $0.headsign }, selected: min(direction, dirs.count - 1)) { direction = $0 }
                            .padding(.horizontal, 12).padding(.bottom, 8)
                    }
                    if let dir = dirs[safe: min(direction, max(0, dirs.count - 1))] {
                        let stops = dir.stops ?? []
                        ForEach(Array(stops.enumerated()), id: \.offset) { i, s in
                            Button { Router.shared.push(.stop(id: s.id, name: s.name)) } label: {
                                HStack(spacing: 12) {
                                    ZStack {
                                        Rectangle().fill(Color(api: d.line.color, fallback: C.violet))
                                            .frame(width: 4)
                                            .padding(.top, i == 0 ? 26 : 0)
                                            .padding(.bottom, i == stops.count - 1 ? 26 : 0)
                                        Circle().strokeBorder(Color(api: d.line.color, fallback: C.violet), lineWidth: 3)
                                            .background(Circle().fill(C.bg)).frame(width: 14, height: 14)
                                    }
                                    .frame(width: 20)
                                    Text(s.name).font(lf(17, 500)).foregroundStyle(C.text).lineLimit(1)
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right").font(.system(size: 13)).foregroundStyle(C.text2)
                                }
                                .padding(.horizontal, 20)
                                .frame(height: 52)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else if failed {
                    StateMessage(text: t("departures.loadError"), color: C.cancel)
                } else {
                    DepartureSkeleton().padding(.horizontal, 12)
                }
            }
        }
        .background(C.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task {
            if detail != nil { return }
            do { detail = try await Api.shared.line(slug) } catch { failed = true }
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
