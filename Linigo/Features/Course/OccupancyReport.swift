import SwiftUI
import UIKit

/* ── Signalement d'affluence (OccupancyReport de CourseCards.kt, occupancy.tsx du site) ── */

/// Envoi des signalements d'affluence (`POST /v1/occupancy`) et petit popup de confirmation.
/// Un seul avis par course et par appareil : il est gardé sur le téléphone (50 derniers), comme sur Android.
@Observable
@MainActor
final class OccupancyReporter {
    static let shared = OccupancyReporter()

    enum Phase: Equatable {
        case sending, sent
        case failed(code: String)
    }

    struct Popup: Equatable {
        let id = UUID()
        let key: String
        let level: String
        var phase: Phase
    }

    private struct Vote: Codable {
        let key: String
        let level: String
    }

    private struct Fresh {
        /// Valeur de la course au moment du signalement : dès que l'API en donne une autre, elle reprend la main
        let base: Occupancy?
        let value: Occupancy
    }

    /// Popup affiché (envoi, merci ou erreur)
    private(set) var popup: Popup?
    private var votes: [Vote]
    private var fresh: [String: Fresh] = [:]
    private var retryWith: (d: TrainDetailResponse, level: String)?
    private var dismissTask: Task<Void, Never>?

    private let defaults = UserDefaults.standard
    private static let votesKey = "occupancy.v1"
    private static let clientKey = "client.v1"
    private static let maxVotes = 50

    private init() {
        votes = defaults.data(forKey: Self.votesKey).flatMap { try? JSONDecoder().decode([Vote].self, from: $0) } ?? []
    }

    /// Clé d'une course : opérateur, référence et jour de service
    static func key(_ d: TrainDetailResponse) -> String { "\(d.train.operator_)|\(d.train.ref)|\(d.train.serviceDate)" }

    /// Signalement ouvert pour les bus, trams et métros du jour (les trains SNCB passent par iRail, comme sur Android)
    func canReport(_ d: TrainDetailResponse) -> Bool {
        d.occupancy?.canReport == true && d.train.operator_ != "sncb"
    }

    /// Niveau déjà signalé pour cette course sur ce téléphone
    func vote(_ d: TrainDetailResponse) -> String? {
        let k = Self.key(d)
        return votes.last { $0.key == k }?.level
    }

    func isSending(_ d: TrainDetailResponse) -> Bool { popup?.key == Self.key(d) && popup?.phase == .sending }

    /// Affluence à afficher : celle recalculée par l'API juste après mon signalement, tant que la course n'a pas été rechargée
    func value(_ d: TrainDetailResponse) -> Occupancy? {
        if let f = fresh[Self.key(d)], f.base == d.occupancy?.value { return f.value }
        return d.occupancy?.value
    }

    func report(_ d: TrainDetailResponse, level: String) {
        let key = Self.key(d)
        // Anti-doublon : un avis par course, et jamais deux envois en même temps
        guard canReport(d), let info = d.occupancy, vote(d) == nil, popup?.phase != .sending else { return }
        dismissTask?.cancel()
        retryWith = (d, level)
        popup = Popup(key: key, level: level, phase: .sending)
        Task {
            do {
                let o = try await Api.shared.reportOccupancy(
                    operator: d.train.operator_, ref: d.train.ref, date: d.train.serviceDate,
                    stopId: info.stopId, level: level, clientId: clientId()
                )
                remember(key, level)
                fresh[key] = Fresh(base: d.occupancy?.value, value: o)
                retryWith = nil
                setPhase(.sent, for: key)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                UIAccessibility.post(notification: .announcement, argument: t("occupancy.thanks"))
                dismissTask = Task {
                    try? await Task.sleep(nanoseconds: 2_600_000_000)
                    if !Task.isCancelled, popup?.key == key, popup?.phase == .sent { popup = nil }
                }
            } catch {
                let code = (error as? ApiError)?.code ?? "error"
                // Départ déjà « fermé » côté serveur : inutile de réessayer
                if code == "report_closed" { retryWith = nil }
                setPhase(.failed(code: code), for: key)
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                UIAccessibility.post(notification: .announcement, argument: Self.message(code))
            }
        }
    }

    var canRetry: Bool {
        guard case .failed(let code) = popup?.phase else { return false }
        return retryWith != nil && code != "rate_limited"
    }

    func retry() {
        guard canRetry, let r = retryWith else { return }
        report(r.d, level: r.level)
    }

    /// Ferme le popup (pas pendant l'envoi : la réponse doit pouvoir s'afficher)
    func dismiss() {
        guard popup?.phase != .sending else { return }
        dismissTask?.cancel()
        popup = nil
        retryWith = nil
    }

    static func message(_ code: String) -> String {
        switch code {
        case "rate_limited": return t("occupancy.rateLimited")
        case "report_closed": return t("app.occupancy.closed")
        case "network": return t("app.occupancy.offline")
        default: return t("occupancy.error")
        }
    }

    private func setPhase(_ phase: Phase, for key: String) {
        guard popup?.key == key else { return }
        popup?.phase = phase
    }

    private func remember(_ key: String, _ level: String) {
        votes = Array((votes.filter { $0.key != key } + [Vote(key: key, level: level)]).suffix(Self.maxVotes))
        if let data = try? JSONEncoder().encode(votes) { defaults.set(data, forKey: Self.votesKey) }
    }

