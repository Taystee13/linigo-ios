import Foundation

/*
 * Contrat de l'API linigo v1 (packages/shared du site, Models.kt de l'app Android).
 * Les valeurs énumérées restent des chaînes : une nouvelle valeur côté API ne casse pas l'app.
 * Tout champ facultatif côté API est optionnel ici.
 */

enum Mode {
    static let bus = "bus", tram = "tram", metro = "metro", train = "train"
}

enum Status {
    static let scheduled = "scheduled", onTime = "on_time", delayed = "delayed", early = "early", cancelled = "cancelled"
}

struct LineInfo: Codable, Hashable {
    let shortName: String
    let color: String
    let textColor: String
}

struct HubMember: Codable, Hashable {
    let id: String
    let name: String
    let operator_: String
    let meters: Int
    enum CodingKeys: String, CodingKey { case id, name, operator_ = "operator", meters }
}

struct Stop: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let city: String?
    let lat: Double
    let lon: Double
    let operators: [String]?
    let members: [HubMember]?
}

struct TrainRef: Codable, Hashable {
    let ref: String
    let serviceDate: Int
}

struct Occupancy: Codable, Hashable {
    let level: String
    let source: String
}

struct Departure: Codable, Hashable, Identifiable {
    let id: String
    let operator_: String
    let mode: String
    let line: LineInfo
    let headsign: String
    let tripName: String?
    let scheduledTime: String
    let estimatedTime: String?
    let delaySeconds: Int?
    let status: String?
    let platform: String?
    let platformChanged: Bool?
    let train: TrainRef?
    let boardingStop: String?

    enum CodingKeys: String, CodingKey {
        case id, operator_ = "operator", mode, line, headsign, tripName, scheduledTime, estimatedTime, delaySeconds, status
        case platform, platformChanged, train, boardingStop
    }

    var st: String { status ?? Status.scheduled }
}

struct TrafficAlert: Codable, Hashable, Identifiable {
    let id: String
    let operator_: String
    let severity: String
    let title: String
    let description: String
    let url: String?
    enum CodingKeys: String, CodingKey { case id, operator_ = "operator", severity, title, description, url }
}

struct DataSource: Codable, Hashable {
    let operator_: String
    let attribution: String
    enum CodingKeys: String, CodingKey { case operator_ = "operator", attribution }
}

struct DeparturesResponse: Codable {
    let stop: Stop
    let generatedAt: String
    let sources: [DataSource]?
    let nextRefreshAt: String?
    let departures: [Departure]
}

struct StopLine: Codable, Hashable {
    let operator_: String
    let mode: String
    let line: LineInfo
    let headsign: String
    enum CodingKeys: String, CodingKey { case operator_ = "operator", mode, line, headsign }
}

struct StopDetailResponse: Codable {
    let stop: Stop
    let lines: [StopLine]?
    let alerts: [TrafficAlert]?
}

struct StopsResponse: Codable { let stops: [Stop] }

struct TrainStop: Codable, Hashable {
    let stopId: String
    let name: String
    let lat: Double?
    let lon: Double?
    let scheduledArrival: String?
    let scheduledDeparture: String?
    let estimatedArrival: String?
    let estimatedDeparture: String?
    let delaySeconds: Int?
    let platform: String?
    let platformChanged: Bool?
    let skipped: Bool?
    let noBoarding: Bool?
    let noAlighting: Bool?
    let passed: Bool?
    let selected: Bool?

    var isSkipped: Bool { skipped == true }
    var isPassed: Bool { passed == true }
    var isSelected: Bool { selected == true }
}

/// Course enchaînée par le même véhicule (le E82 qui continue en 827).
struct LinkedTrip: Codable, Hashable {
    let train: TrainRef
    let line: LineInfo
    let headsign: String?
    let stopName: String?
    let time: String
}

struct TrainInfo: Codable, Hashable {
    let ref: String
    let serviceDate: Int
    let operator_: String
    let mode: String
    let line: LineInfo
    let headsign: String
    let tripName: String?
    enum CodingKeys: String, CodingKey { case ref, serviceDate, operator_ = "operator", mode, line, headsign, tripName }
}

struct TrainPunctuality: Codable, Hashable {
    let days: Int
    let onTimeRate: Double
    let averageDelayMinutes: Double?
}

struct TrainDetailResponse: Codable {
    let train: TrainInfo
    let progress: String
    let originName: String
    let nextStopName: String?
    let stops: [TrainStop]
    let alerts: [TrafficAlert]?
    let punctuality: TrainPunctuality?
    let nextRefreshAt: String?
    let continuesAs: LinkedTrip?
    let continuedFrom: LinkedTrip?
    let generatedAt: String
    let sources: [DataSource]?
}

/// Course de la même ligne, dans le même sens, au même arrêt (/v1/trains/{ref}/siblings).
struct TripSibling: Codable, Hashable {
    let train: TrainRef
    let headsign: String?
    let scheduledTime: String
    let estimatedTime: String?
    let status: String?
    var current: Bool?
}

struct TripSiblingsResponse: Codable {
    let stopId: String
    let trips: [TripSibling]
}

struct Address: Codable, Hashable {
    let label: String
    let detail: String?
    let lat: Double
    let lon: Double
}

struct GeocodeResponse: Codable { let addresses: [Address] }

struct LineDirection: Codable, Hashable {
    let headsign: String
    let trips: Int?
    let stops: [LineStop]?
}

struct LineStop: Codable, Hashable {
    let id: String
    let name: String
}

