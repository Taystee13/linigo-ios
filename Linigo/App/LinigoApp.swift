import SwiftUI
import UIKit

@main
struct LinigoApp: App {
    init() {
        // Barre d'onglets et fonds sombres de la charte
        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = UIColor(C.surface)
        tab.shadowColor = UIColor(C.line)
        let item = UITabBarItemAppearance()
        let font = UIFont.systemFont(ofSize: 11, weight: .semibold)
        item.normal.iconColor = UIColor(C.text2)
        item.normal.titleTextAttributes = [.foregroundColor: UIColor(C.text2), .font: font]
        item.selected.iconColor = UIColor(C.violet)
        item.selected.titleTextAttributes = [.foregroundColor: UIColor(C.violet), .font: font]
        tab.stackedLayoutAppearance = item
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
    }

    var body: some Scene {
        WindowGroup {
            AppRoot()
                .preferredColorScheme(.dark)
                .tint(C.violet)
        }
    }
}

/// Assistant de configuration au premier lancement, puis les onglets. Tout est redessiné quand la langue change.
struct AppRoot: View {
    private var settings: AppSettings { AppSettings.shared }

    var body: some View {
        ZStack {
            if settings.setupDone {
                RootView().transition(.opacity)
            } else {
                SetupWizard().transition(.opacity)
            }
        }
        .id(settings.lang)
    }
}

/// Deux onglets pour l'instant : « À proximité » et « Itinéraires ». Chaque onglet garde sa pile de pages.
struct RootView: View {
    @State private var router = Router.shared

    var body: some View {
        TabView(selection: $router.tab) {
            NavigationStack(path: $router.nearby) {
                DeparturesView()
                    .navigationDestination(for: Route.self, destination: page)
            }
            .tabItem { Label { Text(t("nav.nearby")) } icon: { lucideTabImage("mapPin") } }
            .tag(0)

            NavigationStack(path: $router.journeys) {
                JourneysView()
                    .navigationDestination(for: Route.self, destination: page)
            }
            .tabItem { Label { Text(t("nav.routes")) } icon: { lucideTabImage("arrowLeftRight") } }
            .tag(1)
        }
        .onAppear {
            if UserDefaults.standard.string(forKey: "demoTab") == "journeys" { router.tab = 1 }
        }
    }

    @ViewBuilder private func page(_ r: Route) -> some View {
        switch r {
        case let .course(ref, date, stop):
            CourseView(ref: ref, date: date, stop: stop).id("\(ref)~\(date ?? 0)~\(stop ?? "")")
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
