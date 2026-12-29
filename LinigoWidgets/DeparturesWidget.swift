import SwiftUI
import WidgetKit
import AppIntents

// MARK: Choix de l'arrêt (réglage du widget, recherche dans l'API)

struct StopEntity: AppEntity {
    let id: String
    let name: String

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Arrêt"
    static var defaultQuery = StopQuery()
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    /// L'identifiant garde le nom : le widget n'a pas à le redemander à l'API
    init(id: String, name: String) {
        self.id = "\(id)\u{1F}\(name)"
        self.name = name
    }

    init(raw: String) {
        id = raw
        name = raw.components(separatedBy: "\u{1F}").dropFirst().first ?? raw
    }

    var stopId: String { id.components(separatedBy: "\u{1F}").first ?? id }
}

struct StopQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [StopEntity] { identifiers.map { StopEntity(raw: $0) } }

    func entities(matching string: String) async throws -> [StopEntity] {
        guard string.trimmingCharacters(in: .whitespaces).count >= 2 else { return [] }
        return try await WidgetApi.search(string).map { s in
            StopEntity(id: s.id, name: s.city.map { "\(s.name) (\($0))" } ?? s.name)
        }
    }

    func suggestedEntities() async throws -> [StopEntity] { [] }
}

struct SelectStopIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Arrêt"
    static var description = IntentDescription("Arrêt affiché ; vide : l’arrêt le plus proche.")

    @Parameter(title: "Arrêt")
    var stop: StopEntity?
}

// MARK: Données

struct DeparturesEntry: TimelineEntry {
    let date: Date
    let stopId: String?
    let stopName: String
    let departures: [WidgetApi.Departure]
    /// nil : tout va bien ; sinon le message à afficher
    let message: String?
}

struct DeparturesProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DeparturesEntry {
        DeparturesEntry(date: Date(), stopId: nil, stopName: "Namur", departures: [], message: nil)
    }

    func snapshot(for configuration: SelectStopIntent, in context: Context) async -> DeparturesEntry {
        context.isPreview ? placeholder(in: context) : await load(configuration, Date())
    }

    func timeline(for configuration: SelectStopIntent, in context: Context) async -> Timeline<DeparturesEntry> {
        let now = Date()
        let first = await load(configuration, now)
        // Une entrée par minute pendant 10 min (minutes recalculées sans réseau), puis relecture
        let entries = (0..<10).map { i in
            DeparturesEntry(date: now.addingTimeInterval(Double(i) * 60), stopId: first.stopId, stopName: first.stopName,
                            departures: first.departures, message: first.message)
        }
        return Timeline(entries: entries, policy: .atEnd)
    }

    private func load(_ c: SelectStopIntent, _ now: Date) async -> DeparturesEntry {
        var id = c.stop?.stopId
        var name = c.stop?.name ?? WidgetText.t("nearby")
        if id == nil {
            guard let here = await WidgetLocation().current(), let s = try? await WidgetApi.nearest(here) else {
                return DeparturesEntry(date: now, stopId: nil, stopName: name, departures: [], message: WidgetText.t("noLocation"))
            }
            id = s.id
            name = s.name
        }
        guard let stopId = id, let r = try? await WidgetApi.departures(stopId, limit: 10) else {
            return DeparturesEntry(date: now, stopId: id, stopName: name, departures: [], message: WidgetText.t("error"))
        }
        return DeparturesEntry(date: now, stopId: stopId, stopName: c.stop == nil ? r.stop.name : name, departures: r.departures,
                               message: r.departures.isEmpty ? WidgetText.t("none") : nil)
    }
}

// MARK: Affichage

private enum WC {
    static func dyn(_ dark: UInt32, _ light: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .light ? rgb(light) : rgb(dark) })
    }
    static func rgb(_ v: UInt32) -> UIColor {
        UIColor(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
    static let bg = dyn(0x0E1013, 0xF5F7F9)
    static let text = dyn(0xF4F5F7, 0x18212B)
    static let text2 = dyn(0xAEB8C4, 0x546170)
    static let violet = dyn(0xB6A6FF, 0x654CC4)
    static let yellow = Color(red: 0.988, green: 0.863, blue: 0.208)
    static let late = dyn(0xFFB27A, 0xA63F08)
    static let cancel = dyn(0xFF8F8F, 0xB42318)

    static func hex(_ s: String?, _ fallback: Color) -> Color {
        let h = (s ?? "").replacingOccurrences(of: "#", with: "")
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return fallback }
        return Color(uiColor: rgb(v))
    }
}

