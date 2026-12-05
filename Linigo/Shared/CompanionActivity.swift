import Foundation
#if canImport(ActivityKit)
import ActivityKit

/// Live Activity du mode compagnon (écran verrouillé et Dynamic Island), partagée entre l'app et
/// l'extension de widgets. Les textes arrivent déjà traduits : l'extension n'a pas les traductions.
struct CompanionAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// « Descente à Hannut »
        var title: String
        /// Ligne principale : « Prochain arrêt : … », « Descendez maintenant »…
        var headline: String
        /// « 3 arrêts restants »
        var stopsText: String
        /// Arrêts restants (nil : rien à compter, ex. pas encore à bord ou arrivé)
        var remaining: Int?
        /// Avancement jusqu'à la descente, de 0 à 1
        var progress: Double
        /// Heure d'arrivée prévue à la descente
        var arrival: Date?
        /// Descente proche : fond jaune, comme dans l'app
        var urgent: Bool
        /// Trajet terminé (arrivé, supprimé)
        var ended: Bool
        /// Courte mention pour l'île compacte : « 3 », « Descendez »
        var chip: String
    }

    var lineShort: String
    /// Couleurs de ligne « #RRGGBB »
    var lineColor: String?
    var lineText: String?
    /// train, bus, tram, metro
    var mode: String
    var alightName: String
    /// Lien qui rouvre la course dans l'app
    var url: String
}
#endif
