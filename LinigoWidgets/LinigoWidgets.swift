import SwiftUI
import WidgetKit
import ActivityKit

@main
struct LinigoWidgets: WidgetBundle {
    var body: some Widget {
        DeparturesWidget()
        CompanionLiveActivity()
    }
}

/// Couleurs de la charte linigo (thème sombre : la Live Activity a son propre fond)
private enum W {
    static let yellow = Color(red: 1, green: 0.894, blue: 0.361)
    static let violet = Color(red: 0.714, green: 0.651, blue: 1)
    static let bg = Color(red: 0.055, green: 0.063, blue: 0.075)
    static let surface2 = Color(red: 0.125, green: 0.145, blue: 0.176)
    static let text = Color(red: 0.957, green: 0.961, blue: 0.969)
    static let text2 = Color(red: 0.682, green: 0.722, blue: 0.769)
    static let onYellow = Color(red: 0.055, green: 0.063, blue: 0.075)

    static func hex(_ s: String?, _ fallback: Color) -> Color {
        let h = (s ?? "").replacingOccurrences(of: "#", with: "")
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return fallback }
        return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

struct CompanionLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CompanionAttributes.self) { ctx in
            LockScreenView(s: ctx.state)
                .activityBackgroundTint(ctx.state.urgent ? W.yellow : W.bg)
                .activitySystemActionForegroundColor(ctx.state.urgent ? W.onYellow : W.text)
                .widgetURL(URL(string: ctx.state.url))
        } dynamicIsland: { ctx in
            let s = ctx.state
            let accent = s.urgent ? W.yellow : W.violet
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    LineBadge(s: s).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Remaining(s: s, accent: accent, unit: W.text2).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(s.headline).font(.system(size: 16, weight: .bold)).foregroundStyle(s.urgent ? W.yellow : W.text)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Detail(s: s, color: W.text2)
                        Bar(progress: s.progress, accent: accent, track: W.surface2)
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                // Numéro de ligne seul, sans pictogramme
                LineBadge(s: s, compact: true)
            } compactTrailing: {
                Text(s.chip).font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundStyle(accent)
                    .lineLimit(1).minimumScaleFactor(0.6)
            } minimal: {
                if let r = s.remaining, !s.urgent {
                    Text("\(r)").font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundStyle(accent)
                } else {
                    Text(s.walking ? s.chip : s.lineShort).font(.system(size: 12, weight: .bold)).foregroundStyle(accent)
                        .lineLimit(1).minimumScaleFactor(0.5)
                }
            }
            .widgetURL(URL(string: s.url))
            .keylineTint(accent)
        }
    }
}

/// Écran verrouillé, compact comme l'encart de l'app : numéro de ligne, message, une ligne de détail,
/// arrêts restants à droite et fine barre d'avancement
private struct LockScreenView: View {
    let s: CompanionAttributes.ContentState

    var body: some View {
        let fg = s.urgent ? W.onYellow : W.text
        let fg2 = s.urgent ? W.onYellow.opacity(0.75) : W.text2
        let accent = s.urgent ? W.onYellow : W.violet
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                LineBadge(s: s)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.headline).font(.system(size: 17, weight: .bold)).foregroundStyle(fg)
                        .lineLimit(2).minimumScaleFactor(0.85)
                    Detail(s: s, color: fg2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Remaining(s: s, accent: accent, unit: fg2)
            }
            Bar(progress: s.progress, accent: accent, track: s.urgent ? W.onYellow.opacity(0.2) : W.surface2)
        }
        .padding(14)
    }
}

/// Une ligne : « Descente à Hannut · 16:42 »
private struct Detail: View {
    let s: CompanionAttributes.ContentState
    let color: Color

    var body: some View {
        Group {
            if let arr = s.arrival, !s.ended {
                Text(s.title) + Text(" · ") + Text(arr, style: .time)
            } else {
                Text(s.title)
            }
        }
        .font(.system(size: 13, weight: .medium)).monospacedDigit()
        .foregroundStyle(color)
        .lineLimit(1)
    }
}

/// Arrêts restants en grand (ou coche à l'arrivée)
private struct Remaining: View {
    let s: CompanionAttributes.ContentState
    let accent: Color
    let unit: Color

    var body: some View {
        if let r = s.remaining {
            VStack(alignment: .trailing, spacing: -2) {
                Text("\(r)").font(.system(size: 28, weight: .bold)).monospacedDigit().foregroundStyle(accent)
                    .contentTransition(.numericText(value: Double(r)))
                Text(s.stopsText).font(.system(size: 10, weight: .semibold)).foregroundStyle(unit).lineLimit(1)
            }
            .fixedSize()
        } else if s.walking {
            Image(systemName: "figure.walk").font(.title2).foregroundStyle(accent)
        } else if s.ended {
            Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(W.violet)
        }
    }
}

/// Fine barre d'avancement jusqu'à la descente
private struct Bar: View {
    let progress: Double
    let accent: Color
    let track: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(accent).frame(width: max(4, geo.size.width * progress))
            }
        }
        .frame(height: 4)
    }
}

/// Numéro de ligne aux couleurs de la ligne, sans pictogramme de mode
private struct LineBadge: View {
    let s: CompanionAttributes.ContentState
    var compact = false

    var body: some View {
        Group {
            if s.lineShort.isEmpty { Image(systemName: "figure.walk") } else { Text(s.lineShort) }
        }
            .font(.system(size: compact ? 13 : 18, weight: .bold)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.6)
            .foregroundStyle(W.hex(s.lineText, W.text))
            .padding(.horizontal, compact ? 5 : 8)
            .frame(minWidth: compact ? 24 : 46, minHeight: compact ? 20 : 36)
            .background(W.hex(s.lineColor, W.surface2), in: RoundedRectangle(cornerRadius: compact ? 2 : 3))
    }
}