    /// Identifiant aléatoire de l'appareil pour les signalements (le serveur n'en garde qu'une empreinte)
    private func clientId() -> String {
        if let id = defaults.string(forKey: Self.clientKey) { return id }
        let id = UUID().uuidString.lowercased()
        defaults.set(id, forKey: Self.clientKey)
        return id
    }
}

/// Trois choix d'affluence ; une fois l'avis donné, le choix reste surligné et les boutons se figent.
struct OccupancyReportPanel: View {
    let d: TrainDetailResponse
    private var reporter: OccupancyReporter { .shared }

    private static let choices = [("low", "choiceLow"), ("medium", "choiceMedium"), ("high", "choiceHigh")]

    var body: some View {
        let mine = reporter.vote(d)
        let busy = reporter.isSending(d)
        VStack(alignment: .leading, spacing: 8) {
            Text(t(mine != nil ? "occupancy.thanks" : "occupancy.ask"))
                .font(T.small).foregroundStyle(C.text)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                ForEach(Self.choices.indices, id: \.self) { i in
                    let level = Self.choices[i].0, label = Self.choices[i].1
                    let selected = mine == level
                    Button {
                        reporter.report(d, level: level)
                    } label: {
                        VStack(spacing: 4) {
                            OccupancyGauge(o: Occupancy(level: level, source: "reports"), size: 16)
                            Text(t("occupancy.\(label)")).font(lf(13, 600)).foregroundStyle(C.text)
                                .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.85)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(selected ? C.violet.opacity(0.14) : C.surface, in: square2)
                        .overlay(square2.stroke(selected ? C.violet : C.line, lineWidth: selected ? 2 : 1))
                        .contentShape(square2)
                        .opacity(mine != nil && !selected ? 0.45 : 1)
                    }
                    .buttonStyle(.plain)
                    .disabled(mine != nil || busy)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(t("occupancy.\(label)"))
                    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                }
            }
        }
    }
}

extension View {
    /// Popup de confirmation d'un signalement d'affluence, posé au-dessus de l'écran
    func occupancyPopup() -> some View { modifier(OccupancyPopupHost()) }
}

private struct OccupancyPopupHost: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var reporter: OccupancyReporter { .shared }

    func body(content: Content) -> some View {
        content.overlay {
            ZStack {
                if let p = reporter.popup {
                    C.bg.opacity(0.55)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture { reporter.dismiss() }
                        .transition(.opacity)
                        .accessibilityHidden(true)
                    OccupancyPopup(popup: p)
                        // Ressort et fondu ; Réduire les animations : fondu seul
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.85).combined(with: .opacity))
                        .zIndex(1)
                }
            }
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 0.78), value: reporter.popup)
        }
    }
}

private struct OccupancyPopup: View {
    let popup: OccupancyReporter.Popup
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var popped = false
    private var reporter: OccupancyReporter { .shared }

    var body: some View {
        VStack(spacing: 12) {
            switch popup.phase {
            case .sending:
                ProgressView().controlSize(.large).tint(C.violet).frame(height: 48)
                Text(t("app.occupancy.sending")).font(lf(16, 700)).foregroundStyle(C.text)
                    .multilineTextAlignment(.center)
                levelLine
            case .sent:
                LucideIcon(name: "circleCheck", size: 48, tint: C.ok)
                    .scaleEffect(popped || reduceMotion ? 1 : 0.4)
                    .opacity(popped || reduceMotion ? 1 : 0)
                    .onAppear {
                        guard !reduceMotion else { return }
                        withAnimation(.spring(response: 0.42, dampingFraction: 0.55).delay(0.05)) { popped = true }
                    }
                Text(t("app.occupancy.sent")).font(lf(17, 700)).foregroundStyle(C.text)
                Text(t("occupancy.thanks")).font(T.small).foregroundStyle(C.text2)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                levelLine
            case .failed(let code):
                LucideIcon(name: "triangleAlert", size: 44, tint: code == "rate_limited" ? C.late : C.cancel)
                Text(OccupancyReporter.message(code)).font(T.body).foregroundStyle(C.text)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    OutlineButton(title: t("app.occupancy.close")) { reporter.dismiss() }
                    if reporter.canRetry {
                        OutlineButton(title: t("app.occupancy.retry"), icon: "refreshCw") { reporter.retry() }
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(20)
        .frame(maxWidth: 300)
        .background(C.surface, in: square2)
        .overlay(square2.stroke(C.line, lineWidth: 1))
        .shadow(color: .black.opacity(0.28), radius: 24, y: 10)
        .padding(24)
        .contentShape(square2)
        .onTapGesture { if popup.phase == .sent { reporter.dismiss() } }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { reporter.dismiss() }
    }

    private var levelLine: some View {
        let label = popup.level == "low" ? "choiceLow" : popup.level == "medium" ? "choiceMedium" : "choiceHigh"
        return HStack(spacing: 8) {
            OccupancyGauge(o: Occupancy(level: popup.level, source: "reports"), size: 16)
            Text(t("app.occupancy.yours", ["level": t("occupancy.\(label)")])).font(T.tiny).foregroundStyle(C.text2)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(C.surface2, in: square2)
    }
}