struct LineSummary: Codable, Hashable, Identifiable {
    let slug: String
    let operator_: String
    let operatorName: String?
    let region: String?
    let shortName: String
    let longName: String?
    let mode: String?
    let color: String
    let textColor: String
    let trips: Int?
    let directions: [LineDirection]?

    var id: String { slug }
    var info: LineInfo { LineInfo(shortName: shortName, color: color, textColor: textColor) }

    enum CodingKeys: String, CodingKey {
        case slug, operator_ = "operator", operatorName, region, shortName, longName, mode, color, textColor, trips, directions
    }
}

struct LinesResponse: Codable { let lines: [LineSummary] }

struct LineDetailResponse: Codable {
    let line: LineSummary
    let directions: [LineDirection]?
}

struct ApiErrorBody: Codable {
    struct Detail: Codable { let code: String; let message: String }
    let error: Detail
}

/* ── Itinéraires ─────────────────────────────────────────────────────────── */

struct JourneyPlace: Codable, Hashable {
    let stopId: String?
    let name: String
    let lat: Double
    let lon: Double
}

struct JourneyCall: Codable, Hashable {
    let place: JourneyPlace
    let scheduledTime: String
    let estimatedTime: String?
    let platform: String?

    var time: String { estimatedTime ?? scheduledTime }
}

struct ConnectionFallback: Codable, Hashable {
    let line: LineInfo
    let headsign: String
    let departureTime: String
    let arrivalTime: String
}

struct JourneyConnection: Codable, Hashable {
    let status: String
    let marginSeconds: Int?
    let realtime: Bool?
    let fallback: ConnectionFallback?
}

struct JourneyRideLeg: Codable, Hashable {
    let operator_: String
    let mode: String
    let line: LineInfo
    let headsign: String
    let tripName: String?
    let train: TrainRef?
    let from: JourneyCall
    let to: JourneyCall
    let intermediate: [JourneyCall]?
    let cancelled: Bool?
    let connection: JourneyConnection?
    /// Même véhicule que l'étape précédente (il change de numéro) : on reste à bord
    let staySeated: Bool?

    enum CodingKeys: String, CodingKey {
        case operator_ = "operator", mode, line, headsign, tripName, train, from, to, intermediate, cancelled, connection, staySeated
    }
}

struct JourneyWalkLeg: Codable, Hashable {
    let from: JourneyPlace
    let to: JourneyPlace
    let departureTime: String
    let arrivalTime: String
    let distanceMeters: Int?
}

/// Étape d'un trajet, discriminée par le champ « kind » (« ride » ou « walk »).
enum JourneyLeg: Decodable, Hashable {
    case ride(JourneyRideLeg)
    case walk(JourneyWalkLeg)

    private enum K: String, CodingKey { case kind }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        let kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "ride"
        if kind == "walk" {
            self = .walk(try JourneyWalkLeg(from: decoder))
        } else {
            self = .ride(try JourneyRideLeg(from: decoder))
        }
    }

    var ride: JourneyRideLeg? {
        if case .ride(let r) = self { return r }
        return nil
    }
}

struct Journey: Decodable, Hashable, Identifiable {
    let id: String
    let departureTime: String
    let arrivalTime: String
    let durationMinutes: Int
    let transfers: Int
    let legs: [JourneyLeg]

    var rides: [JourneyRideLeg] { legs.compactMap { $0.ride } }
}

struct JourneysResponse: Decodable {
    let from: JourneyPlace
    let to: JourneyPlace
    var journeys: [Journey]
    var nextDepartureAfter: String?
    let arriveBefore: String?
    let earlierArriveBefore: String?
    let sources: [DataSource]?
}

/* ── Opérateurs ──────────────────────────────────────────────────────────── */

struct Operator {
    let id: String
    let name: String
    let color: UInt32
    let textColor: UInt32
}

/// Couleurs officielles des opérateurs (réservées à l'information transport).
let OPERATORS: [String: Operator] = Dictionary(uniqueKeysWithValues: [
    Operator(id: "tec", name: "LETEC", color: 0xFFCD00, textColor: 0x111111),
    Operator(id: "sncb", name: "SNCB", color: 0x006AB3, textColor: 0xFFFFFF),
    Operator(id: "stib", name: "STIB", color: 0xEF3E42, textColor: 0xFFFFFF),
    Operator(id: "delijn", name: "De Lijn", color: 0xFFDD00, textColor: 0x111111),
    Operator(id: "eurostar", name: "Eurostar", color: 0x7D0552, textColor: 0xFFFFFF),
    Operator(id: "sncf", name: "SNCF", color: 0xB81669, textColor: 0xFFFFFF),
    Operator(id: "db", name: "Deutsche Bahn", color: 0xE81313, textColor: 0xFFFFFF),
    Operator(id: "ns", name: "NS", color: 0xFFC917, textColor: 0x003082),
    Operator(id: "eusleeper", name: "European Sleeper", color: 0x1D2A4D, textColor: 0xFFFFFF),
].map { ($0.id, $0) })

func operatorName(_ id: String) -> String { OPERATORS[id]?.name ?? id.uppercased() }

/// Les quatre réseaux belges, dans l'ordre des pastilles.
let FILTER_OPERATORS = ["tec", "sncb", "stib", "delijn"]

/// Trains internationaux (Eurostar, SNCF, DB, NS…) rangés avec la SNCB : mêmes gares, mêmes quais.
func filterGroup(_ op: String) -> String { FILTER_OPERATORS.contains(op) ? op : "sncb" }

/// Réseaux demandés à l'API pour un filtre
func operatorsOf(_ filter: String) -> String { filter == "sncb" ? "sncb,eurostar,sncf,db,ns,eusleeper" : filter }
