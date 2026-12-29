import SwiftUI
import UIKit
import CoreLocation
import UserNotifications
import Observation

/// Réglages de l'app gardés sur le téléphone : langue choisie et assistant déjà fait.
@Observable
final class AppSettings {
    static let shared = AppSettings()

    var lang: String = Messages.shared.lang
    var setupDone: Bool = UserDefaults.standard.bool(forKey: "setupDone")
    /// Langue choisie explicitement (nil : celle de l'appareil)
    var langChoice: String? = UserDefaults.standard.string(forKey: "lang")
    /// Sombre par défaut, comme sur Android
    var theme: ThemeChoice = ThemeChoice(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .dark

    /// Page À proximité à l'ouverture : nil = arrêt le plus proche, sinon l'arrêt favori choisi
    /// Secouer le téléphone ouvre « Signaler un problème ou une idée » (actif par défaut pendant la bêta)
    var shakeToReport: Bool = UserDefaults.standard.object(forKey: "feedbackShake") as? Bool ?? true {
        didSet { UserDefaults.standard.set(shakeToReport, forKey: "feedbackShake") }
    }

    var homeStop: SavedStop? = UserDefaults.standard.data(forKey: "homeStop").flatMap { try? JSONDecoder().decode(SavedStop.self, from: $0) }

    func setHomeStop(_ s: SavedStop?) {
        if let s, let data = try? JSONEncoder().encode(s) {
            UserDefaults.standard.set(data, forKey: "homeStop")
        } else {
            UserDefaults.standard.removeObject(forKey: "homeStop")
        }
        homeStop = s
    }

    @MainActor func setTheme(_ t: ThemeChoice) {
        UserDefaults.standard.set(t.rawValue, forKey: "theme")
        theme = t
        applyTheme()
    }

    /// Applique le thème à toutes les fenêtres : SwiftUI et UIKit (barre d'onglets) suivent
    @MainActor func applyTheme() {
        for scene in UIApplication.shared.connectedScenes {
            guard let ws = scene as? UIWindowScene else { continue }
            for w in ws.windows { w.overrideUserInterfaceStyle = theme.style }
        }
    }

    /// nil : langue de l'appareil
    func chooseLanguage(_ code: String?) {
        if let code {
            setLanguage(code)
        } else {
            UserDefaults.standard.removeObject(forKey: "lang")
            langChoice = nil
            let sys = systemLanguage()
            Messages.shared = Messages.load(sys)
            lang = sys
        }
    }

    /// Relance l'assistant depuis les réglages
    func rerunSetup() {
        UserDefaults.standard.set(false, forKey: "setupDone")
        setupDone = false
    }

    func setLanguage(_ code: String) {
        guard code != lang || langChoice != code else { return }
        UserDefaults.standard.set(code, forKey: "lang")
        langChoice = code
        Messages.shared = Messages.load(code)
        lang = code
    }

    func finishSetup() {
        UserDefaults.standard.set(true, forKey: "setupDone")
        setupDone = true
    }
}

let LANGUAGE_NAMES = ["fr": "Français", "nl": "Nederlands", "de": "Deutsch", "en": "English"]
private let STEPS = 4

/// Position et notifications : les deux sont obligatoires pour quitter l'assistant
@Observable
@MainActor
final class SetupPermissions {
    static let shared = SetupPermissions()

    private(set) var located = false
    private(set) var notified = false
    var granted: Bool { located && notified }

    func refresh() async {
        let s = LocationProvider.shared.status
        located = s == .authorizedWhenInUse || s == .authorizedAlways
        let n = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        notified = n == .authorized || n == .provisional || n == .ephemeral
    }
}

private let PERMISSIONS_STEP = 2

/// Assistant de configuration montré une seule fois après l'installation (SetupWizard.kt d'Android) :
/// langue, favoris, autorisations (obligatoires), puis l'écran À proximité.
struct SetupWizard: View {
    @State private var step = 0
    @State private var forward = true
    /// Champ des favoris touché (la scène s'efface) et texte en cours de saisie (Retour / Suivant aussi, pour laisser
    /// voir les propositions). Champ vide (favori ajouté) : on doit pouvoir continuer
    @State private var typing = false
    @State private var query = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    private var settings: AppSettings { AppSettings.shared }
    private var permissions: SetupPermissions { SetupPermissions.shared }

