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

    static func symbol(_ mode: String) -> String {
        switch mode {
        case "train": return "train.side.front.car"
        case "tram": return "tram.fill"
        case "metro": return "tram.fill.tunnel"
        default: return "bus.fill"
        }
    }
}

struct CompanionLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CompanionAttributes.self) { ctx in
            LockScreenView(a: ctx.attributes, s: ctx.state)
                .activityBackgroundTint(ctx.state.urgent ? W.yellow : W.bg)
                .activitySystemActionForegroundColor(ctx.state.urgent ? W.onYellow : W.text)
                .widgetURL(URL(string: ctx.attributes.url))
        } dynamicIsland: { ctx in
            let s = ctx.state, a = ctx.attributes
            let accent = s.urgent ? W.yellow : W.violet
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    LineBadge(a: a).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let r = s.remaining {
                        VStack(alignment: .trailing, spacing: 0) {
                            Text("\(r)").font(.system(size: 30, weight: .bold)).monospacedDigit().foregroundStyle(accent)
                                .contentTransition(.numericText(value: Double(r)))
                            Text(s.stopsText).font(.caption2).foregroundStyle(W.text2).lineLimit(1)
                        }
                        .padding(.trailing, 4)
                    } else if s.ended {
                        Image(systemName: "checkmark.circle.fill").font(.title).foregroundStyle(W.violet)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(s.title).font(.caption).foregroundStyle(W.text2).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(s.headline).font(.system(size: 17, weight: .bold)).foregroundStyle(s.urgent ? W.yellow : W.text)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        ProgressRow(s: s, accent: accent, track: W.surface2, text: W.text2)
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: W.symbol(a.mode)).foregroundStyle(accent)
            } compactTrailing: {
                Text(s.chip).font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundStyle(accent)
                    .lineLimit(1).minimumScaleFactor(0.6)
            } minimal: {
                if let r = s.remaining, !s.urgent {
                    Text("\(r)").font(.system(size: 14, weight: .bold)).foregroundStyle(accent)
                } else {
                    Image(systemName: s.urgent ? "bell.and.waves.left.and.right.fill" : W.symbol(a.mode)).foregroundStyle(accent)
                }
            }
            .widgetURL(URL(string: a.url))
            .keylineTint(accent)
        }
    }
}

/// Écran verrouillé : ligne, descente, prochain arrêt, arrêts restants et barre d'avancement
private struct LockScreenView: View {
    let a: CompanionAttributes
    let s: CompanionAttributes.ContentState

    var body: some View {
        let fg = s.urgent ? W.onYellow : W.text
        let fg2 = s.urgent ? W.onYellow.opacity(0.75) : W.text2
        let accent = s.urgent ? W.onYellow : W.violet
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                LineBadge(a: a)
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(fg2).lineLimit(1)
                    Text(s.headline).font(.system(size: 18, weight: .bold)).foregroundStyle(fg).lineLimit(2)
                }
                Spacer(minLength: 4)
                if let r = s.remaining {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("\(r)").font(.system(size: 34, weight: .bold)).monospacedDigit().foregroundStyle(accent)
                            .contentTransition(.numericText(value: Double(r)))
                        Text(s.stopsText).font(.caption2).foregroundStyle(fg2).lineLimit(1)
                    }
                } else if s.ended {
                    Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(W.violet)
                }
            }
            ProgressRow(s: s, accent: accent, track: s.urgent ? W.onYellow.opacity(0.2) : W.surface2, text: fg2)
        }
        .padding(16)
    }
}

/// Barre d'avancement et heure d'arrivée
private struct ProgressRow: View {
    let s: CompanionAttributes.ContentState
    let accent: Color
    let track: Color
    let text: Color

    var body: some View {
        HStack(spacing: 10) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(track)
                    Capsule().fill(accent).frame(width: max(6, geo.size.width * s.progress))
                }
            }
            .frame(height: 6)
            if let arr = s.arrival {
                HStack(spacing: 4) {
                    Image(systemName: "clock").font(.caption2)
                    Text(arr, style: .time).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                }
                .foregroundStyle(text)
                .fixedSize()
            }
        }
    }
}

/// Numéro de ligne aux couleurs de la ligne
private struct LineBadge: View {
    let a: CompanionAttributes

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: W.symbol(a.mode)).font(.system(size: 13, weight: .semibold))
            Text(a.lineShort).font(.system(size: 17, weight: .bold)).monospacedDigit().lineLimit(1)
        }
        .foregroundStyle(W.hex(a.lineText, W.text))
        .padding(.horizontal, 8)
        .frame(minWidth: 44, minHeight: 34)
        .background(W.hex(a.lineColor, W.surface2), in: RoundedRectangle(cornerRadius: 3))
    }
}
