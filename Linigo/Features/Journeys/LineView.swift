import SwiftUI

/// Page d'une ligne (depuis la recherche par ligne) : nom lisible, choix du sens, service du jour (premier et
/// dernier départ, fréquence), bus qui continuent sous une autre ligne, variantes, puis le parcours groupé par
/// commune avec le temps depuis le départ. Un arrêt ouvre ses départs.
struct LineView: View {
    let slug: String
    @State private var detail: LineDetailResponse?
    @State private var failed = false
    @State private var direction = 0

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let d = detail {
                    header(d)
                    let dirs = d.directions ?? d.line.directions ?? []
                    if dirs.count > 1 {
                        Segmented(options: dirs.map { t("line.towards", ["to": $0.to ?? $0.headsign]) }, selected: min(direction, dirs.count - 1)) { direction = $0 }
                            .padding(.horizontal, 12).padding(.vertical, 8)
                    }
                    if let dir = dirs[safe: min(direction, max(0, dirs.count - 1))] {
                        if d.runs != false, dir.firstDeparture != nil || dir.frequency != nil { TodayCard(dir: dir) }
                        if !(dir.comesFrom ?? []).isEmpty || !(dir.continuesAs ?? []).isEmpty { LinksCard(dir: dir) }
                        if (dir.variants ?? []).count > 1 { VariantsCard(variants: dir.variants ?? []) }
                        RouteList(dir: dir, color: Color(api: d.line.color, fallback: C.violet))
                    }
                } else if failed {
                    StateMessage(text: t("departures.loadError"), color: C.cancel)
                } else {
                    DepartureSkeleton().padding(.horizontal, 12)
                }
            }
            .padding(.bottom, 24)
        }
        .background(C.bg.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarRole(.editor)
        .task {
            if detail != nil { return }
            do { detail = try await Api.shared.line(slug) } catch { failed = true }
        }
    }

    @ViewBuilder private func header(_ d: LineDetailResponse) -> some View {
        HStack(alignment: .center, spacing: 12) {
            LineBadge(line: d.line.info)
            VStack(alignment: .leading, spacing: 2) {
                Text(d.line.title).font(lf(22, 700)).foregroundStyle(C.text).lineLimit(3)
                    .accessibilityAddTraits(.isHeader)
                Text(t("line.kind", ["mode": t("seoLine.mode.\(d.line.mode ?? "bus")"), "operator": d.line.network]))
                    .font(lf(14)).foregroundStyle(C.text2)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 8)
        if d.runs == false {
            LineCard {
                Text(t("line.noService")).font(lf(16, 700)).foregroundStyle(C.text)
                Text(d.nextServiceDate.map { t("line.nextService", ["date": serviceDay($0)]) } ?? t("line.noServiceWeek"))
                    .font(lf(14)).foregroundStyle(C.text2)
            }
        }
    }
}

/// AAAAMMJJ → « jeudi 11 décembre »
private func serviceDay(_ yyyymmdd: Int) -> String {
    var c = DateComponents()
    c.year = yyyymmdd / 10000; c.month = yyyymmdd / 100 % 100; c.day = yyyymmdd % 100; c.hour = 12
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Europe/Brussels") ?? .current
    guard let date = cal.date(from: c) else { return String(yyyymmdd) }
    let f = DateFormatter()
    f.locale = Locale(identifier: appLang)
    f.timeZone = cal.timeZone
    f.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
    return f.string(from: date)
}

private struct LineCard<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 4) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(C.surface)
            .overlay(Rectangle().strokeBorder(C.line, lineWidth: 1))
            .padding(.horizontal, 12).padding(.vertical, 6)
    }
}

private struct TodayCard: View {
    let dir: LineDirection

    var body: some View {
        LineCard {
            Text(t("line.today")).font(lf(20, 700)).foregroundStyle(C.text).accessibilityAddTraits(.isHeader)
            Text(t("line.tripsToday", ["count": dir.tripsToday ?? 0])).font(lf(14)).foregroundStyle(C.text2)
            HStack(alignment: .top, spacing: 12) {
                departure("line.first", dir.firstDeparture)
                departure("line.last", dir.lastDeparture)
            }
            .padding(.top, 8)
            if let f = dir.frequency {
                Text(t("line.frequencyAt", ["stop": f.stopName])).font(lf(16, 600)).foregroundStyle(C.text).padding(.top, 12)
                ForEach(f.periods, id: \.key) { p in
                    Divider().overlay(C.line)
                    HStack {
                        Text(t("line.period.\(p.key)")).font(lf(14)).foregroundStyle(C.text2)
                        Spacer()
                        Text(label(p)).font(lf(14, p.departures > 0 ? 600 : 400)).foregroundStyle(p.departures > 0 ? C.text : C.text2)
                    }
                    .padding(.vertical, 6)
                }
            }
        }
    }

    private func label(_ p: LinePeriod) -> String {
        if p.departures == 0 { return t("line.none") }
        if let h = p.headwayMinutes, h <= 60, p.departures >= 3 { return t("line.every", ["minutes": h]) }
        return t("line.passages", ["count": p.departures])
    }

