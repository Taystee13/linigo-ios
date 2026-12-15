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
                    // Connexion perdue : bandeau en haut de tous les onglets
                    .safeAreaInset(edge: .top, spacing: 0) { OfflineBanner() }
                    .transition(.opacity)
            } else {
                SetupWizard().transition(.opacity)
            }
        }
        .id("\(settings.lang)-\(textSize)")
        .onAppear { settings.applyTheme() }
    }
}

/// Cinq onglets : « À proximité », « Itinéraires », « Compagnon », « Carte » et « Réglages ». Chaque onglet garde sa pile de pages.
struct RootView: View {
    @State private var router = Router.shared
    @Namespace private var courseZoom

    var body: some View {
        TabView(selection: $router.tab) {
            NavigationStack(path: $router.nearby) {
                DeparturesView()
                    .navigationDestination(for: Route.self, destination: page)
                    .onAppear { FeedbackReporter.shared.screen = "nearby" }
            }
            .tabItem { Label { Text(t("nav.nearby")) } icon: { lucideTabImage("mapPin") } }
            .tag(0)

            NavigationStack(path: $router.journeys) {
                JourneysView()
                    .navigationDestination(for: Route.self, destination: page)
                    .onAppear { FeedbackReporter.shared.screen = "journeys" }
            }
            .tabItem { Label { Text(t("nav.routes")) } icon: { lucideTabImage("arrowLeftRight") } }
            .tag(1)

            CompanionScreen()
                .onAppear { FeedbackReporter.shared.screen = "companion" }
                .tabItem { Label { Text(t("app.nav.companion")) } icon: { lucideTabImage("navigation") } }
                .tag(4)

            NavigationStack(path: $router.map) {
                MapScreen()
                    .navigationDestination(for: Route.self, destination: page)
                    .onAppear { FeedbackReporter.shared.screen = "map" }
            }
            .tabItem { Label { Text(t("nav.map")) } icon: { lucideTabImage("map") } }
            .tag(2)

            NavigationStack {
                SettingsView()
                    .onAppear { FeedbackReporter.shared.screen = "settings" }
            }
            .tabItem { Label { Text(t("app.nav.settings")) } icon: { lucideTabImage("settings") } }
            .tag(3)
        }
        .environment(\.courseZoom, courseZoom)
        // « Signaler un problème ou une idée » : secousse du téléphone ou Réglages
        .feedbackSheet()
        .onAppear {
            // Trajet du mode compagnon interrompu par la fermeture de l'app : il reprend à l'ouverture
            CompanionSession.shared.restore()
            if UserDefaults.standard.string(forKey: "demoTab") == "journeys" { router.tab = 1 }
            if CompanionDemo.step != nil { router.tab = 4 }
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