private let iso: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f
}()

private func date(_ s: String?) -> Date? {
    guard let s else { return nil }
    if let d = iso.date(from: s) { return d }
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.date(from: s)
}

private let hhmm: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm"
    f.timeZone = TimeZone(identifier: "Europe/Brussels")
    return f
}()

struct DeparturesWidgetView: View {
    let entry: DeparturesEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let count = family == .systemSmall ? 3 : family == .systemLarge ? 8 : 3
        // Départs pas encore passés à l'heure de l'entrée
        let list = entry.departures.filter { d in
            (date(d.estimatedTime ?? d.scheduledTime) ?? .distantFuture) > entry.date.addingTimeInterval(-30)
        }
        VStack(alignment: .leading, spacing: family == .systemSmall ? 6 : 7) {
            HStack(spacing: 6) {
                Rectangle().fill(WC.yellow).frame(width: 3, height: 16)
                Text(entry.stopName).font(.system(size: family == .systemSmall ? 14 : 15, weight: .bold))
                    .foregroundStyle(WC.text).lineLimit(1)
                Spacer(minLength: 0)
            }
            if let m = entry.message, list.isEmpty {
                Spacer(minLength: 0)
                Text(m).font(.system(size: 13)).foregroundStyle(WC.text2).lineLimit(3)
                Spacer(minLength: 0)
            } else {
                ForEach(Array(list.prefix(count).enumerated()), id: \.offset) { _, d in
                    row(d)
                }
                Spacer(minLength: 0)
            }
        }
        .containerBackground(for: .widget) { WC.bg }
        .widgetURL(url)
    }

    private var url: URL? {
        guard let id = entry.stopId else { return URL(string: "linigo://") }
        var c = URLComponents()
        c.scheme = "linigo"
        c.host = "stop"
        c.queryItems = [URLQueryItem(name: "id", value: id), URLQueryItem(name: "name", value: entry.stopName)]
        return c.url
    }

    @ViewBuilder private func row(_ d: WidgetApi.Departure) -> some View {
        let cancelled = d.status == "cancelled"
        let when = date(d.estimatedTime ?? d.scheduledTime) ?? entry.date
        let sched = date(d.scheduledTime) ?? when
        let late = !cancelled && when.timeIntervalSince(sched) >= 60
        let minutes = Int(when.timeIntervalSince(entry.date) / 60)
        HStack(spacing: 8) {
            Text(d.line.shortName)
                .font(.system(size: 13, weight: .bold)).monospacedDigit()
                .foregroundStyle(WC.hex(d.line.textColor, WC.text))
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(minWidth: 34, minHeight: 22)
                .padding(.horizontal, 3)
                .background(WC.hex(d.line.color, WC.violet), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            if family != .systemSmall {
                Text(d.headsign).font(.system(size: 13, weight: .medium)).foregroundStyle(WC.text).lineLimit(1)
            }
            Spacer(minLength: 2)
            Group {
                if cancelled {
                    Text(WidgetText.t("cancelled")).foregroundStyle(WC.cancel)
                } else if minutes <= 0 {
                    Text(WidgetText.t("now")).foregroundStyle(WC.violet)
                } else if minutes < 60 {
                    Text("\(minutes) min").foregroundStyle(late ? WC.late : WC.violet)
                } else {
                    Text(hhmm.string(from: when)).foregroundStyle(late ? WC.late : WC.violet)
                }
            }
            .font(.system(size: 14, weight: .bold)).monospacedDigit()
            .lineLimit(1)
        }
    }
}

struct DeparturesWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "linigo.departures", intent: SelectStopIntent.self, provider: DeparturesProvider()) { entry in
            DeparturesWidgetView(entry: entry)
        }
        .configurationDisplayName(WidgetText.t("name"))
        .description(WidgetText.t("desc"))
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
