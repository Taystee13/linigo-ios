# linigo pour iOS

App iOS native (SwiftUI, iOS 17+), cliente de l'API linigo comme le site et l'app Android : aucune logique de
données ici, tout vient de `api.linigo.be`.

Écrans : « À proximité » (arrêt le plus proche et ses départs, recherche d'arrêt, filtre par réseau),
page d'une course (statut, bandeau des départs de la ligne, même véhicule, arrêts), Itinéraires (trajet de A
à B, réseaux, heure, recherche par ligne ou numéro de train) et page d'une ligne.

## Build

Pas de Mac nécessaire : GitHub Actions (`.github/workflows/build.yml`) génère le projet avec XcodeGen
(`project.yml`), compile une **IPA non signée** (artefact `linigo-ipa`, à signer au sideload : AltStore,
Sideloadly…) et prend des captures du simulateur (artefact `captures`).

Secret du dépôt requis : `LINIGO_API_KEY` (clé de l'API linigo). Il est injecté dans l'Info.plist au build.

Les traductions (`Linigo/Resources/messages`) sont celles de l'app Android : les recopier quand elles changent.
