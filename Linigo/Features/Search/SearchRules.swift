import Foundation

/// Règles de la recherche, sans écran ni réseau (SearchRules.kt d'Android).
enum SearchRules {
    /// « IC 2436 » → « IC2436 » ; nil si le texte n'est pas un numéro de train : lettres facultatives (IC, S, L, P…)
    /// puis au moins trois chiffres.
    static func trainRef(_ q: String) -> String? {
        let ref = q.filter { !$0.isWhitespace }
        return ref.range(of: "^[A-Za-z]{0,4}[0-9]{3,6}$", options: .regularExpression) != nil ? ref : nil
    }

    /// 0 : numéro exact (« 82 » trouve aussi l'E82, « 1 » le T1) ; 1 : commence pareil ; 2 : nom ou direction ; nil : rien
    private static func rank(_ l: LineSummary, _ q: String) -> Int? {
        let n = fold(l.shortName)
        // Numéro sans ses lettres (express, rapide, tram…)
        let digits = String(n.drop { ("a"..."z").contains($0) })
        if n == q || digits == q { return 0 }
        if n.hasPrefix(q) || digits.hasPrefix(q) { return 1 }
        if q.count >= 3, fold(l.longName ?? "").contains(q) || (l.directions ?? []).contains(where: { fold($0.headsign).contains(q) }) { return 2 }
        return nil
    }

    /// Numéro de ligne exact (« 48 », « T1 ») : les lignes passent avant les arrêts (« Maison 48 »).
    static func linesFirst(_ query: String, _ lines: [LineSummary]) -> Bool {
        let q = fold(query)
        guard !q.isEmpty, let l = lines.first else { return false }
        return rank(l, q) == 0
    }

    /// Lignes qui répondent à la recherche : numéro exact d'abord, puis numéro qui commence pareil, puis nom ou
    /// direction. À chaque fois, celles de la région du voyageur en tête (`here` nil : position inconnue).
    static func matchLines(_ lines: [LineSummary], _ query: String, networks: Set<String> = [], here: LatLon? = nil) -> [LineSummary] {
        let q = fold(query)
        guard !q.isEmpty else { return [] }
        let regions = Proximity.regions(here)
        typealias Row = (rank: Int, near: Double, length: Int, trips: Int, order: Int, line: LineSummary)
        let found: [Row] = lines.enumerated().compactMap { i, l in
            guard networks.isEmpty || networks.contains(l.operator_), let r = rank(l, q) else { return nil }
            return (r, Proximity.of(l, regions), l.shortName.count, -(l.trips ?? 0), i, l)
        }
        return found.sorted { a, b in
            (a.rank, a.near, a.length, a.trips, a.order) < (b.rank, b.near, b.length, b.trips, b.order)
        }
        .prefix(60).map { $0.line }
    }
}
