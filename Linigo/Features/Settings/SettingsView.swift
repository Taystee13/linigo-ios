import SwiftUI

/// Réglages (SettingsScreen.kt d'Android), onglet de la barre du bas. Même construction que l'accueil et les
/// itinéraires : logo, panneau à trait jaune avec le titre, puis des encarts groupés (thème, accueil, langue,
/// historique et assistant, sources, confidentialité).
struct SettingsView: View {
    private var settings: AppSettings { AppSettings.shared }
    @State private var cleared = false
    /// « Arrêt favori » choisi alors qu'aucun favori n'existe encore : la consigne reste affichée
    @State private var homeFavoriteMode = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var anim: Animation? { reduceMotion ? nil : .snappy(duration: 0.25) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                LogoHeader()
                YellowPanel {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(t("app.nav.settings"))
                            .font(lf(34, 700)).kerning(-0.5)
                            .foregroundStyle(C.text)
                            .accessibilityAddTraits(.isHeader)
                        Text(t("preferences.title")).font(T.small).foregroundStyle(C.text2)
                    }
                    .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 14)
                }

                SettingsGroup(title: t("preferences.theme")) { themePicker.padding(14) }

                SettingsGroup(title: t("nav.nearby"), note: t("app.settings.homeDescription")) { homePicker }

                SettingsGroup(title: t("common.language")) { languageList }

                SettingsGroup(title: t("search.recent")) {
                    VStack(spacing: 0) {
                        SettingsRow(
                            icon: cleared ? "check" : "history", tint: cleared ? C.ok : C.text,
                            title: t("preferences.clearRecent"), subtitle: t("app.settings.recentDescription")
                        ) {
                            Store.shared.clearRecent()
                            withAnimation(anim) { cleared = true }
                        }
                        .disabled(cleared || Store.shared.recent.isEmpty)
                        RowDivider()
                        SettingsRow(
                            icon: "sparkles", title: t("app.settings.setupAgain"),
                            subtitle: t("app.settings.setupDescription"), trailing: "chevronRight"
                        ) {
                            Router.shared.tab = 0
                            settings.rerunSetup()
                        }
                    }
                }

                // Bêta : signaler un problème ou une idée (même feuille que la secousse du téléphone)
                SettingsGroup(title: t("app.feedback.settingsTitle")) {
                    VStack(spacing: 0) {
                        SettingsRow(
                            icon: "mail", title: t("app.feedback.settingsReport"),
                            subtitle: t("app.feedback.settingsReportDescription"), trailing: "chevronRight"
                        ) {
                            FeedbackReporter.shared.open()
                        }
                        RowDivider()
                        Toggle(isOn: Binding(get: { settings.shakeToReport }, set: { settings.shakeToReport = $0 })) {
                            HStack(spacing: 12) {
                                LucideIcon(name: "smartphone", size: 20, tint: C.text).frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(t("app.feedback.shake")).font(lf(16, 600)).foregroundStyle(C.text)
                                    Text(t("app.feedback.shakeDescription")).font(T.tiny).foregroundStyle(C.text2)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .tint(C.yellow)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .frame(minHeight: 52)
                    }
                }

                // Mode éditeur : encart sous chaque bus, tram et métro pour corriger le matériel (code éditeur)
                SettingsGroup(title: t("app.editor.settingsTitle"), note: t("app.editor.settingsNote")) { EditorSettings() }

                // Sources des données : licence CC BY 4.0 des opérateurs, mentionnée ici plutôt que sous chaque tableau
                SettingsGroup(title: t("footer.sources")) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(DATA_SOURCES.indices, id: \.self) { i in
                            let s = DATA_SOURCES[i]
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.0).font(lf(15, 600)).foregroundStyle(C.text)
                                Text(s.1).font(T.tiny).foregroundStyle(C.text2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            .accessibilityElement(children: .combine)
                            if i < DATA_SOURCES.count - 1 { RowDivider(inset: 14) }
                        }
                    }
                }

                SettingsGroup(title: t("footer.privacy")) {
                    HStack(alignment: .top, spacing: 12) {
                        LucideIcon(name: "shield", size: 20, tint: C.ok)
                        Text(t("app.settings.privacy")).font(T.small).foregroundStyle(C.text2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(14)
                }

                let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
                let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
                Text("linigo \(v) (\(b))")
                    .font(T.tiny).monospacedDigit().foregroundStyle(C.text2)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 20).padding(.bottom, 28)
            }
        }
        .scrollIndicators(.hidden)
        .background(C.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .sensoryFeedback(.selection, trigger: settings.theme)
        .sensoryFeedback(.selection, trigger: settings.langChoice)
        .sensoryFeedback(.selection, trigger: settings.homeStop?.id)
    }

    // MARK: Thème : trois grands choix, comme les choix d'affluence

    private var themePicker: some View {
        let options: [(ThemeChoice, String, String)] = [
            (.dark, "moon", t("preferences.themeDark")),
            (.light, "sun", t("preferences.themeLight")),
            (.system, "smartphone", t("app.settings.themeSystem")),
        ]
        return HStack(spacing: 8) {
            ForEach(options.indices, id: \.self) { i in
                let choice = options[i].0
                ChoiceTile(icon: options[i].1, label: options[i].2, selected: settings.theme == choice) {
                    withAnimation(anim) { settings.setTheme(choice) }
                }
            }
        }
    }

    // MARK: Accueil : où je suis, ou un arrêt favori

    private var homePicker: some View {
        let favoriteMode = settings.homeStop != nil || homeFavoriteMode
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                ChoiceTile(icon: "locateFixed", label: t("app.settings.homeNearby"), selected: !favoriteMode) {
                    withAnimation(anim) {
                        homeFavoriteMode = false
                        settings.setHomeStop(nil)
                    }
                }
                ChoiceTile(icon: "star", label: t("app.settings.homeFavorite"), selected: favoriteMode) {
                    withAnimation(anim) {
                        homeFavoriteMode = true
                        if settings.homeStop == nil, let first = Store.shared.favoriteStops.first { settings.setHomeStop(first) }
                    }
                }
            }
            .padding(14)
            if favoriteMode {
                let favs = Store.shared.favoriteStops
                RowDivider()
                if favs.isEmpty {
                    HStack(spacing: 10) {
                        LucideIcon(name: "info", size: 18, tint: C.late)
                        Text(t("app.settings.homeNoFavorites")).font(T.small).foregroundStyle(C.late)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(14)
                } else {
                    ForEach(favs, id: \.id) { f in
                        let on = settings.homeStop?.id == f.id
                        SettingsRow(icon: "starFilled", tint: C.yellow, title: f.name, checked: on) {
                            withAnimation(anim) { settings.setHomeStop(f) }
                        }
                        if f.id != favs.last?.id { RowDivider() }
                    }
                }
            }
        }
        .transition(.opacity)
    }

    // MARK: Langue : liste avec le nom de chaque langue dans sa langue

    private var languageList: some View {
        let options: [String?] = [nil] + LANGUAGES
        return VStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { i in
                let code = options[i]
                let title = code.flatMap { LANGUAGE_NAMES[$0] }
                    ?? "\(t("app.settings.languageSystem")) · \(LANGUAGE_NAMES[systemLanguage()] ?? "")"
                SettingsRow(title: title, checked: settings.langChoice == code) {
                    settings.chooseLanguage(code)
                }
                if i < options.count - 1 { RowDivider(inset: 14) }
            }
        }
    }
}

