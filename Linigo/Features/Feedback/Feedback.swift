import SwiftUI
import UIKit
import Observation

/* ── Retours de la bêta : « Signaler un problème ou une idée » (Feedback.kt d'Android) ── */

extension Notification.Name {
    /// Secousse du téléphone (geste natif `motionShake`)
    static let linigoShake = Notification.Name("linigo.shake")
}

/// La secousse arrive à la fenêtre (premier répondeur en dernier recours) : relayée à l'app
extension UIWindow {
    open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        super.motionEnded(motion, with: event)
        if motion == .motionShake { NotificationCenter.default.post(name: .linigoShake, object: nil) }
    }
}

/// Feuille « Signaler un problème ou une idée », ouverte en secouant le téléphone ou depuis Réglages.
/// La capture de l'écran courant est prise juste avant l'ouverture, montrée en aperçu et retirable ; l'envoi
/// part vers `POST /v1/feedback` avec la version de l'app, le modèle, la langue et l'écran ouvert.
@MainActor @Observable
final class FeedbackReporter {
    static let shared = FeedbackReporter()

    enum Phase: Equatable {
        case editing, sending, sent
        case failed(String)
    }

    struct Draft {
        let screenshot: UIImage?
        let screen: String
        let id = UUID()
    }

    private(set) var draft: Draft?
    private(set) var phase: Phase = .editing

    /// Écran ouvert (onglet ou page et ses paramètres), tenu à jour par RootView
    @ObservationIgnored var screen = "nearby"

    /// Capture l'écran courant puis ouvre la feuille (une seule à la fois)
    func open() {
        guard draft == nil else { return }
        phase = .editing
        draft = Draft(screenshot: Self.capture(), screen: screen)
    }

    func close() {
        guard phase != .sending else { return }
        draft = nil
        phase = .editing
    }

    func send(kind: String, message: String, email: String, withScreenshot: Bool) {
        guard let d = draft, phase != .sending else { return }
        phase = .sending
        let shot = withScreenshot ? d.screenshot.flatMap(Self.jpeg) : nil
        let mail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                try await Api.shared.sendFeedback(
                    kind: kind, message: message.trimmingCharacters(in: .whitespacesAndNewlines),
                    email: mail.isEmpty ? nil : mail, screen: d.screen,
                    osVersion: "iOS \(UIDevice.current.systemVersion)", screenshotJpeg: shot
                )
                phase = .sent
            } catch {
                phase = .failed((error as? ApiError)?.code ?? "error")
            }
        }
    }

    static func message(_ code: String) -> String {
        switch code {
        case "rate_limited": t("app.feedback.rateLimited")
        case "network": t("app.feedback.offline")
        case "invalid_email": t("app.feedback.emailInvalid")
        default: t("app.feedback.error")
        }
    }

    /// Nom d'une page envoyé avec un retour, mêmes noms que sur Android (« course date=… ref=IC538 stop=… »)
    static func screenName(_ r: Route) -> String {
        func join(_ base: String, _ args: [(String, Any?)]) -> String {
            let parts = args.compactMap { k, v -> String? in
                guard let v else { return nil }
                let s = "\(v)"
                return s.isEmpty ? nil : "\(k)=\(s)"
            }
            return ([base] + parts).joined(separator: " ")
        }
        switch r {
        case let .course(ref, date, stop): return join("course", [("date", date), ("ref", ref), ("stop", stop)])
        case let .stop(id, name): return join("stop", [("id", id), ("name", name)])
        case let .line(slug): return join("line", [("slug", slug)])
        case .journeys: return "journeys"
        case let .lines(query): return join("lines", [("q", query)])
        case .traffic: return "traffic"
        case .settings: return "settings"
        }
    }

    /// Fenêtre entière, feuilles ouvertes comprises, à 1 600 px de haut au plus
    private static func capture() -> UIImage? {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
        guard let window, window.bounds.width > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(window.screen.scale, 1600 / max(window.bounds.width, window.bounds.height))
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
    }

    /// JPEG, qualité réduite jusqu'à passer sous 1,5 Mo (l'API accepte 2 Mo)
    private static func jpeg(_ image: UIImage) -> Data? {
        var quality: CGFloat = 0.8
        while true {
            guard let data = image.jpegData(compressionQuality: quality) else { return nil }
            if data.count <= 1_500_000 || quality <= 0.3 { return data }
            quality -= 0.15
        }
    }
}

