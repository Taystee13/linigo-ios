import SwiftUI
import UIKit
import UserNotifications

/// Notifications de descente : affichées même app ouverte, et un appui rouvre la course
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let s = response.notification.request.content.userInfo["url"] as? String, let url = URL(string: s) else { return }
        await MainActor.run { Router.shared.open(url) }
    }
}

@main
struct LinigoApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        // iOS 26 : barre d'onglets en verre (Liquid Glass) du système, teintée en violet.
        // Avant iOS 26 : barre pleine aux couleurs de la charte.
        if #unavailable(iOS 26) {
            let tab = UITabBarAppearance()
            tab.configureWithOpaqueBackground()
            tab.backgroundColor = C.ui(0x191D23, 0xFFFFFF)
            tab.shadowColor = C.ui(0x2C323B, 0xD9DEE5)
            let item = UITabBarItemAppearance()
            let font = UIFont.systemFont(ofSize: 11, weight: .semibold)
            let text2 = C.ui(0xAEB8C4, 0x546170), violet = C.ui(0xB6A6FF, 0x654CC4)
            item.normal.iconColor = text2
            item.normal.titleTextAttributes = [.foregroundColor: text2, .font: font]
            item.selected.iconColor = violet
            item.selected.titleTextAttributes = [.foregroundColor: violet, .font: font]
            tab.stackedLayoutAppearance = item
            UITabBar.appearance().standardAppearance = tab
            UITabBar.appearance().scrollEdgeAppearance = tab
            // Barre de navigation (pages Course, Arrêt, Ligne) : pleine, couleur du fond, sans filet
            let nav = UINavigationBarAppearance()
            nav.configureWithOpaqueBackground()
            nav.backgroundColor = C.ui(0x0E1013, 0xF5F7F9)
            nav.shadowColor = .clear
            nav.titleTextAttributes = [.foregroundColor: C.ui(0xF4F5F7, 0x18212B)]
            UINavigationBar.appearance().standardAppearance = nav
            UINavigationBar.appearance().scrollEdgeAppearance = nav
            UINavigationBar.appearance().compactAppearance = nav
        }
        // Dessins du matériel : le moteur JavaScript et les pictos sont prêts avant la première course
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            Illustrations.shared.warmUp()
        }
    }

    var body: some Scene {
        WindowGroup {
            AppRoot()
                .tint(C.violet)
                .onOpenURL { Router.shared.open($0) }
        }
    }
}

/// Assistant de configuration au premier lancement, puis les onglets. Tout est redessiné quand la langue ou
/// la taille du texte change.
struct AppRoot: View {
    private var settings: AppSettings { AppSettings.shared }
    /// Taille du texte d'iOS : les polices maison (lf) sont recalculées quand elle change
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let _ = { AppFont.textSize = textSize }()
        ZStack {
            if settings.setupDone {
                RootView()
                    .id(settings.lang)
                    // Connexion perdue : bandeau en haut de tous les onglets
                    .safeAreaInset(edge: .top, spacing: 0) { OfflineBanner() }
                    .transition(.opacity)
            } else {
                SetupWizard().transition(.opacity)
            }
        }
        .id(textSize)
        .onAppear { settings.applyTheme() }
    }
}

/// Quatre onglets : « À proximité », « Recherche » (qui ouvre aussi itinéraires, lignes et info trafic), « Compagnon »
/// (trajet suivi) et « Carte » ; Réglages en haut à droite. Chaque onglet garde sa pile de pages.
struct RootView: View {
    @State private var router = Router.shared
    @Namespace private var courseZoom
    /// Changement d'onglet : le nouvel écran arrive du côté de son onglet (1 : de la droite, -1 : de la gauche)
    @State private var slide: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TabView(selection: $router.tab) {
            tab($router.nearby, "nearby") { DeparturesView() }
                .tabItem { Label { Text(t("nav.nearby")) } icon: { lucideTabImage("mapPin") } }
                .tag(Router.nearbyTab)
            tab($router.search, "search") { SearchView() }
                .tabItem { Label { Text(t("nav.search")) } icon: { lucideTabImage("search") } }
                .tag(Router.searchTab)
            tab($router.companion, "companion") { CompanionView() }
                .tabItem { Label { Text(t("app.nav.companion")) } icon: { lucideTabImage("navigation") } }
                // Suivi en cours : pastille sur l'onglet
                .badge(CompanionSession.shared.state != nil ? Text(verbatim: "●") : nil)
                .tag(Router.companionTab)
            tab($router.map, "map") { MapScreen() }
                .tabItem { Label { Text(t("nav.map")) } icon: { lucideTabImage("map") } }
                .tag(Router.mapTab)
        }
        .environment(\.courseZoom, courseZoom)
        .onChange(of: router.tab) { old, new in slideIn(from: new > old ? 1 : -1) }
        // « Signaler un problème ou une idée » : secousse du téléphone ou Réglages
        .feedbackSheet()
        .onAppear {
            CompanionSession.shared.restore()
            runDemo()
        }
    }

    private func tab<V: View>(_ path: Binding<NavigationPath>, _ name: String, @ViewBuilder _ root: @escaping () -> V) -> some View {
        NavigationStack(path: path) {
            root()
                .navigationDestination(for: Route.self, destination: page)
                .onAppear { FeedbackReporter.shared.screen = name }
        }
        .offset(x: slide * 56)
        .opacity(1 - abs(slide) * 0.7)
        .background(C.bg.ignoresSafeArea())
    }

    /// Aller vers un onglet à droite fait venir l'écran de la droite, et inversement (comme les pages d'une pile)
    private func slideIn(from side: CGFloat) {
        guard !reduceMotion else { return }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { slide = side }
        DispatchQueue.main.async {
            withAnimation(.timingCurve(0.2, 0, 0, 1, duration: 0.32)) { slide = 0 }
        }
    }

    /// Captures du CI : -demoTab search | journeys | companion | map | settings, ou -demoLine
    private func runDemo() {
        let d = UserDefaults.standard
        if d.string(forKey: "demoLine") != nil {
            router.tab = Router.searchTab
            return
        }
        switch d.string(forKey: "demoTab") {
        case "search": router.tab = Router.searchTab
        case "journeys": router.planJourney()
        case "companion": router.tab = Router.companionTab
        case "map": router.tab = Router.mapTab
        case "settings": router.push(.settings)
        default: break
        }
    }

    @ViewBuilder private func page(_ r: Route) -> some View {
        pageContent(r).onAppear { FeedbackReporter.shared.screen = FeedbackReporter.screenName(r) }
    }

    @ViewBuilder private func pageContent(_ r: Route) -> some View {
        switch r {
        case let .course(ref, date, stop):
            CourseView(ref: ref, date: date, stop: stop).id("\(ref)~\(date ?? 0)~\(stop ?? "")")
                .courseZoomDestination(courseZoomId(ref, date, stop))
        case let .stop(id, name):
            DeparturesView(fixedId: id, fixedName: name)
        case let .line(slug):
            LineView(slug: slug)
        case .journeys:
            JourneysView()
        case let .lines(query):
            LinesView(query: query)
        case .traffic:
            TrafficView()
        case .settings:
            SettingsView()
        }
    }
}

/// Retour par glissement depuis le bord, même sans barre de navigation (pages à en-tête maison)
extension UINavigationController: UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        viewControllers.count > 1
    }
}
