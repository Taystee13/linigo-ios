import SwiftUI

/// Statut temps réel, toujours doublé d'un texte explicite (departure-row.tsx).
func statusText(_ d: Departure) -> String {
    switch d.st {
    case Status.cancelled: return t("departures.cancelled")
    case Status.delayed: return t("departures.delay", ["minutes": Int((Double(d.delaySeconds ?? 0) / 60).rounded())])
    case Status.early: return t("departures.early")
    case Status.onTime: return t("departures.onTime")
    default: return t("departures.scheduled")
    }
}

/// Quai court : « Voie 1 », « Quai D », ou le mode quand on monte à un arrêt du pôle sans quai.
func shortPlatform(_ d: Departure) -> String? {
    if let p = d.platform { return t(d.mode == Mode.train ? "departures.platformTrain" : "departures.platformBus", ["code": p]) }
    if d.boardingStop != nil { return t("modes.\(d.mode)") }
    return nil
}

/// Écart en minutes entre l'heure prévue et l'heure estimée (négatif : en avance).
func delayMinutes(_ d: Departure) -> Int {
    guard d.estimatedTime != nil else { return 0 }
    return minutesBetween(d.scheduledTime, d.estimatedTime)
}

/// Une ligne de départ : mode, ligne, destination, heure et quai, compte à rebours.
struct DepartureRow: View {
    let d: Departure
    let now: Date
    let index: Int

    var body: some View {
        let cancelled = d.st == Status.cancelled
        let late = cancelled ? 0 : delayMinutes(d)
        HStack(spacing: 10) {
            ModeIcon(mode: d.mode)
            LineBadge(line: d.line)
            VStack(alignment: .leading, spacing: 2) {
                Text(d.headsign)
                    .font(T.row)
                    .foregroundStyle(C.text)
                    .strikethrough(cancelled)
                    .lineLimit(1)
                subtitle(cancelled: cancelled, late: late)
                    .font(T.small)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Countdown(d: d, now: now)
        }
        .padding(12)
        .background(index % 2 == 0 ? C.surface2.opacity(0.6) : .clear, in: shapeMd)
        .opacity(cancelled ? 0.75 : 1)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(spoken)
        .accessibilityHint(d.train != nil ? t("departures.openTrain") : "")
    }

    /// Une phrase pour VoiceOver : « TEC, ligne 12, vers Namur, dans 4 min, départ prévu 16:21, quai A, +2 min de retard »
    private var spoken: String {
        let iso = d.estimatedTime ?? d.scheduledTime
        let min = minutesUntil(iso, now: now)
        let when: String
        if d.st == Status.cancelled { when = "" }
        else if min <= 0 { when = t("departures.atPlatform") }
        else if min < 60 { when = "\(t("departures.srIn")) \(min) \(t("departures.min"))" }
        else { when = "" }
        var platform = shortPlatform(d) ?? ""
        if d.platformChanged == true, !platform.isEmpty { platform = "\(t("departures.platformChanged")), \(platform)" }
        return [
            t("departures.srLine", ["operator": operatorName(d.operator_)]) + " " + d.line.shortName,
            "\(t("departures.srTo")) \(d.headsign)", when,
            "\(t("departures.srDeparture")) \(formatTime(iso))", platform, statusText(d),
        ].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// Heure et quai ; en retard, l'heure réelle en orange avec l'écart (« 16:21 (+2) »)
    private func subtitle(cancelled: Bool, late: Int) -> Text {
        var head: Text
        if cancelled {
            head = Text(t("departures.cancelled")).foregroundColor(C.cancel).font(lf(14, 600))
        } else if late != 0 {
            head = Text("\(formatTime(d.estimatedTime)) (\(late > 0 ? "+" : "−")\(abs(late)))").foregroundColor(C.late).font(lf(14, 600))
        } else {
            head = Text(formatTime(d.scheduledTime)).foregroundColor(C.text2)
        }
        if let p = shortPlatform(d) {
            head = head + Text(" · ").foregroundColor(C.text2)
            if d.platformChanged == true {
                head = head + Text(" ⇄ \(p) ").foregroundColor(C.yellowText).font(lf(14, 700))
            } else {
                head = head + Text(p).foregroundColor(C.text2)
            }
        }
        return head
    }
}

/// Compte à rebours : minutes en grand, heure au-delà d'une heure, véhicule à quai à 0.
private struct Countdown: View {
    let d: Departure
    let now: Date

    var body: some View {
        Group {
            if d.st == Status.cancelled {
                Text("—").font(T.countdown).foregroundStyle(C.text2).padding(.trailing, 15)
            } else {
                let iso = d.estimatedTime ?? d.scheduledTime
                let min = minutesUntil(iso, now: now)
                let live = d.estimatedTime != nil && d.st != Status.scheduled
                if min == 0 {
                    ArrivingVehicle(mode: d.mode, size: 24)
                } else if min >= 60 {
                    HStack(alignment: .top, spacing: 1) {
                        Text(formatTime(iso)).font(T.countdown).monospacedDigit().foregroundStyle(C.violet)
                        liveSlot(live)
                    }
                } else {
                    VStack(spacing: 0) {
                        HStack(alignment: .top, spacing: 0) {
                            Text("\(min)")
                                .font(T.countdown)
                                .monospacedDigit()
                                .foregroundStyle(C.violet)
                                .contentTransition(.numericText(countsDown: true))
                                .animation(.easeOut(duration: 0.4), value: min)
                            liveSlot(live).offset(x: -1, y: -2)
                        }
                        Text(t("departures.min"))
                            .font(lf(13, 600))
                            .foregroundStyle(C.text2)
                            .padding(.trailing, 13)
                    }
                }
            }
        }
        .frame(minWidth: 56, alignment: .trailing)
    }

    /// Place des ondes du temps réel, gardée même sans elles : les chiffres restent alignés.
    @ViewBuilder private func liveSlot(_ live: Bool) -> some View {
        ZStack { if live { LiveIcon(size: 14) } }.frame(width: 14, height: 14)
    }
}
