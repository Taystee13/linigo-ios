# linigo pour iOS

App iOS native (SwiftUI, iOS 17+), cliente de l'API linigo comme le site et l'app Android : aucune logique de
données ici, tout vient de `api.linigo.be`.

Onglets : « À proximité » (arrêt le plus proche et ses départs, filtre par réseau), « Recherche » (gares, arrêts,
lignes, numéros de train et itinéraires au même endroit, les résultats proches d'abord), « Compagnon » (résumé du
trajet, puis guidage pas à pas : marche, attente, trajet à bord) et « Carte ». S'y ajoutent la page d'une course
(statut, départs de la ligne, même véhicule, arrêts), celle d'une ligne, l'info trafic, les réglages et l'assistant de
premier lancement.

## Build

Pas de Mac nécessaire : GitHub Actions (`.github/workflows/build.yml`) génère le projet avec XcodeGen
(`project.yml`), compile une **IPA non signée** (artefact `linigo-ipa`, à signer au sideload : AltStore,
Sideloadly…) et prend des captures du simulateur (artefact `captures`).

Secret du dépôt requis : `LINIGO_API_KEY` (clé de l'API linigo). Il est injecté dans l'Info.plist au build.

Les traductions (`Linigo/Resources/messages`) sont celles de l'app Android : les recopier quand elles changent.