/// Feuille du bas : choix problème / idée, texte, e-mail facultatif, aperçu de la capture retirable, envoi
struct FeedbackSheet: View {
    let draft: FeedbackReporter.Draft
    private var reporter: FeedbackReporter { .shared }
    @State private var kind = "problem"
    @State private var message = ""
    @State private var email = ""
    @State private var withShot = true
    @FocusState private var focused: Bool

    private var emailOk: Bool {
        let e = email.trimmingCharacters(in: .whitespaces)
        return e.isEmpty || (e.contains("@") && !e.contains(" "))
    }
    private var sending: Bool { reporter.phase == .sending }

    var body: some View {
        ScrollView {
            if reporter.phase == .sent {
                sent
            } else {
                form
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .background(C.bg.ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(sending)
        .sensoryFeedback(trigger: reporter.phase) { _, new in
            switch new {
            case .sent: .success
            case .failed: .error
            default: nil
            }
        }
        .onChange(of: reporter.phase) { _, new in
            switch new {
            case .sent: UIAccessibility.post(notification: .announcement, argument: t("app.feedback.sent"))
            case let .failed(code): UIAccessibility.post(notification: .announcement, argument: FeedbackReporter.message(code))
            default: break
            }
        }
    }

    private var sent: some View {
        VStack(spacing: 12) {
            LucideIcon(name: "circleCheck", size: 52, tint: C.ok)
            Text(t("app.feedback.sent")).font(lf(19, 700)).foregroundStyle(C.text).multilineTextAlignment(.center)
            Text(t("app.feedback.sentDetail")).font(T.small).foregroundStyle(C.text2).multilineTextAlignment(.center)
            PrimaryButton(title: t("app.feedback.close")) { reporter.close() }.padding(.top, 8)
        }
        .padding(.horizontal, 16).padding(.vertical, 40)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            // En-tête à trait jaune, comme les autres panneaux
            Rectangle().fill(C.yellow).frame(height: 4).padding(.top, 20)
            Text(t("app.feedback.title")).font(lf(24, 700)).foregroundStyle(C.text)
                .accessibilityAddTraits(.isHeader).padding(.top, 10)
            Text(t("app.feedback.intro")).font(T.small).foregroundStyle(C.text2).padding(.top, 4)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                kindTile("problem", icon: "triangleAlert", label: t("app.feedback.kindProblem"))
                kindTile("idea", icon: "sparkles", label: t("app.feedback.kindIdea"))
            }
            .padding(.top, 16)

            TextField(
                "", text: $message,
                prompt: Text(t(kind == "problem" ? "app.feedback.placeholderProblem" : "app.feedback.placeholderIdea")).foregroundStyle(C.text2),
                axis: .vertical
            )
            .lineLimit(5...10)
            .font(lf(16)).foregroundStyle(C.text).tint(C.violet)
            .focused($focused)
            .padding(.horizontal, 12).padding(.vertical, 14)
            .frame(minHeight: 120, alignment: .topLeading)
            .card()
            .padding(.top, 12)
            .onChange(of: message) { _, v in if v.count > 4000 { message = String(v.prefix(4000)) } }

            TextField("", text: $email, prompt: Text(t("app.feedback.email")).foregroundStyle(C.text2))
                .keyboardType(.emailAddress).textContentType(.emailAddress)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .font(lf(16)).foregroundStyle(C.text).tint(C.violet)
                .padding(.horizontal, 12).frame(minHeight: 52)
                .card()
                .padding(.top, 8)
            if !emailOk {
                Text(t("app.feedback.emailInvalid")).font(T.small).foregroundStyle(C.cancel).padding(.top, 4)
            }

            // Capture prise avant l'ouverture : aperçu, retirable (et de nouveau jointe)
            if let shot = draft.screenshot {
                HStack(alignment: .top, spacing: 12) {
                    Image(uiImage: shot).resizable().scaledToFit()
                        .frame(width: 96)
                        .clipShape(shapeSm)
                        .overlay(shapeSm.stroke(C.line, lineWidth: 1))
                        .opacity(withShot ? 1 : 0.35)
                        .accessibilityLabel(t("app.feedback.screenshot"))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("app.feedback.screenshot")).font(lf(16, 600)).foregroundStyle(C.text)
                        if !withShot {
                            Text(t("app.feedback.screenshotRemoved")).font(T.small).foregroundStyle(C.text2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        OutlineButton(
                            title: t(withShot ? "app.feedback.screenshotRemove" : "app.feedback.screenshotAdd"),
                            icon: withShot ? "x" : "smartphone", fill: false
                        ) { if !sending { withShot.toggle() } }
                        .padding(.top, 8)
                    }
                }
                .padding(.top, 16)
            }

            Text(t("app.feedback.details")).font(T.tiny).foregroundStyle(C.text2).padding(.top, 16)
                .fixedSize(horizontal: false, vertical: true)

            if case let .failed(code) = reporter.phase {
                HStack(spacing: 8) {
                    LucideIcon(name: "triangleAlert", size: 18, tint: code == "rate_limited" ? C.late : C.cancel)
                    Text(FeedbackReporter.message(code)).font(T.small).foregroundStyle(C.text)
                }
                .padding(.top, 12)
            }

            HStack(spacing: 8) {
                OutlineButton(title: t("app.feedback.close"), fill: false) { reporter.close() }
                if sending {
                    HStack(spacing: 10) {
                        ProgressView().tint(C.violet)
                        Text(t("app.feedback.sending")).font(T.body).foregroundStyle(C.text)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48)
                } else {
                    let ready = !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && emailOk
                    PrimaryButton(
                        title: t(reporter.phase == .editing ? "app.feedback.send" : "app.feedback.retry"), icon: "mail"
                    ) {
                        focused = false
                        reporter.send(kind: kind, message: message, email: email, withScreenshot: withShot)
                    }
                    .disabled(!ready)
                    .opacity(ready ? 1 : 0.45)
                }
            }
            .padding(.top, 16)
        }
        .padding(.horizontal, 16).padding(.bottom, 24)
        .onAppear { withShot = draft.screenshot != nil }
    }

    private func kindTile(_ value: String, icon: String, label: String) -> some View {
        let on = kind == value
        return Button { kind = value } label: {
            HStack(spacing: 8) {
                LucideIcon(name: icon, size: 20, tint: on ? C.violet : C.text2)
                Text(label).font(lf(16, on ? 700 : 600)).foregroundStyle(C.text)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(on ? C.violet.opacity(0.14) : C.surface, in: shapeSm)
            .overlay(shapeSm.stroke(on ? C.violet : C.line, lineWidth: on ? 2 : 1))
            .contentShape(shapeSm)
        }
        .buttonStyle(.plain)
        .disabled(sending)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

extension View {
    /// Feuille « Signaler un problème ou une idée » et secousse du téléphone, posées sur les onglets
    func feedbackSheet() -> some View { modifier(FeedbackHost()) }
}

private struct FeedbackHost: ViewModifier {
    private var reporter: FeedbackReporter { .shared }
    private var settings: AppSettings { AppSettings.shared }

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .linigoShake)) { _ in
                if settings.shakeToReport { reporter.open() }
            }
            .sheet(isPresented: Binding(get: { reporter.draft != nil }, set: { if !$0 { reporter.close() } })) {
                if let d = reporter.draft {
                    FeedbackSheet(draft: d).id(d.id)
                }
            }
    }
}