    var body: some View {
        VStack(spacing: 0) {
            // ── Progression et « Passer » ──
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    ForEach(0..<STEPS, id: \.self) { i in
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Rectangle().fill(C.line)
                                Rectangle().fill(C.violet).frame(width: i <= step ? g.size.width : 0)
                            }
                        }
                        .frame(height: 4)
                        .clipShape(shapeSm)
                        .animation(.easeInOut(duration: 0.42), value: step)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel(t("app.setup.progress", ["step": step + 1, "total": STEPS]))
                // Dernière étape : la coche verte prend la place de « Passer ». « Passer » mène aux autorisations
                // tant qu'elles manquent, et disparaît sur leur étape
                let hideSkip = step == STEPS - 1 || (step == PERMISSIONS_STEP && !permissions.granted)
                ZStack {
                    Button { permissions.granted ? finish() : go(PERMISSIONS_STEP) } label: {
                        Text(t("app.setup.skip")).font(lf(15, 600)).foregroundStyle(C.text2)
                            .padding(.horizontal, 14).frame(minHeight: 48)
                    }
                    .buttonStyle(.plain)
                    .opacity(hideSkip ? 0 : 1)
                    .disabled(hideSkip)
                    if step == STEPS - 1 {
                        LucideIcon(name: "check", size: 22, tint: C.ok)
                            .frame(width: 40, height: 40)
                            .background(C.ok.opacity(0.14), in: Circle())
                            .pop()
                            .accessibilityLabel(t("app.setup.doneTitle"))
                    }
                }
            }
            .padding(.leading, 20).padding(.trailing, 4).padding(.top, 8)

            // ── Les mascottes disent le titre de l'étape ──
            if !typing {
                SetupScene(step: step, title: title, prop: prop,
                           cheer: "\(settings.lang)-\(Store.shared.favoriteStops.count)-\(permissions.granted)",
                           height: UIScreen.main.bounds.height < 700 ? 176 : 208)
                    .padding(.horizontal, 16).padding(.top, 12)
                    .transition(.opacity)
            }

            // ── Étape ──
            ZStack {
                switch step {
                case 0: LanguageStep()
                case 1: FavoritesStep(query: $query, typing: $typing)
                case 2: PermissionsStep()
                default: DoneStep()
                }
            }
            .id("\(step)-\(settings.lang)")
            .transition(.asymmetric(
                insertion: .offset(x: reduceMotion ? 0 : forward ? 60 : -60).combined(with: .opacity),
                removal: .opacity
            ))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            // ── Retour / Suivant ──
            if !typing || query.trimmingCharacters(in: .whitespaces).isEmpty {
                HStack(spacing: 12) {
                    if step > 0 {
                        OutlineButton(title: t("app.setup.back"), icon: "chevronLeft") { go(step - 1) }
                    }
                    let locked = step == PERMISSIONS_STEP && !permissions.granted
                    PrimaryButton(title: step == STEPS - 1 ? t("app.setup.start") : t("app.setup.next"), icon: step == STEPS - 1 ? "mapPin" : nil) {
                        go(step + 1)
                    }
                    .disabled(locked)
                    .opacity(locked ? 0.4 : 1)
                }
                .padding(16)
            }
        }
        .background(C.bg.ignoresSafeArea())
        .task { await permissions.refresh() }
        .onChange(of: phase) { _, p in if p == .active { Task { await permissions.refresh() } } }
    }

    private var title: String {
        switch step {
        case 0: return t("app.setup.languageTitle")
        case 1: return t("app.setup.favoritesTitle")
        case PERMISSIONS_STEP: return t("app.setup.permissionsTitle")
        default: return t("app.setup.doneTitle")
        }
    }

    private var prop: SetupProp {
        switch step {
        case 0: return .flags(settings.lang)
        case 1: return .stars(Store.shared.favoriteStops.count)
        case PERMISSIONS_STEP: return .pin(permissions.granted)
        default: return .none
        }
    }

    private func go(_ to: Int) {
        hideKeyboard()
        // Au-delà des autorisations sans les avoir accordées : retour à leur étape
        if to > PERMISSIONS_STEP && !permissions.granted {
            forward = step < PERMISSIONS_STEP
            withAnimation(.easeOut(duration: 0.26)) { step = PERMISSIONS_STEP }
            return
        }
        if to >= STEPS { finish(); return }
        forward = to > step
        withAnimation(.easeOut(duration: 0.26)) { step = max(0, to) }
    }

    private func finish() {
        hideKeyboard()
        withAnimation(.easeOut(duration: 0.25)) { settings.finishSetup() }
    }
}

