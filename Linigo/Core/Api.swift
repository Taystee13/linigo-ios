import Foundation

/// Erreur renvoyée par l'API (`{error:{code,message}}`) ou réseau indisponible (code « network »).
struct ApiError: Error {
    let code: String
    let status: Int
}

/// Événement du flux continu `/v1/stream` : `departures`, `train`, `journey` ou `gone`.
struct LiveEvent {
    let type: String
    let data: Data
}

/// Client de l'API linigo, seule source de données de l'app (comme le site et l'app Android).
final class Api {
    static let shared = Api()

    let base: String
    private let key: String
    private let session: URLSession
    private let streamSession: URLSession
    let decoder = JSONDecoder()

    private init() {
        let info = Bundle.main.infoDictionary ?? [:]
        let url = (info["LinigoApiUrl"] as? String).flatMap { $0.isEmpty || $0.hasPrefix("$(") ? nil : $0 } ?? "https://api.linigo.be"
        base = url.hasSuffix("/") ? String(url.dropLast()) : url
        let k = info["LinigoApiKey"] as? String ?? ""
        key = k.hasPrefix("$(") ? "" : k.trimmingCharacters(in: .whitespacesAndNewlines)
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: cfg)
        // L'API envoie un signe de vie toutes les 15 s : 45 s de silence = connexion morte
        let sc = URLSessionConfiguration.default
        sc.timeoutIntervalForRequest = 45
        sc.timeoutIntervalForResource = 24 * 3600
        sc.requestCachePolicy = .reloadIgnoringLocalCacheData
        streamSession = URLSession(configuration: sc)
    }

    var hasKey: Bool { !key.isEmpty }

    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    func url(_ path: String, _ params: [(String, Any?)] = []) -> URL {
        var c = URLComponents(string: "\(base)/v1\(path)")!
        let items = params.compactMap { k, v -> URLQueryItem? in
            guard let v else { return nil }
            let s = "\(v)"
            return s.isEmpty ? nil : URLQueryItem(name: k, value: s)
        }
        if !items.isEmpty { c.queryItems = items }
        return c.url!
    }

    private func request(_ url: URL, headers: [String: String] = [:]) -> URLRequest {
        var r = URLRequest(url: url)
        r.setValue(key, forHTTPHeaderField: "x-api-key")
        r.setValue("linigo-ios/\(version)", forHTTPHeaderField: "user-agent")
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        return r
    }

    func get<T: Decodable>(_ path: String, _ params: [(String, Any?)] = [], headers: [String: String] = [:]) async throws -> T {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request(url(path, params), headers: headers))
        } catch {
            throw ApiError(code: "network", status: 0)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let code = (try? decoder.decode(ApiErrorBody.self, from: data))?.error.code ?? "http_\(status)"
            throw ApiError(code: code, status: status)
        }
        return try decoder.decode(T.self, from: data)
    }

    /// Requête POST (ou PUT) au corps JSON ; mêmes erreurs que `get` (statut HTTP et code de l'API)
    func post<T: Decodable>(_ path: String, json body: [String: Any], method: String = "POST", headers: [String: String] = [:]) async throws -> T {
        var r = request(url(path), headers: headers)
        r.httpMethod = method
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: r)
        } catch {
            throw ApiError(code: "network", status: 0)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let code = (try? decoder.decode(ApiErrorBody.self, from: data))?.error.code ?? "http_\(status)"
            throw ApiError(code: code, status: status)
        }
        return try decoder.decode(T.self, from: data)
    }

    private func enc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? s
    }

    // MARK: Routes

    func searchStops(_ q: String, limit: Int = 8, journey: Bool = false) async throws -> [Stop] {
        let r: StopsResponse = try await get("/stops", [("q", q), ("lang", appLang), ("limit", limit), ("scope", journey ? "journey" : nil)])
        return r.stops
    }

    func nearestStop(lat: Double, lon: Double) async throws -> Stop {
        try await get("/stops/nearest", [("lat", lat), ("lon", lon), ("lang", appLang)])
    }

    func stop(_ id: String) async throws -> StopDetailResponse {
        try await get("/stops/\(enc(id))", [("lang", appLang)])
    }

    func departures(_ stopId: String, limit: Int, operators: String?, quay: String? = nil) async throws -> DeparturesResponse {
        try await get("/stops/\(enc(stopId))/departures", [("lang", appLang), ("limit", limit), ("operators", operators), ("quay", quay)])
    }

    /// Arrêts d'une zone de la carte (ouest, sud, est, nord)
    func mapStops(west: Double, south: Double, east: Double, north: Double) async throws -> MapStopsResponse {
        let bbox = String(format: "%.5f,%.5f,%.5f,%.5f", locale: Locale(identifier: "en_US_POSIX"), west, south, east, north)
        return try await get("/stops/map", [("bbox", bbox), ("lang", appLang)])
    }

    func train(_ ref: String, date: Int?, stop: String?) async throws -> TrainDetailResponse {
        try await get("/trains/\(enc(ref))", [("date", date), ("stop", stop), ("lang", appLang)])
    }

    func trainShape(_ ref: String, date: Int?) async throws -> ShapeResponse {
        try await get("/trains/\(enc(ref))/shape", [("date", date)])
    }

    func trainSiblings(_ ref: String, date: Int?, stop: String?) async throws -> TripSiblingsResponse {
        try await get("/trains/\(enc(ref))/siblings", [("date", date), ("stop", stop)])
    }

    /// Recherche unifiée : arrêts, lignes et adresses
    func search(_ q: String) async throws -> SearchResponse {
        try await get("/search", [("q", q), ("lang", appLang)])
    }

    /// Itinéraire à pied (guidage du mode compagnon) ; la position n'est pas gardée par l'API
    func walk(from a: LatLon, to b: LatLon) async throws -> WalkRoute {
        let f = { (p: LatLon) in String(format: "%.6f,%.6f", locale: Locale(identifier: "en_US_POSIX"), p.lat, p.lon) }
        return try await get("/walk", [("from", f(a)), ("to", f(b))])
    }

    /// Perturbations en cours sur tous les réseaux
    func alerts() async throws -> [TrafficAlert] {
        let r: AlertsResponse = try await get("/alerts", [("lang", appLang)])
        return r.alerts
    }

    func geocode(_ q: String) async throws -> [Address] {
        let r: GeocodeResponse = try await get("/geocode", [("q", q), ("lang", appLang)])
        return r.addresses
    }

    func journeys(from: String, to: String, departAfter: String?, arriveBefore: String?, operators: String?) async throws -> JourneysResponse {
        try await get("/journeys", [
            ("from", from), ("to", to), ("lang", appLang), ("departAfter", departAfter),
            ("arriveBefore", arriveBefore), ("count", 5), ("operators", operators),
        ])
    }

    func lines() async throws -> [LineSummary] {
        let r: LinesResponse = try await get("/lines", [("lang", appLang)])
        return r.lines
    }

    func line(_ slug: String) async throws -> LineDetailResponse {
        try await get("/lines/\(enc(slug))", [("lang", appLang)])
    }

    /// Signalement d'affluence (un avis par départ et par appareil, identifiant aléatoire) ; rend l'affluence
    /// recalculée. Erreurs : 429 « rate_limited », 409 « report_closed » (départ d'un autre jour).
    func reportOccupancy(operator op: String, ref: String, date: Int, stopId: String, level: String, clientId: String) async throws -> Occupancy {
        let r: OccupancyReportReply = try await post("/occupancy", json: [
            "operator": op, "ref": ref, "date": date, "stopId": stopId, "level": level, "clientId": clientId,
        ])
        return r.occupancy
    }

    /// Retour de la bêta (problème ou idée) avec la capture JPEG de l'écran.
    /// Erreurs : 429 « rate_limited » (10 par heure), 400 (texte, e-mail ou capture refusés).
    func sendFeedback(kind: String, message: String, email: String?, screen: String, osVersion: String, screenshotJpeg: Data?) async throws {
        var body: [String: Any] = [
            "kind": kind, "message": message, "platform": "ios",
            "appVersion": "\(version) (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"))",
            "lang": appLang, "screen": screen,
            "device": Self.deviceModel, "osVersion": osVersion,
        ]
        if let email { body["email"] = email }
        if let screenshotJpeg { body["screenshot"] = screenshotJpeg.base64EncodedString() }
        let _: FeedbackReceipt = try await post("/feedback", json: body)
    }

    // MARK: Mode éditeur (code personnel dans `x-editor-token`)

    /// Vérifie un code éditeur ; rend le nom de l'éditeur. Erreur 401 « editor_unauthorized » si refusé.
    func editorSession(token: String) async throws -> EditorSession {
        try await get("/editor/session", headers: ["x-editor-token": token])
    }

    /// Matériels TEC connus (dépôt, panneau du site, mode éditeur)
    func editorModels(token: String) async throws -> [RollingStockModel] {
        let r: EditorModelsResponse = try await get("/editor/fleet/tec/models", headers: ["x-editor-token": token])
        return r.models
    }

    /// Attribue un matériel au numéro d'un véhicule TEC et/ou corrige son numéro peint
    func editorVehicle(token: String, region: String, line: String, published: Int, painted: Int?, model: String?, note: String?) async throws -> EditorVehicleResult {
        var body: [String: Any] = ["region": region, "line": line, "published": published]
        if let painted { body["painted"] = painted }
        if let model { body["model"] = model }
        if let note, !note.isEmpty { body["note"] = note }
        return try await post("/editor/fleet/tec/vehicles", json: body, headers: ["x-editor-token": token])
    }

    /// Crée un matériel ou remplace sa fiche (nom, type, longueur, équipements : true, false ou null)
    func editorModel(token: String, id: String, name: String, kind: String, lengthMeters: Double?, equipment: [String: Any], note: String?) async throws -> RollingStockModel {
        var body: [String: Any] = ["name": name, "kind": kind, "equipment": equipment]
        body["lengthMeters"] = lengthMeters ?? NSNull()
        if let note, !note.isEmpty { body["note"] = note }
        return try await post("/editor/fleet/tec/models/\(enc(id))", json: body, method: "PUT", headers: ["x-editor-token": token])
    }

    /// Identifiant du modèle (« iPhone15,2 »)
    static var deviceModel: String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    // MARK: Flux continu (SSE)

    /// Abonnement au flux continu : les mises à jour sont poussées dès qu'une nouvelle version du temps réel
    /// est lue. Reconnexion automatique (de 2 s à 30 s). Les données d'un événement tiennent sur une ligne.
    func live(_ params: [(String, Any?)]) -> AsyncStream<LiveEvent> {
        let req: URLRequest = {
            var r = request(url("/stream", params + [("lang", appLang)]))
            r.setValue("text/event-stream", forHTTPHeaderField: "accept")
            return r
        }()
        let session = streamSession
        return AsyncStream { continuation in
            let task = Task {
                var attempt = 0
                while !Task.isCancelled {
                    do {
                        let (bytes, response) = try await session.bytes(for: req)
                        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                        if status == 401 { break }
                        if status == 200 {
                            attempt = 0
                            var type = "message"
                            for try await line in bytes.lines {
                                if line.hasPrefix("event:") {
                                    type = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                                } else if line.hasPrefix("data:") {
                                    let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                                    continuation.yield(LiveEvent(type: type, data: Data(payload.utf8)))
                                    type = "message"
                                }
                            }
                        }
                    } catch {}
                    if Task.isCancelled { break }
                    attempt += 1
                    let wait = min(30.0, 2.0 * pow(2.0, Double(min(attempt - 1, 4))))
                    try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
