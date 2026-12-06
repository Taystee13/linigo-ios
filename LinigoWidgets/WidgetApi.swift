import Foundation
import CoreLocation

/// Client minimal de l'API linigo pour les widgets : arrêts et prochains départs. La clé vient du
/// même secret de build que l'app (LinigoApiKey dans l'Info.plist de l'extension).
enum WidgetApi {
    private static let info = Bundle.main.infoDictionary ?? [:]
    private static let base: String = {
        let u = (info["LinigoApiUrl"] as? String).flatMap { $0.isEmpty || $0.hasPrefix("$(") ? nil : $0 } ?? "https://api.linigo.be"
        return u.hasSuffix("/") ? String(u.dropLast()) : u
    }()
    private static let key: String = {
        let k = info["LinigoApiKey"] as? String ?? ""
        return k.hasPrefix("$(") ? "" : k.trimmingCharacters(in: .whitespacesAndNewlines)
    }()

    struct Line: Decodable { let shortName: String; let color: String; let textColor: String }
    struct TrainRef: Decodable { let ref: String; let serviceDate: Int }
    struct Departure: Decodable {
        let mode: String
        let line: Line
        let headsign: String
        let scheduledTime: String
        let estimatedTime: String?
        let status: String?
        let platform: String?
    }
    struct Stop: Decodable { let id: String; let name: String; let city: String? }
    struct DeparturesResponse: Decodable { let stop: Stop; let departures: [Departure] }
    struct StopsResponse: Decodable { let stops: [Stop] }

    static func get<T: Decodable>(_ path: String, _ params: [(String, String?)]) async throws -> T {
        var c = URLComponents(string: "\(base)/v1\(path)")!
        let items = params.compactMap { k, v in v.map { URLQueryItem(name: k, value: $0) } }
        if !items.isEmpty { c.queryItems = items }
        var r = URLRequest(url: c.url!)
        r.timeoutInterval = 12
        r.setValue(key, forHTTPHeaderField: "x-api-key")
        let v = info["CFBundleShortVersionString"] as? String ?? "0"
        r.setValue("linigo-ios-widget/\(v)", forHTTPHeaderField: "user-agent")
        let (data, resp) = try await URLSession.shared.data(for: r)
        guard let h = resp as? HTTPURLResponse, (200..<300).contains(h.statusCode) else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    static func enc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? s
    }

    static func departures(_ stopId: String, limit: Int) async throws -> DeparturesResponse {
        try await get("/stops/\(enc(stopId))/departures", [("lang", WidgetText.lang), ("limit", "\(limit)")])
    }

    static func search(_ q: String) async throws -> [Stop] {
        let r: StopsResponse = try await get("/stops", [("q", q), ("lang", WidgetText.lang), ("limit", "8")])
        return r.stops
    }

    static func nearest(_ c: CLLocationCoordinate2D) async throws -> Stop {
        try await get("/stops/nearest", [("lat", "\(c.latitude)"), ("lon", "\(c.longitude)"), ("lang", WidgetText.lang)])
    }
}

/// Position du téléphone pour le widget « Près de moi » (autorisation donnée à l'app). Créée sur le fil
/// principal : CLLocationManager n'envoie ses réponses qu'à un fil qui a une boucle d'événements.
@MainActor
final class WidgetLocation: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var cont: CheckedContinuation<CLLocationCoordinate2D?, Never>?

    func current() async -> CLLocationCoordinate2D? {
        let status = manager.authorizationStatus
        guard status == .authorizedWhenInUse || status == .authorizedAlways else { return nil }
        if let l = manager.location, -l.timestamp.timeIntervalSinceNow < 300 { return l.coordinate }
        return await withCheckedContinuation { c in
            cont = c
            manager.delegate = self
            manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            manager.requestLocation()
            // Pas de réponse en 8 s : dernière position connue (ou rien)
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                self.finish(self.manager.location?.coordinate)
            }
        }
    }

    private func finish(_ c: CLLocationCoordinate2D?) {
        cont?.resume(returning: c)
        cont = nil
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let c = locations.last?.coordinate
        Task { @MainActor in self.finish(c) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(self.manager.location?.coordinate) }
    }
}

/// Textes du widget (langue de l'appareil : l'extension n'a pas les traductions de l'app)
enum WidgetText {
    static let lang: String = {
        for id in Locale.preferredLanguages {
            let c = String(id.prefix(2)).lowercased()
            if ["fr", "nl", "de", "en"].contains(c) { return c }
        }
        return "fr"
    }()

    private static let table: [String: [String: String]] = [
        "name": ["fr": "Prochains départs", "nl": "Volgende vertrekken", "de": "Nächste Abfahrten", "en": "Next departures"],
        "desc": ["fr": "Les prochains départs d’un arrêt, ou de l’arrêt le plus proche.", "nl": "De volgende vertrekken van een halte, of van de dichtstbijzijnde halte.", "de": "Die nächsten Abfahrten einer Haltestelle oder der nächstgelegenen.", "en": "Next departures from a stop, or from the nearest one."],
        "stop": ["fr": "Arrêt", "nl": "Halte", "de": "Haltestelle", "en": "Stop"],
        "nearby": ["fr": "Arrêt le plus proche", "nl": "Dichtstbijzijnde halte", "de": "Nächste Haltestelle", "en": "Nearest stop"],
        "none": ["fr": "Aucun départ prévu", "nl": "Geen vertrekken gepland", "de": "Keine Abfahrten geplant", "en": "No departures planned"],
        "error": ["fr": "Données momentanément indisponibles", "nl": "Gegevens tijdelijk niet beschikbaar", "de": "Daten vorübergehend nicht verfügbar", "en": "Data temporarily unavailable"],
        "noLocation": ["fr": "Choisissez un arrêt ou autorisez la position dans linigo", "nl": "Kies een halte of sta locatie toe in linigo", "de": "Wählen Sie eine Haltestelle oder erlauben Sie den Standort in linigo", "en": "Pick a stop or allow location in linigo"],
        "now": ["fr": "à quai", "nl": "aan perron", "de": "am Bahnsteig", "en": "now"],
        "cancelled": ["fr": "Supprimé", "nl": "Afgeschaft", "de": "Fällt aus", "en": "Cancelled"],
    ]

    static func t(_ key: String) -> String { table[key]?[lang] ?? table[key]?["fr"] ?? key }
}