/* ── Étapes ─────────────────────────────────────────────────────────────── */

/// Apparition : fondu et montée de 24 pt, décalés selon le rang.
private struct Entrance: ViewModifier {
    let index: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown || reduceMotion ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 24)
            .onAppear {
                withAnimation(.easeOut(duration: 0.34).delay(0.06 + Double(index) * 0.055)) { shown = true }
            }
    }
}

/// Surgissement avec rebond (icône d'en-tête).
private struct Pop: ViewModifier {
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(shown || reduceMotion ? 1 : 0.4)
            .opacity(shown || reduceMotion ? 1 : 0)
            .onAppear { withAnimation(.spring(response: 0.45, dampingFraction: 0.55)) { shown = true } }
    }
}

private extension View {
    func entrance(_ i: Int) -> some View { modifier(Entrance(index: i)) }
    func pop() -> some View { modifier(Pop()) }
}

/// Explication de l'étape, sous la scène (le titre est dans la bulle)
private struct StepText: View {
    let text: String

    var body: some View {
        Text(text).font(T.body).foregroundStyle(C.text2)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24).padding(.vertical, 16)
            .entrance(0)
    }
}

private struct LanguageStep: View {
    var body: some View {
        let current = AppSettings.shared.lang
        ScrollView {
            StepText(text: t("app.setup.languageText"))
            VStack(spacing: 8) {
                ForEach(Array(LANGUAGES.enumerated()), id: \.offset) { i, code in
                    ChoiceRow(label: LANGUAGE_NAMES[code] ?? code, tag: code.uppercased(), selected: code == current) {
                        AppSettings.shared.setLanguage(code)
                    }
                    .entrance(3 + i)
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

private struct ChoiceRow: View {
    let label: String
    let tag: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Text(tag).font(lf(14, 700)).foregroundStyle(selected ? C.violet : C.text2).frame(width: 36, alignment: .leading)
                Text(label).font(lf(17, selected ? 600 : 400)).foregroundStyle(C.text)
                Spacer()
                if selected {
                    LucideIcon(name: "check", size: 20, tint: C.violet).transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 56)
            .card(selected ? C.violet.opacity(0.16) : C.surface, border: selected ? C.violet : C.line)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: selected)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct FavoritesStep: View {
    @Binding var query: String
    @Binding var typing: Bool
    @State private var results: [Stop] = []
    @State private var searching = false
    private var store: Store { Store.shared }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // Recherche en cours de saisie : l'en-tête se replie, les propositions restent visibles
                if !typing {
                    StepText(text: t("app.setup.favoritesText"))
                }
                LinigoField(
                    text: $query,
                    placeholder: t("search.placeholder"),
                    trailing: query.isEmpty ? nil : AnyView(IconButton(symbol: "x", label: t("map.close"), tint: C.text2, size: 16) { query = "" }),
                    onFocus: { f in withAnimation(.easeOut(duration: 0.2)) { typing = f } }
                )
                .padding(.horizontal, 16).padding(.top, typing ? 12 : 0)
                .entrance(3)

                if query.trimmingCharacters(in: .whitespaces).count >= 2 {
                    if results.isEmpty && !searching { StateMessage(text: t("search.noResult")) }
                    ForEach(results) { st in
                        let fav = store.isFavorite(st.id)
                        let tag = st.id.hasPrefix("pole-") ? t("search.allNetworksTag") : (st.operators?.first.map(operatorName) ?? "")
                        FavoriteRow(name: st.name, detail: [st.city, tag].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "), favorite: fav) {
                            store.toggleFavorite(SavedStop(id: st.id, name: st.name))
                            // Ajouté : le champ se vide, clavier toujours ouvert, pour chercher tout de suite le suivant
                            if !fav { query = "" }
                        }
                    }
                }
                Text(t("favorites.stops")).font(lf(14, 600)).foregroundStyle(C.text2)
                    .padding(.horizontal, 16).padding(.top, 20).padding(.bottom, 6)
                if store.favoriteStops.isEmpty {
                    Text(t("app.setup.favoritesEmpty")).font(T.small).foregroundStyle(C.text2).padding(.horizontal, 16).padding(.vertical, 8)
                }
                ForEach(store.favoriteStops, id: \.id) { f in
                    FavoriteRow(name: f.name, detail: nil, favorite: true) { store.toggleFavorite(f) }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .onDisappear { typing = false }
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard q.count >= 2 else {
                results = []
                searching = false
                return
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            searching = true
            results = (try? await Api.shared.searchStops(q, limit: 8)) ?? []
            searching = false
        }
    }
}

private struct FavoriteRow: View {
    let name: String
    let detail: String?
    let favorite: Bool
    let action: () -> Void
    @State private var bounce = false

    var body: some View {
        Button {
            action()
            bounce = true
            withAnimation(.spring(response: 0.3, dampingFraction: 0.45)) { bounce = false }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(lf(17)).foregroundStyle(C.text).lineLimit(1)
                    if let detail, !detail.isEmpty { Text(detail).font(T.tiny).foregroundStyle(C.text2).lineLimit(1) }
                }
                Spacer()
                LucideIcon(name: favorite ? "starFilled" : "star", size: 22, tint: favorite ? C.yellow : C.text2)
                    .scaleEffect(bounce ? 1.35 : 1)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(t(favorite ? "favorites.removeStop" : "favorites.addStop", ["name": name]))
    }
}

/// Position et notifications sur la même page
private struct PermissionsStep: View {
    var body: some View {
        ScrollView {
            StepText(text: t("app.setup.permissionsText"))
            VStack(alignment: .leading, spacing: 14) {
                LocationSection().entrance(3)
                NotificationsSection().entrance(4)
                if !SetupPermissions.shared.granted {
                    Text(t("app.setup.permissionsRequired")).font(lf(14, 600)).foregroundStyle(C.late)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(t("app.setup.locationPrivacy")).font(T.tiny).foregroundStyle(C.text2).padding(.top, 2).entrance(5)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
    }
}

/// Titre d'une autorisation dans son encart
private struct PermissionTitle: View {
    let icon: String
    let title: String

    var body: some View {
        HStack(spacing: 10) {
            LucideIcon(name: icon, size: 22, tint: C.violet)
            Text(title).font(lf(18, 700)).foregroundStyle(C.text).accessibilityAddTraits(.isHeader)
        }
    }
}

private struct LocationSection: View {
    @State private var status = LocationProvider.shared.status
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let granted = status == .authorizedWhenInUse || status == .authorizedAlways
        let refused = status == .denied || status == .restricted
        VStack(alignment: .leading, spacing: 12) {
                PermissionTitle(icon: "locateFixed", title: t("app.setup.locationTitle"))
                Reason(icon: "mapPin", text: t("app.setup.reasonNearby"))
                Reason(icon: "navigation", text: t("app.setup.reasonCompanion"))
                Group {
                    if granted {
                        HStack(spacing: 10) {
                            LucideIcon(name: "circleCheck", size: 20, tint: C.ok).pop()
                            Text(t("app.setup.locationGranted")).font(lf(16, 600)).foregroundStyle(C.text)
                            Spacer()
                        }
                        .padding(12)
                        .background(C.surface2, in: shapeSm)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            PrimaryButton(title: refused ? t("app.setup.openSettings") : t("app.setup.allowLocation"), icon: "locateFixed") {
                                if refused {
                                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                                } else {
                                    Task {
                                        _ = await LocationProvider.shared.requestPermission()
                                        withAnimation { status = LocationProvider.shared.status }
                                        await SetupPermissions.shared.refresh()
                                    }
                                }
                            }
                            if refused { Text(t("app.setup.locationRefused")).font(T.small).foregroundStyle(C.late) }
                        }
                    }
                }
                .padding(.top, 4)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .onChange(of: phase) { _, p in if p == .active { status = LocationProvider.shared.status } }
    }
}

/// Notifications : alertes de descente (mode compagnon)
private struct NotificationsSection: View {
    @State private var status: UNAuthorizationStatus = .notDetermined
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let granted = status == .authorized || status == .provisional || status == .ephemeral
        let refused = status == .denied
        VStack(alignment: .leading, spacing: 12) {
                PermissionTitle(icon: "bell", title: t("app.setup.notificationsTitle"))
                Reason(icon: "bellRing", text: t("app.setup.reasonGetOff"))
                Group {
                    if granted {
                        HStack(spacing: 10) {
                            LucideIcon(name: "circleCheck", size: 20, tint: C.ok).pop()
                            Text(t("app.setup.notificationsGranted")).font(lf(16, 600)).foregroundStyle(C.text)
                            Spacer()
                        }
                        .padding(12)
                        .background(C.surface2, in: shapeSm)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            PrimaryButton(title: refused ? t("app.setup.openSettings") : t("app.setup.allowNotifications"), icon: "bell") {
                                if refused {
                                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                                } else {
                                    Task {
                                        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                                        await refresh()
                                    }
                                }
                            }
                            if refused { Text(t("app.setup.notificationsRefused")).font(T.small).foregroundStyle(C.late) }
                        }
                    }
                }
                .padding(.top, 4)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .task { await refresh() }
        .onChange(of: phase) { _, p in if p == .active { Task { await refresh() } } }
    }

    private func refresh() async {
        let s = await UNUserNotificationCenter.current().notificationSettings()
        withAnimation { status = s.authorizationStatus }
        await SetupPermissions.shared.refresh()
    }
}

private struct Reason: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            LucideIcon(name: icon, size: 20, tint: C.violet)
            Text(text).font(T.body).foregroundStyle(C.text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

private struct DoneStep: View {
    @State private var notified = false

    var body: some View {
        let located = LocationProvider.shared.hasPermission
        let favs = Store.shared.favoriteStops
        let lang = AppSettings.shared.lang
        ScrollView {
            StepText(text: t("app.setup.doneText"))
            VStack(alignment: .leading, spacing: 8) {
                Text(t("app.setup.summaryTitle")).font(lf(14, 600)).foregroundStyle(C.text2).padding(.top, 4).entrance(1)
                SummaryRow(icon: "languages", label: t("app.setup.summaryLanguage"), value: LANGUAGE_NAMES[lang] ?? lang, ok: true).entrance(4)
                SummaryRow(
                    icon: "star", label: t("app.setup.summaryFavorites"),
                    value: favs.isEmpty ? t("app.setup.summaryNoFavorites") : favs.map(\.name).joined(separator: ", "),
                    ok: !favs.isEmpty
                ).entrance(5)
                SummaryRow(icon: "locateFixed", label: t("app.setup.summaryLocation"), value: located ? t("app.setup.allowed") : t("app.setup.notAllowed"), ok: located).entrance(6)
                SummaryRow(icon: "bell", label: t("app.setup.summaryNotifications"), value: notified ? t("app.setup.allowedPlural") : t("app.setup.notAllowedPlural"), ok: notified).entrance(7)
            }
            .padding(.horizontal, 16)
            Spacer().frame(height: 24)
        }
        .task {
            let st = await UNUserNotificationCenter.current().notificationSettings()
            notified = st.authorizationStatus == .authorized || st.authorizationStatus == .provisional
        }
    }
}

private struct SummaryRow: View {
    let icon: String
    let label: String
    let value: String
    let ok: Bool

    var body: some View {
        HStack(spacing: 12) {
            LucideIcon(name: icon, size: 20, tint: C.violet)
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(T.tiny).foregroundStyle(C.text2)
                Text(value).font(lf(16, 600)).foregroundStyle(C.text).lineLimit(2)
            }
            Spacer()
            LucideIcon(name: ok ? "circleCheck" : "circleDot", size: 20, tint: ok ? C.ok : C.text2)
        }
        .padding(14)
        .card()
    }
}
