import Foundation
#if canImport(ActivityKit)
import ActivityKit

/// Live Activity du mode compagnon (écran verrouillé et Dynamic Island), partagée entre l'app et
/// l'extension de widgets. Les textes arrivent déjà traduits : l'extension n'a pas les traductions.
struct CompanionAttributes: ActivityAttributes {
    /// Tout est dans l'état, ligne comprise : elle change à chaque correspondance du trajet
    struct ContentState: Codable, Hashable {
        /// « Descente à Hannut », ou à pied « Gare · 350 m · 4 min d'avance »
        var title: String
        /// Ligne principale : « Prochain arrêt : … », « Descendez maintenant », « 50 m · Tournez à gauche… »
        var headline: String
        /// Lien qui rouvre la course dans l'app
        var url: String
        var lineShort = ""
        /// Couleurs de ligne « #RRGGBB »
        var lineColor: String?
        var lineText: String?
        /// Étape à pied (la ligne est celle du véhicule suivant)
        var walking = false
        /// Unité des arrêts restants (« arrêts »)
        var stopsText = ""
        /// Arrêts restants (nil : rien à compter, ex. à pied, pas encore à bord ou arrivé)
        var remaining: Int?
        /// Avancement de l'étape, de 0 à 1
        var progress = 0.0
        /// Heure d'arrivée prévue à la descente
        var arrival: Date?
        /// Descente proche ou départ menacé : fond jaune, comme dans l'app
        var urgent = false
        /// Trajet terminé
        var ended = false
        /// Courte mention pour l'île compacte : « 3 », « Descendez », « 50 m »
        var chip = ""
    }
}
#endif
