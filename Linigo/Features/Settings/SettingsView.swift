import SwiftUI

/// Réglages (SettingsScreen.kt d'Android) : thème, langue, arrêts récents, assistant, confidentialité.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    private var settings: AppSettings { AppSettings.shared }
    @State private var cleared = false

    private let themes: [ThemeChoice] = [.dark, .light, .system]
    private let langs: [String?] = [nil] + LANGUAGES

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(t("preferences.title")).font(lf(26, 700)).foregroundStyle(C.text)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    IconButton(symbol: "x", label: t("map.close"), tint: C.text2) { dismiss() }
                }
                .padding(.bottom, 16)

                section(t("preferences.theme"))
                Segmented(
                    options: [t("preferences.themeDark"), t("preferences.themeLight"), t("app.settings.themeSystem")],
                    selected: themes.firstIndex(of: settings.theme) ?? 0
                ) { i in settings.setTheme(themes[i]) }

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
                    dismiss()
                    settings.rerunSetup()
                }

                Text(t("app.settings.privacy")).font(T.small).foregroundStyle(C.text2).padding(.top, 28)
                let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
                let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
                Text("linigo \(v) (\(b))").font(T.tiny).foregroundStyle(C.text2).padding(.top, 12)
            }
            .padding(16)
        }
        .scrollIndicators(.hidden)
        .background(C.bg.ignoresSafeArea())
    }

    private func section(_ title: String) -> some View {
        Text(title).font(lf(16, 600)).foregroundStyle(C.text).padding(.bottom, 8)
    }
}
