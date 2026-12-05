import SwiftUI

/// Panneau du mode compagnon (companion.tsx du site, CompanionPanel d'Android), à la place du statut :
/// jaune quand il faut descendre, violet sinon.
struct CompanionPanel: View {
    let d: TrainDetailResponse
    private var session: CompanionSession { CompanionSession.shared }

    var body: some View {
        let p = session.progress
        let alightIdx = session.alightIndex
        let alight = d.stops.indices.contains(alightIdx) ? d.stops[alightIdx] : nil
        let urgent = p.map { $0.phase == .nextIsYours || $0.phase == .getOffNow || $0.phase == .missed } ?? false
        let fg = urgent ? C.onYellow : C.text
        let fg2 = urgent ? C.onYellow : C.text2
        VStack(alignment: .leading, spacing: 0) {
            Text(t("companion.alightAt", ["name": alight?.name ?? ""])).font(lf(14, 600)).foregroundStyle(fg2)
            Text(session.headline(p, d, alight: alightIdx))
                .font(lf(22, 700)).foregroundStyle(fg)
                .padding(.top, 2)
                .contentTransition(.opacity)

            if let p, p.phase == .riding || p.phase == .nextIsYours || p.phase == .getOffNow {
                HStack(alignment: .bottom, spacing: 8) {
                    Text("\(p.remaining)")
                        .font(lf(44, 700)).monospacedDigit()
                        .foregroundStyle(urgent ? C.onYellow : C.violet)
                        .contentTransition(.numericText(value: Double(p.remaining)))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(t("companion.stopsLeft", ["count": p.remaining])).font(lf(16, 600)).foregroundStyle(fg)
                        Text(details(p)).font(T.small).foregroundStyle(fg2)
                    }
                    .padding(.bottom, 6)
                }
                .padding(.top, 10)
                // Barre de progression jusqu'à la descente
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        square2.fill(urgent ? C.onYellow.opacity(0.2) : C.surface2)
                        square2.fill(urgent ? C.onYellow : C.violet)
                            .frame(width: geo.size.width * session.fraction(p, d, alight: alightIdx))
                    }
                }
                .frame(height: 6)
                .padding(.top, 10)
                .animation(.easeOut(duration: 0.4), value: p.remaining)
            }

            if let p, p.phase == .waiting {
                if let m = p.walkMeters {
                    HStack(spacing: 8) {
                        LucideIcon(name: "navigation", size: 22, tint: C.violet)
                            .rotationEffect(.degrees(p.walkBearing ?? 0))
                        Text(m < 25 ? t("companion.walkThere")
                             : t("app.companion.walkTo", ["meters": Int((m / 10).rounded()) * 10]) + " · "
                                + t("companion.walkMinutes", ["minutes": max(1, Int((m / 80).rounded()))]))
                            .font(T.body).foregroundStyle(C.text)
                    }
                    .padding(.top, 10)
                }
                OutlineButton(title: t("app.companion.boarded"), icon: "circleCheck") { session.confirmBoarded() }
                    .padding(.top, 10)
            }

            HStack(spacing: 6) {
                if p?.source == .phone { LucideIcon(name: "smartphone", size: 16, tint: fg2) }
                Text(t(p?.source == .phone ? "app.companion.sourcePhone" : "app.companion.sourceApi"))
                    .font(T.tiny).foregroundStyle(fg2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                OutlineButton(title: t("companion.stop"), icon: "x", fill: false) { session.stop() }
            }
            .padding(.top, 12)
            if session.noGps {
                Text(t("app.companion.needLocation")).font(T.tiny).foregroundStyle(fg2).padding(.top, 8)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(urgent ? C.yellow : C.surface, in: square2)
        .overlay(square2.stroke(urgent ? C.yellow : C.violet, lineWidth: 1))
        .animation(.easeOut(duration: 0.25), value: urgent)
        .accessibilityElement(children: .contain)
    }

    private func details(_ p: CompanionProgress) -> String {
        var parts: [String] = []
        if let s = p.secondsLeft { parts.append(t("companion.arrivalIn", ["minutes": s / 60])) }
        if let m = p.metersLeft { parts.append(distance(m)) }
        if let a = p.arrival { parts.append(formatTime(a)) }
        return parts.joined(separator: " · ")
    }

    /// « 850 m » sous le kilomètre, puis « 3,4 km » et « 35 km »
    private func distance(_ m: Double) -> String {
        if m < 1_000 { return "\(Int((m / 10).rounded()) * 10) m" }
        if m < 10_000 {
            let f = NumberFormatter()
            f.locale = Locale(identifier: appLang)
            f.minimumFractionDigits = 1
            f.maximumFractionDigits = 1
            return "\(f.string(from: NSNumber(value: m / 1_000)) ?? "") km"
        }
        return "\(Int((m / 1_000).rounded())) km"
    }
}
