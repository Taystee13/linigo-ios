import SwiftUI

/// Réglages (SettingsScreen.kt d'Android), onglet de la barre du bas : thème, langue, arrêts récents,
/// assistant, confidentialité.
struct SettingsView: View {
    private var settings: AppSettings { AppSettings.shared }
    @State private var cleared = false
    /// « Arrêt favori » choisi alors qu'aucun favori n'existe encore : la consigne reste affichée
    @State private var homeFavoriteMode = false

    private let themes: [ThemeChoice] = [.dark, .light, .system]
    private let langs: [String?] = [nil] + LANGUAGES

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(t("preferences.title")).font(lf(28, 700)).foregroundStyle(C.text)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 8).padding(.bottom, 20)

                section(t("preferences.theme"))
                Segmented(
                    options: [t("preferences.themeDark"), t("preferences.themeLight"), t("app.settings.themeSystem")],
                    selected: themes.firstIndex(of: settings.theme) ?? 0
                ) { i in settings.setTheme(themes[i]) }

                // Page À proximité à l'ouverture : où je suis, ou un arrêt favori
                section(t("nav.nearby")).padding(.top, 20)
                Text(t("app.settings.homeDescription")).font(T.small).foregroundStyle(C.text2).padding(.bottom, 8)
                Segmented(
                    options: [t("app.settings.homeNearby"), t("app.settings.homeFavorite")],
                    selected: (settings.homeStop != nil || homeFavoriteMode) ? 1 : 0
                ) { i in
                    if i == 0 {
                        homeFavoriteMode = false
                        settings.setHomeStop(nil)
                    } else {
                        homeFavoriteMode = true
                        if settings.homeStop == nil, let first = Store.shared.favoriteStops.first { settings.setHomeStop(first) }
                    }
                }
                if settings.homeStop != nil || homeFavoriteMode {
                    let favs = Store.shared.favoriteStops
                    if favs.isEmpty {
                        Text(t("app.settings.homeNoFavorites")).font(T.small).foregroundStyle(C.late).padding(.top, 8)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(favs, id: \.id) { f in
                                Button { settings.setHomeStop(f) } label: {
                                    HStack(spacing: 10) {
                                        LucideIcon(name: "starFilled", size: 18, tint: C.yellow)
                                        Text(f.name).font(lf(15, 600)).foregroundStyle(C.text).lineLimit(1)
                                        Spacer(minLength: 0)
                                        if settings.homeStop?.id == f.id { LucideIcon(name: "check", size: 18, tint: C.violet) }
                                    }
                                    .padding(.horizontal, 14).frame(minHeight: 46)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(settings.homeStop?.id == f.id ? .isSelected : [])
                                if f.id != favs.last?.id { Rectangle().fill(C.line).frame(height: 1).padding(.leading, 42) }
                            }
                        }
                        .card()
                        .padding(.top, 8)
                    }
                }

                section(t("common.language")).padding(.top, 20)
                Segmented(
                    options: [t("app.settings.languageSystem"), "FR", "NL", "DE", "EN"],
                    selected: langs.firstIndex(of: settings.langChoice) ?? 0
                ) { i in settings.chooseLanguage(langs[i]) }

                section(t("search.recent")).padding(.top, 20)
                Text(t("app.settings.recentDescription")).font(T.small).foregroundStyle(C.text2).padding(.bottom, 8)
                OutlineButton(title: t("preferences.clearRecent"), icon: cleared ? "check" : "history") {
                    Store.shared.clearRecent()
                    cleared = true
                }

                section(t("app.settings.setupTitle")).padding(.top, 20)
                Text(t("app.settings.setupDescription")).font(T.small).foregroundStyle(C.text2).padding(.bottom, 8)
                OutlineButton(title: t("app.settings.setupAgain"), icon: "sparkles") {
                    Router.shared.tab = 0
                    settings.rerunSetup()
                }

                // Sources des données : licence CC BY 4.0 des opérateurs, mentionnée ici plutôt que sous chaque tableau
                section(t("footer.sources")).padding(.top, 20)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(DATA_SOURCES.indices, id: \.self) { i in
                        let s = DATA_SOURCES[i]
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.0).font(lf(14, 600)).foregroundStyle(C.text)
                            Text(s.1).font(T.tiny).foregroundStyle(C.text2)
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()

                Text(t("app.settings.privacy")).font(T.small).foregroundStyle(C.text2).padding(.top, 28)
                let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
                let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
                Text("linigo \(v) (\(b))").font(T.tiny).foregroundStyle(C.text2).padding(.top, 12)
            }
            .padding(16)
        }
        .scrollIndicators(.hidden)
        .background(C.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    private func section(_ title: String) -> some View {
        Text(title).font(lf(16, 600)).foregroundStyle(C.text).padding(.bottom, 8)
    }
}

/// Sources des données affichées par linigo (noms propres, identiques dans les quatre langues)
private let DATA_SOURCES: [(String, String)] = [
    ("SNCB · TEC · STIB · De Lijn", "Open Data, via Belgian Mobility Company — CC BY 4.0"),
    ("MobilityTwin", "Belgian Mobility Company — CC BY 4.0"),
    ("iRail", "SNCB — api.irail.be"),
    ("Eurostar · SNCF · Deutsche Bahn · NS", "GTFS.DE · OVapi · SNCF Open Data"),
    ("Photon · OpenStreetMap", "© OpenStreetMap contributors — ODbL"),
    ("Apple Plans", "MapKit"),
]
