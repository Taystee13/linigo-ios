import ActivityKit
import UIKit

/// Alerte du mode compagnon : notification, et écran allumé par la Live Activity.
struct CompanionAlert {
    let title: String
    let body: String
    var urgent = false
}

/// Live Activity du trajet suivi : une seule pour tout le trajet, la ligne affichée change avec l'étape.
@MainActor
final class CompanionLive {
    private var activity: Activity<CompanionAttributes>?
    private var last: CompanionAttributes.ContentState?
    private var lastUpdate = Date.distantPast

    func update(_ state: CompanionAttributes.ContentState, alert: CompanionAlert?) {
        guard let activity else {
            request(state)
            return
        }
        // Rien de neuf : pas de mise à jour (le système limite leur nombre)
        if state == last && alert == nil { return }
        // À pied la distance change sans cesse : une mise à jour toutes les 5 s suffit
        if alert == nil, state.walking, last?.walking == true, Date().timeIntervalSince(lastUpdate) < 5 { return }
        last = state
        lastUpdate = Date()
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(15 * 60))
        Task {
            if let alert {
                await activity.update(content, alertConfiguration: AlertConfiguration(title: "\(alert.title)", body: "\(alert.body)", sound: .default))
            } else {
                await activity.update(content)
            }
        }
    }

    /// iOS n'accepte une nouvelle Live Activity que si l'app est à l'écran ; sinon, nouvel essai au prochain passage
    private func request(_ state: CompanionAttributes.ContentState) {
        guard !state.ended, ActivityAuthorizationInfo().areActivitiesEnabled, UIApplication.shared.applicationState == .active else { return }
        endAll()
        activity = try? Activity.request(attributes: CompanionAttributes(), content: ActivityContent(state: state, staleDate: nil))
        last = state
        lastUpdate = Date()
    }

    func end(after seconds: TimeInterval) {
        guard let a = activity else { return }
        activity = nil
        let final = last.map { ActivityContent(state: $0, staleDate: nil) }
        let policy: ActivityUIDismissalPolicy = seconds > 0 ? .after(Date().addingTimeInterval(seconds)) : .immediate
        Task { await a.end(final, dismissalPolicy: policy) }
    }

    /// Une seule Live Activity linigo à la fois, y compris celles laissées par une app fermée
    func endAll() {
        for a in Activity<CompanionAttributes>.activities {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
    }
}
