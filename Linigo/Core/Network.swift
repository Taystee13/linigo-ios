import Foundation
import Network
import Observation
import SwiftUI

/// État de la connexion du téléphone (NWPathMonitor). Hors ligne : un bandeau prévient que les horaires
/// affichés peuvent être dépassés ; au retour du réseau, les écrans ouverts se relisent aussitôt.
@Observable
@MainActor
final class NetworkStatus {
    static let shared = NetworkStatus()

    private(set) var online = true
    /// Réseau revenu il y a moins de 2,5 s : le bandeau dit « de nouveau en ligne » avant de disparaître
    private(set) var justBack = false

    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var backTask: Task<Void, Never>?

    private init() {
        monitor.pathUpdateHandler = { path in
            let ok = path.status == .satisfied
            Task { @MainActor in NetworkStatus.shared.update(ok) }
        }
        monitor.start(queue: DispatchQueue(label: "linigo.network"))
    }

    private func update(_ ok: Bool) {
        guard ok != online else { return }
        online = ok
        backTask?.cancel()
        justBack = ok
        if ok {
            backTask = Task {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                if !Task.isCancelled { justBack = false }
            }
        }
    }
}

/// Bandeau de connexion, posé en haut de l'app : orange hors ligne, vert un instant au retour du réseau
struct OfflineBanner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var net: NetworkStatus { .shared }

    var body: some View {
        let visible = !net.online || net.justBack
        VStack(spacing: 0) {
            if visible {
                HStack(spacing: 10) {
                    LucideIcon(name: net.online ? "check" : "wifi", size: 18, tint: net.online ? C.ok : C.late)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t(net.online ? "app.offline.back" : "app.offline.title"))
                            .font(lf(15, 700)).foregroundStyle(C.text)
                        if !net.online {
                            Text(t("app.offline.body")).font(T.tiny).foregroundStyle(C.text2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .card(border: net.online ? C.ok : C.late)
                .padding(.horizontal, 12).padding(.top, 4)
                .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy(duration: 0.3), value: visible)
        .animation(.easeInOut(duration: 0.2), value: net.online)
        .onChange(of: net.online) { _, ok in
            UIAccessibility.post(notification: .announcement, argument: t(ok ? "app.offline.back" : "app.offline.title"))
        }
    }
}