    @ViewBuilder private func departure(_ key: String, _ d: LineDeparture?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let d {
                Text(t(key)).font(lf(13)).foregroundStyle(C.text2)
                Text(formatTime(d.time)).font(lf(28, 700)).monospacedDigit().foregroundStyle(C.text)
                Text(t("line.fromStop", ["stop": d.stopName])).font(lf(13)).foregroundStyle(C.text2).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct LinksCard: View {
    let dir: LineDirection

    var body: some View {
        let rows: [(LineLink, String, String)] =
            (dir.comesFrom ?? []).map { ($0, t("line.comesFrom", ["stop": $0.stopName, "count": $0.trips]), t("line.comesFromStart", ["from": $0.headsign])) }
            + (dir.continuesAs ?? []).map { ($0, t("line.continues", ["stop": $0.stopName, "count": $0.trips]), t("line.continuesTo", ["to": $0.headsign])) }
        LineCard {
            Text(t("line.continuesAs")).font(lf(20, 700)).foregroundStyle(C.text).accessibilityAddTraits(.isHeader)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                Divider().overlay(C.line).padding(.top, 6)
                Button {
                    if let slug = row.0.slug { Router.shared.push(.line(slug: slug)) }
                } label: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.1).font(lf(14)).foregroundStyle(C.text).multilineTextAlignment(.leading)
                            HStack(spacing: 8) {
                                LineBadge(line: row.0.line, small: true)
                                Text(row.2).font(lf(14)).foregroundStyle(C.text2).lineLimit(2)
                            }
                        }
                        Spacer(minLength: 0)
                        if row.0.slug != nil { LucideIcon(name: "chevronRight", size: 16, tint: C.text2) }
                    }
                    .padding(.top, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(row.0.slug == nil)
            }
        }
    }
}

private struct VariantsCard: View {
    let variants: [LineVariant]

    var body: some View {
        LineCard {
            Text(t("line.variants")).font(lf(16, 700)).foregroundStyle(C.text)
            ForEach(Array(variants.enumerated()), id: \.offset) { _, v in
                HStack(alignment: .top) {
                    Text(t("line.variant", ["from": v.from, "to": v.to])).font(lf(14)).foregroundStyle(C.text)
                    Spacer()
                    Text(t("line.variantTrips", ["count": v.trips])).font(lf(14)).monospacedDigit().foregroundStyle(C.text2)
                }
                .padding(.top, 6)
            }
        }
    }
}

/// Parcours : arrêts groupés par commune, trait de la couleur de la ligne
private struct RouteList: View {
    let dir: LineDirection
    let color: Color

    var body: some View {
        let stops = dir.stops ?? []
        let maxTrips = stops.map { $0.tripsToday ?? 0 }.max() ?? 0
        let last = stops.last?.minutes ?? 0
        VStack(alignment: .leading, spacing: 2) {
            if let from = dir.from, let to = dir.to {
                Text("\(from) → \(to)").font(lf(20, 700)).foregroundStyle(C.text).accessibilityAddTraits(.isHeader)
            }
            Text(t("line.stopsCount", ["count": stops.count]) + (last > 0 ? " · " + t("line.duration", ["minutes": last]) : ""))
                .font(lf(14)).foregroundStyle(C.text2)
            Text(t("line.liveHint")).font(lf(13)).foregroundStyle(C.text2)
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 4)

        ForEach(Array(stops.enumerated()), id: \.offset) { i, s in
            let newCity = s.city != nil && (i == 0 || stops[i - 1].city != s.city)
            if newCity {
                HStack(spacing: 8) {
                    Track(color: color, top: i > 0, bottom: true, dot: false)
                    Text(s.city ?? "").font(lf(12, 700)).tracking(1).foregroundStyle(C.text2)
                        .padding(.top, 10).padding(.bottom, 2)
                    Spacer(minLength: 0)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
            }
            StopRow(stop: s, color: color, first: i == 0, last: i == stops.count - 1, maxTrips: maxTrips)
        }
    }
}

private struct Track: View {
    let color: Color
    let top: Bool
    let bottom: Bool
    var dot = true
    var big = false
    var faded = false

    var body: some View {
        GeometryReader { g in
            let x = g.size.width / 2, y = g.size.height / 2
            let line = faded ? color.opacity(0.35) : color
            Path { p in
                if top { p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: dot ? y : g.size.height)) }
                if bottom { p.move(to: CGPoint(x: x, y: dot ? y : 0)); p.addLine(to: CGPoint(x: x, y: g.size.height)) }
            }
            .stroke(line, lineWidth: 4)
            if dot {
                let r: CGFloat = big ? 8 : 6
                Circle().fill(C.bg).frame(width: r * 2, height: r * 2).position(x: x, y: y)
                Circle().strokeBorder(color, lineWidth: 3).frame(width: r * 2, height: r * 2).position(x: x, y: y)
            }
        }
        .frame(width: 32)
    }
}

private struct StopRow: View {
    let stop: LineStop
    let color: Color
    let first: Bool
    let last: Bool
    let maxTrips: Int

    var body: some View {
        let trips = stop.tripsToday ?? 0
        // « Certaines courses » seulement pour un arrêt desservi par la moitié des courses ou moins
        let partial = maxTrips > 0 && trips > 0 && trips * 2 <= maxTrips
        let skipped = maxTrips > 0 && trips == 0
        Button { Router.shared.push(.stop(id: stop.id, name: stop.name)) } label: {
            HStack(spacing: 8) {
                Track(color: color, top: !first, bottom: !last, big: first || last, faded: skipped)
                VStack(alignment: .leading, spacing: 1) {
                    Text((stop.shortName ?? "").isEmpty ? stop.name : stop.shortName ?? stop.name)
                        .font(lf(17, first || last ? 700 : 400))
                        .foregroundStyle(skipped ? C.text2 : C.text).lineLimit(2)
                    if partial || skipped {
                        Text(t(skipped ? "line.notToday" : "line.someTrips")).font(lf(13)).foregroundStyle(C.text2)
                    }
                }
                .padding(.vertical, 6)
                Spacer(minLength: 0)
                if !first, let m = stop.minutes, m > 0 {
                    Text(t("line.minutes", ["minutes": m])).font(lf(14)).monospacedDigit().foregroundStyle(C.text2)
                }
            }
            .frame(minHeight: 48)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
