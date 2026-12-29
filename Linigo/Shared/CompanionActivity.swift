import Foundation
#if canImport(ActivityKit)
import ActivityKit

/// Live Activity du mode compagnon (écran verrouillé et Dynamic Island), partagée entre l'app et
/// l'extension de widgets. Les textes arrivent déjà traduits : l'extension n'a pas les traductions.
/// Tout est dans l'état : la ligne change d'une étape à l'autre du trajet.
struct CompanionAttributes: ActivityAttributes {
    /// Numéro de ligne et ses couleurs « #RRGGBB »
    struct Line: Codable, Hashable {
        var short: String
        var color: String?
        var text: String?
    }

    struct ContentState: Codable, Hashable {
        /// « Descente à Hannut », ou la distance et la marge à pied
        var title: String
        /// Ligne principale : « Prochain arrêt : … », « Descendez maintenant », prochaine manœuvre à pied…
        var headline: String
        /// « arrêts » (le nombre est affiché au-dessus)
        var stopsText = ""
        /// Arrêts restants (nil : rien à compter, ex. à pied, pas encore à bord ou arrivé)
        var remaining: Int? = nil
        /// Avancement de l'étape, de 0 à 1
        var progress = 0.0
        /// Heure d'arrivée prévue à la descente
        var arrival: Date? = nil
        /// Descente proche ou véhicule en danger : fond jaune, comme dans l'app
        var urgent = false
        /// Trajet terminé
        var ended = false
        /// Courte mention pour l'île compacte : « 3 », « Descendez », « 120 m »
        var chip = ""
        /// Ligne prise, ou celle qui attend au bout de la marche (nil : dernière marche)
        var line: Line? = nil
    }

    /// Ouvre l'onglet Compagnon
    static let link = "linigo://companion"
}
#endif
