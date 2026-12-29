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
    /// Nombre de signalements pris en compte (source « reports » ou « history »)
    var reports: Int? = nil
}

/// Réponse de `POST /v1/occupancy` : affluence recalculée du départ
/// Accusé de réception d'un retour de la bêta (`POST /v1/feedback`)
struct FeedbackReceipt: Codable {
    let id: String
}

struct OccupancyReportReply: Codable {
    let occupancy: Occupancy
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
    var activeFrom: String? = nil
    var activeUntil: String? = nil
    enum CodingKeys: String, CodingKey { case id, operator_ = "operator", severity, title, description, url, activeFrom, activeUntil }
}

struct AlertsResponse: Codable { let alerts: [TrafficAlert] }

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
    /// Services sur place et accessibilité (guichets, ascenseurs, parking…)
    let services: [StopServiceGroup]?
}

struct StopServiceValues: Codable, Hashable {
    let platformHeightCm: Int?
    let disabledParkingSpots: Int?
    /// Lundi → dimanche, « 06:15–20:00 » ou vide si fermé
    let ticketOfficeHours: [String]?
}

struct StopServiceGroup: Codable, Hashable {
    let kinds: [String]?
    let values: StopServiceValues?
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
    /// Arrêt supprimé qu'une perturbation annonce déplacé : arrêt provisoire probable à proximité
    let relocated: Bool?
    let noBoarding: Bool?
    let noAlighting: Bool?
    let passed: Bool?
    let selected: Bool?

    var isSkipped: Bool { skipped == true }
    var isRelocated: Bool { relocated == true }
    /// Vraiment pas desservi : un arrêt déplacé vers un arrêt provisoire compte encore comme un arrêt
    var isGone: Bool { isSkipped && !isRelocated }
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

/// Valeur JSON quelconque (unités de composition, transmises telles quelles au module de dessin)
enum JSONValue: Codable, Hashable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n): try c.encode(n)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    subscript(_ key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    var string: String? {
        if case .string(let s) = self { return s }
        return nil
    }
}

/// Composition du véhicule (rame voiture par voiture, ou véhicule TEC / STIB / De Lijn)
struct TrainComposition: Codable {
    let source: String
    let estimated: Bool?
    let units: [JSONValue]?
    let lengthMeters: Double?
    let summary: [String: String]?
    let wheelchairSpaces: Int?
    let bikeSpaces: Int?
    let wheelchairArea: String?
    let bikeArea: String?

    /// Unités avec les valeurs par défaut que le dessin attend (« passenger » vaut vrai si absent)
    var unitsJSON: String {
        let list: [JSONValue] = (units ?? []).map { u in
            guard case .object(var o) = u else { return u }
            if o["passenger"] == nil { o["passenger"] = .bool(true) }
            return .object(o)
        }
        guard let d = try? JSONEncoder().encode(list) else { return "[]" }
        return String(decoding: d, as: UTF8.self)
    }
}

/// Véhicule d'une course tel que l'API le résout (encart du mode éditeur)
struct VehicleRecord: Codable, Hashable {
    let operator_: String
    /// Région TEC (BW, CH, HA, LV, NL)
    let region: String?
    /// Secteur Liège-Verviers (« liege », « verviers »)
    let sector: String?
    let line: String
    /// Identifiant brut du temps réel (« V6117-878510 »)
    let vehicleId: String?
    /// Numéro publié par l'opérateur
    let published: Int?
    /// Numéro peint (publié + règle de numérotation)
    let painted: Int?
    let modelId: String?
    /// vehicle, line, probable, unknown
    let modelSource: String
    let editable: Bool
    enum CodingKeys: String, CodingKey {
        case operator_ = "operator", region, sector, line, vehicleId, published, painted, modelId, modelSource, editable
    }
}

/// Fiche d'un matériel (liste du mode éditeur)
struct RollingStockModel: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let kind: String
    let lengthMeters: Double?
    let equipment: [String: JSONValue]
    let verified: Bool
}

struct EditorModelsResponse: Codable { let models: [RollingStockModel] }
struct EditorSession: Codable { let name: String }
struct EditorVehicleResult: Codable { let painted: Int; let modelId: String? }

struct TrainOccupancy: Codable {
    let stopId: String
    let stopName: String
    let value: Occupancy?
    let canReport: Bool?
}

struct TrainDetailResponse: Codable {
    let train: TrainInfo
    let progress: String
    let originName: String
    let nextStopName: String?
    let stops: [TrainStop]
    let alerts: [TrafficAlert]?
    let composition: TrainComposition?
    /// Véhicule résolu par l'API (numéro publié, numéro peint, provenance du matériel) : mode éditeur
    let vehicle: VehicleRecord?
    let occupancy: TrainOccupancy?
    let punctuality: TrainPunctuality?
    let nextRefreshAt: String?
    let continuesAs: LinkedTrip?
    let continuedFrom: LinkedTrip?
    /// Position GPS du véhicule publiée par l'opérateur (secours du mode compagnon)
    let vehiclePosition: VehiclePosition?
    /// Où est le véhicule sur la liste des arrêts (calculé par l'API, tous modes)
    let vehicleProgress: VehicleProgress?
    let generatedAt: String
    let sources: [DataSource]?
}

struct VehiclePosition: Codable, Hashable {
    let lat: Double
    let lon: Double
    let stopIndex: Int?
    let status: String?
    let observedAt: String?
    /// Trajectoire estimée par l'API à partir du point GPS ([lon, lat] tous les stepSeconds)
    let prediction: VehiclePrediction?
}

