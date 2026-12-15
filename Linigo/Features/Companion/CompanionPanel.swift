import SwiftUI

/// Panneau du mode compagnon (companion.tsx du site, CompanionPanel d'Android), à la place du statut.
/// Compact : une seule rangée. À gauche le nombre d'arrêts restants (ou la flèche à pied, ou l'alerte),
/// au milieu le message utile et une ligne de détail, à droite « Quitter » ; fine barre d'avancement en bas.
/// Jaune quand il faut descendre, violet sinon.
struct CompanionPanel: View {
    let d: TrainDetailResponse
    var showStop = true
    private var session: CompanionSession { CompanionSession.shared }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let p = session.progress
        let alightIdx = session.alightIndex
        let alight = d.stops.indices.contains(alightIdx) ? d.stops[alightIdx] : nil
        let urgent = p.map { $0.phase == .nextIsYours || $0.phase == .getOffNow || $0.phase == .missed } ?? false
        let riding = p.map { $0.phase == .riding || $0.phase == .nextIsYours || $0.phase == .getOffNow } ?? false
        let fg = urgent ? C.onYellow : C.text
        let fg2 = urgent ? C.onYellow.opacity(0.8) : C.text2
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                badge(p, urgent: urgent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.headline(p, d, alight: alightIdx))
                        .font(lf(17, 700)).foregroundStyle(fg)
                        .lineLimit(2).minimumScaleFactor(0.85)
                        .contentTransition(.opacity)
                    HStack(spacing: 4) {
                        if session.noGps {
                            // Sans position : suivi par l'opérateur, moins précis (texte complet pour VoiceOver)
                            LucideIcon(name: "locateFixed", size: 13, tint: fg2)
                                .accessibilityLabel(t("app.companion.needLocation"))
                        }
                        Text(detail(p, alight: alight?.name ?? ""))
                            .font(lf(13)).foregroundStyle(fg2).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if showStop {
                    Button { session.stop() } label: {
                        LucideIcon(name: "x", size: 20, tint: fg)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(t("companion.stop"))
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)

            if let p, p.phase == .waiting {
                Button { session.confirmBoarded() } label: {
                    HStack(spacing: 6) {
                        LucideIcon(name: "circleCheck", size: 16, tint: C.violet)
                        Text(t("app.companion.boarded")).font(lf(14, 700)).foregroundStyle(C.violet)
                    }
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(C.violet.opacity(0.12), in: square2)
                    .contentShape(square2)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12).padding(.bottom, 10)
            }

            if let p, riding {
                // Avancement jusqu'à la descente, le long du bord bas
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(urgent ? C.onYellow.opacity(0.2) : C.surface2)
                        Rectangle().fill(urgent ? C.onYellow : C.violet)
                            .frame(width: geo.size.width * session.fraction(p, d, alight: alightIdx))
                    }
                }
                .frame(height: 3)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.4), value: p.remaining)
                .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(urgent ? C.yellow : C.surface, in: square2)
        .overlay(square2.stroke(urgent ? C.yellow : C.violet, lineWidth: 1))
        .clipShape(square2)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: urgent)
        .accessibilityElement(children: .contain)
    }

    /// Repère de gauche : arrêts restants en route, flèche vers l'arrêt à pied, alerte si l'arrêt est dépassé
    @ViewBuilder private func badge(_ p: CompanionProgress?, urgent: Bool) -> some View {
        let bg = urgent ? C.onYellow : C.violet
        let fg = urgent ? C.yellow : C.bg
        Group {
            switch p?.phase {
            case .riding?, .nextIsYours?, .getOffNow?:
                VStack(spacing: -2) {
                    Text("\(p?.remaining ?? 0)")
                        .font(lf(24, 700)).monospacedDigit()
                        .contentTransition(.numericText(value: Double(p?.remaining ?? 0)))
                    Text(t("app.companion.chipStops", ["count": p?.remaining ?? 0])
                        .replacingOccurrences(of: "\(p?.remaining ?? 0)", with: "").trimmingCharacters(in: .whitespaces))
                        .font(lf(10, 700)).lineLimit(1).minimumScaleFactor(0.7)
                }
                .foregroundStyle(fg)
            case .waiting?:
                LucideIcon(name: "navigation", size: 24, tint: fg)
                    // Le dessin de la flèche pointe vers le nord-est : 45° de moins
                    .rotationEffect(.degrees((p?.walkBearing ?? 0) - 45))
            case .missed?, .cancelled?:
                LucideIcon(name: "triangleAlert", size: 24, tint: fg)
            case .arrived?:
                LucideIcon(name: "circleCheck", size: 24, tint: fg)
            case nil:
                ProgressView().tint(fg)
            }
        }
        .frame(width: 52, height: 52)
        .background(bg, in: square2)
        .accessibilityHidden(true)
    }

    /// Une seule ligne de détail : la descente et l'arrivée en route, la marche avant de monter
    private func detail(_ p: CompanionProgress?, alight: String) -> String {
        guard let p else { return t("companion.alightAt", ["name": alight]) }
        switch p.phase {
        case .waiting:
            guard let m = p.walkMeters else { return t("companion.alightAt", ["name": alight]) }
            if m < 25 { return t("companion.walkThere") }
            return "\(Int((m / 10).rounded()) * 10) m · " + t("companion.walkMinutes", ["minutes": max(1, Int((m / 80).rounded()))])
        case .missed:
            return t("app.companion.missedHint")
        case .riding, .nextIsYours, .getOffNow:
            var parts = [t("companion.alightAt", ["name": alight])]
            if let s = p.secondsLeft { parts.append(t("companion.arrivalIn", ["minutes": s / 60])) }
            else if let a = p.arrival { parts.append(formatTime(a)) }
            return parts.joined(separator: " · ")
        default:
            return t("companion.alightAt", ["name": alight])
        }
    }
}
