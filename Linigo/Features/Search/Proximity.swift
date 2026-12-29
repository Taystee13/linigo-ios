import Foundation

/// « Liège » → « liege » : comparaison sans accents, traits d'union ni majuscules.
func fold(_ s: String) -> String {
    s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
        .replacingOccurrences(of: "[^a-z0-9]+", with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespaces)
}

/// Résultats proches du voyageur d'abord ; les autres restent en dessous (Proximity.kt d'Android). La position sert
/// seulement à classer : elle ne quitte pas le téléphone. Une ligne n'a pas de position dans le catalogue de l'API,
/// seulement sa région : on la situe par les villes desservies par cette région.
enum Proximity {
    /// Autour de soi : une agglomération et ses environs
    private static let nearKm = 30.0
    /// Plus loin que ça de toutes les régions (à l'étranger) : la position n'aide pas
    private static let abroadKm = 100.0

    private static let towns: [String: [(Double, Double)]] = [
        "stib": [
            (50.847, 4.352), (50.802, 4.338), (50.836, 4.308), (50.843, 4.428), (50.871, 4.403), (50.879, 4.327), (50.797, 4.421)
        ],
        // Liège, Verviers, Huy, Waremme, Eupen, Malmedy, Visé, Spa, Aywaille, Saint-Vith, Hannut
        "Liège-Verviers": [
            (50.633, 5.567), (50.589, 5.863), (50.519, 5.240), (50.698, 5.255), (50.628, 6.036), (50.426, 6.028),
            (50.735, 5.697), (50.492, 5.864), (50.474, 5.677), (50.280, 6.127), (50.671, 5.079)
        ],
        // Namur, Dinant, Ciney, Andenne, Gembloux, Marche, Bastogne, Arlon, Libramont, Virton, Bouillon, Vielsalm, Couvin
        "Namur-Luxembourg": [
            (50.467, 4.867), (50.261, 4.912), (50.296, 5.100), (50.489, 5.095), (50.561, 4.699), (50.227, 5.344),
            (50.004, 5.718), (49.683, 5.816), (49.920, 5.379), (49.568, 5.532), (49.796, 5.067), (50.285, 5.915), (50.053, 4.495)
        ],
        // Charleroi, Fleurus, Thuin, Philippeville, Chimay
        "Charleroi": [(50.411, 4.444), (50.483, 4.550), (50.340, 4.287), (50.196, 4.543), (50.048, 4.317)],
        // Mons, La Louvière, Tournai, Mouscron, Ath, Soignies, Binche, Enghien, Péruwelz
        "Hainaut": [
            (50.454, 3.952), (50.479, 4.186), (50.606, 3.388), (50.744, 3.215), (50.630, 3.778), (50.579, 4.071),
            (50.411, 4.166), (50.694, 4.040), (50.510, 3.593)
        ],
        // Wavre, Louvain-la-Neuve, Nivelles, Braine-l'Alleud, Waterloo, Jodoigne, Tubize
        "Brabant wallon": [
            (50.717, 4.612), (50.669, 4.612), (50.598, 4.328), (50.684, 4.368), (50.714, 4.399), (50.724, 4.869), (50.692, 4.201)
        ],
        // Leuven, Vilvoorde, Halle, Zaventem, Asse, Aarschot, Diest, Tienen
        "Vlaams-Brabant": [
            (50.880, 4.701), (50.928, 4.426), (50.736, 4.237), (50.884, 4.473), (50.910, 4.198), (50.987, 4.837),
            (50.985, 5.051), (50.807, 4.938)
        ],
        // Antwerpen, Mechelen, Turnhout, Lier, Geel, Herentals, Heist-op-den-Berg, Hoogstraten
        "Antwerpen": [
            (51.219, 4.402), (51.028, 4.480), (51.323, 4.948), (51.131, 4.570), (51.162, 4.991), (51.177, 4.836),
            (51.075, 4.728), (51.400, 4.761)
        ],
        // Hasselt, Genk, Tongeren, Sint-Truiden, Lommel, Maaseik, Beringen, Bree
        "Limburg": [
            (50.930, 5.338), (50.965, 5.501), (50.781, 5.465), (50.816, 5.187), (51.231, 5.313), (51.098, 5.783),
            (51.050, 5.221), (51.141, 5.597)
        ],
        // Gent, Aalst, Sint-Niklaas, Dendermonde, Oudenaarde, Ronse, Eeklo, Geraardsbergen, Zottegem
        "Oost-Vlaanderen": [
            (51.054, 3.725), (50.938, 4.040), (51.165, 4.143), (51.028, 4.101), (50.844, 3.604), (50.746, 3.600),
            (51.187, 3.565), (50.773, 3.882), (50.869, 3.811)
        ],
        // Brugge, Oostende, Kortrijk, Roeselare, Ieper, Knokke, Veurne, De Panne, Waregem, Diksmuide
        "West-Vlaanderen": [
            (51.209, 3.225), (51.230, 2.920), (50.828, 3.265), (50.946, 3.123), (50.851, 2.885), (51.343, 3.287),
            (51.072, 2.662), (51.098, 2.593), (50.889, 3.427), (51.033, 2.864)
        ],
    ]

    static func km(_ a: LatLon, _ lat: Double, _ lon: Double) -> Double {
        hypot((lat - a.lat) * 111.2, (lon - a.lon) * 111.3 * cos((lat + a.lat) / 2 * .pi / 180))
    }

    /// Distance de chaque région à la ville desservie la plus proche ; vide sans position, ou à l'étranger.
    static func regions(_ here: LatLon?) -> [String: Double] {
        guard let here else { return [:] }
        let d = towns.mapValues { list in list.map { km(here, $0.0, $0.1) }.min() ?? .greatestFiniteMagnitude }
        return (d.values.min() ?? .greatestFiniteMagnitude) > abroadKm ? [:] : d
    }

    /// Distance d'une ligne selon sa région (région inconnue : après les autres)
    static func of(_ l: LineSummary, _ regions: [String: Double]) -> Double {
        regions.isEmpty ? 0 : regions[l.region ?? l.operator_] ?? .greatestFiniteMagnitude
    }

    /// Arrêts : d'abord la gare ou la commune qui porte le nom tapé (« Namur » cherché à Liège reste Namur), puis
    /// ceux d'ici, du plus proche au plus lointain, puis les autres dans l'ordre de l'API.
    static func stops(_ found: [Stop], _ query: String, _ here: LatLon?) -> [Stop] {
        guard let here else { return found }
        let q = fold(query)
        func named(_ s: Stop) -> Bool {
            guard q.count >= 3 else { return false }
            return ((s.operators ?? []).contains("sncb") && fold(s.name).hasPrefix(q)) || fold(s.city ?? "").hasPrefix(q)
        }
        let places = found.filter(named), others = found.filter { !named($0) }
        let near = others.map { ($0, km(here, $0.lat, $0.lon)) }.filter { $0.1 <= nearKm }.sorted { $0.1 < $1.1 }.map { $0.0 }
        return places + near + others.filter { km(here, $0.lat, $0.lon) > nearKm }
    }

    /// Adresses d'ici d'abord, chaque groupe dans l'ordre de l'API
    static func addresses(_ found: [Address], _ here: LatLon?) -> [Address] {
        guard let here else { return found }
        return found.filter { km(here, $0.lat, $0.lon) <= nearKm } + found.filter { km(here, $0.lat, $0.lon) > nearKm }
    }
}