/// Véhicule sur la timeline : à quai à `afterStop`, ou entre `afterStop` et `nextStop`, avancé de `fraction`
struct VehicleProgress: Codable, Hashable {
    let afterStop: Int
    let nextStop: Int?
    let atStop: Bool
    let fraction: Double
    let notStarted: Bool
    /// "gps" ou "schedule"
    let source: String

    /// Prochain arrêt du véhicule (celui où il se trouve s'il est à quai)
    var upcoming: Int { atStop ? afterStop : (nextStop ?? afterStop) }
}

struct VehiclePrediction: Codable, Hashable {
    let coordinates: [[Double]]
    let stepSeconds: Double
}

/// Arrêt (ou quai) sur la carte (/v1/stops/map)
struct MapPoint: Codable, Hashable, Identifiable {
    let id: String
    let quay: String?
    let name: String
    let lat: Double
    let lon: Double
    let operators: [String]?
    let mode: String?

    /// Un même arrêt peut avoir plusieurs quais sur la carte
    var key: String { "\(id)~\(quay ?? "")" }
}

struct MapStopsResponse: Codable {
    let stops: [MapPoint]
    let truncated: Bool?
}

/// Tracé d'une course (/v1/trains/{ref}/shape) : [lon, lat]
struct ShapeResponse: Codable {
    let coordinates: [[Double]]?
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

/// Recherche unifiée (/v1/search)
struct SearchResponse: Codable {
    let stops: [Stop]
    let lines: [LineSummary]
    let addresses: [Address]
}

/// Étape d'un trajet à pied (/v1/walk) : manœuvre au point « index » du tracé, puis « distanceMeters » sur ce chemin
struct WalkStep: Codable, Hashable {
    /// depart, continue, slight_left, left, sharp_left, slight_right, right, sharp_right, u_turn, arrive
    let maneuver: String
    let name: String?
    /// street, footway, path, steps, pedestrian, cycleway, crossing, service, major, track
    var way: String? = nil
    let distanceMeters: Int?
    let index: Int?
    let lat: Double
    let lon: Double
}

/// Itinéraire à pied entre deux points (graphe piéton OpenStreetMap de l'API)
struct WalkRoute: Codable, Hashable {
    let distanceMeters: Int
    let durationSeconds: Int
    /// [lon, lat]
    let coordinates: [[Double]]
    let steps: [WalkStep]
}

/// Sens d'une ligne. Les champs du service du jour ne viennent que de /v1/lines/{slug}.
struct LineDirection: Codable, Hashable {
    let headsign: String
    let trips: Int?
    let stops: [LineStop]?
    let from: String?
    let to: String?
    let tripsToday: Int?
    let firstDeparture: LineDeparture?
    let lastDeparture: LineDeparture?
    let frequency: LineFrequency?
    let variants: [LineVariant]?
    let continuesAs: [LineLink]?
    let comesFrom: [LineLink]?
}

struct LineStop: Codable, Hashable {
    let id: String
    let name: String
    /// Sans la commune (« Centre »)
    let shortName: String?
    let city: String?
    /// Minutes depuis le départ du parcours complet
    let minutes: Int?
    let tripsToday: Int?
}

struct LineDeparture: Codable, Hashable {
    let time: String
    let stopName: String
}

struct LinePeriod: Codable, Hashable {
    let key: String
    let departures: Int
    let headwayMinutes: Int?
}

struct LineFrequency: Codable, Hashable {
    let stopId: String
    let stopName: String
    let periods: [LinePeriod]
}

struct LineVariant: Codable, Hashable {
    let from: String
    let to: String
    let trips: Int
}

/// Le même bus continue sous une autre ligne (continuesAs) ou en arrive (comesFrom)
struct LineLink: Codable, Hashable {
    let line: LineInfo
    let slug: String?
    let headsign: String
    let stopName: String
    let trips: Int
}

/// Nom long lisible : « Namur ↔ Jodoigne » pour deux terminus, sinon les étapes séparées par « – »
func lineTitle(_ longName: String) -> String {
    let parts = longName.trimmingCharacters(in: .whitespaces)
        .replacingOccurrences(of: #"\s+-\s+"#, with: "\u{1}", options: .regularExpression)
        .split(separator: "\u{1}").map(String.init)
    return parts.joined(separator: parts.count == 2 ? " \u{2194}\u{FE0E} " : " – ")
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

    /// « Namur ↔ Jodoigne » : nom long de l'opérateur, sinon les destinations
    var title: String {
        if let long = longName, !long.trimmingCharacters(in: .whitespaces).isEmpty { return lineTitle(long) }
        let dirs = (directions ?? []).map(\.headsign).joined(separator: " \u{2194}\u{FE0E} ")
        return dirs.isEmpty ? shortName : dirs
    }

    /// « LETEC · Namur-Luxembourg »
    var network: String { [operatorName, region].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }

    enum CodingKeys: String, CodingKey {
        case slug, operator_ = "operator", operatorName, region, shortName, longName, mode, color, textColor, trips, directions
    }
}

struct LinesResponse: Codable { let lines: [LineSummary] }

struct LineDetailResponse: Codable {
    let line: LineSummary
    let directions: [LineDirection]?
    /// Jour décrit (AAAAMMJJ) ; absent avant la nouvelle API
    let date: Int?
    let runs: Bool?
    let nextServiceDate: Int?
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
    var departureTime: String
    let arrivalTime: String
    var durationMinutes: Int
    let transfers: Int
    var legs: [JourneyLeg]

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