/// Groupe de réglages : titre de section, consigne facultative, puis un encart (fond, filet 1 pt)
private struct SettingsGroup<Content: View>: View {
    let title: String
    var note: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(lf(17, 700)).foregroundStyle(C.text)
                .accessibilityAddTraits(.isHeader)
            if let note {
                Text(note).font(T.small).foregroundStyle(C.text2).padding(.top, 2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
                .padding(.top, 8)
        }
        .padding(.horizontal, 12)
        .padding(.top, 24)
    }
}

/// Ligne touchable d'un encart : pictogramme, titre et sous-titre, coche ou chevron à droite (44 pt et plus)
private struct SettingsRow: View {
    var icon: String? = nil
    var tint: Color = C.text
    let title: String
    var subtitle: String? = nil
    var checked = false
    var trailing: String? = nil
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let icon {
                    LucideIcon(name: icon, size: 20, tint: tint).frame(width: 24)
                        .contentTransition(.opacity)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(lf(16, checked ? 700 : 600)).foregroundStyle(C.text).lineLimit(2)
                    if let subtitle {
                        Text(subtitle).font(T.tiny).foregroundStyle(C.text2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if checked {
                    LucideIcon(name: "check", size: 20, tint: C.violet)
                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                } else if let trailing {
                    LucideIcon(name: trailing, size: 18, tint: C.text2)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(minHeight: 52)
            .background(checked ? C.violet.opacity(0.10) : .clear)
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.5)
        }
        .buttonStyle(PressableRowStyle())
        .accessibilityAddTraits(checked ? .isSelected : [])
    }
}

/// Grand choix carré (thème, page d'accueil) : pictogramme et libellé, surligné en violet quand il est choisi
private struct ChoiceTile: View {
    let icon: String
    let label: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                LucideIcon(name: icon, size: 22, tint: selected ? C.violet : C.text2)
                Text(label).font(lf(14, selected ? 700 : 600)).foregroundStyle(C.text)
                    .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.85)
            }
            .padding(8)
            .frame(maxWidth: .infinity, minHeight: 72)
            .background(selected ? C.violet.opacity(0.14) : C.surface2, in: square2)
            .overlay(square2.stroke(selected ? C.violet : .clear, lineWidth: 2))
            .contentShape(square2)
        }
        .buttonStyle(PressableRowStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// Appui visible : léger fond pendant le toucher
private struct PressableRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? C.surface2.opacity(0.7) : .clear)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct RowDivider: View {
    var inset: CGFloat = 50

    var body: some View {
        Rectangle().fill(C.line).frame(height: 1).padding(.leading, inset)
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
