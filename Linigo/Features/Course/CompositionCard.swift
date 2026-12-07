import SwiftUI

/* ── Composition (CompositionCard de train-view.tsx, CourseCards.kt d'Android) ── */

private let EQUIPMENT: [(String, String, String)] = [
    ("heating", "heating", "heating"), ("airConditioning", "ac", "ac"), ("powerSockets", "plug", "sockets"),
    ("usbPorts", "usb", "usb"), ("wifi", "wifi", "wifi"), ("passengerInfoScreens", "screen", "infoScreens"),
    ("toilets", "wc", "toilets"), ("accessibleToilet", "wc-pmr", "accessibleToilet"), ("luggage", "luggage", "luggage"),
    ("strollers", "strollers", "strollers"),
]

/// Encart du véhicule : dessin du matériel, nom, équipements, affluence toujours à droite.
struct CompositionCard: View {
    let d: TrainDetailResponse

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let comp = d.composition {
                // Dessin seulement pour une composition SNCB (iRail) ou un véhicule qui a son propre dessin
                let ill = Illustrations.shared.render(comp).flatMap { comp.source == "irail" || $0.kind == "drawing" ? $0 : nil }
                if let ill { TrainIllustration(r: ill) }
                let names = modelNames(comp)
                if !names.isEmpty || comp.estimated == true {
                    HStack {
                        Text(names.joined(separator: " · ")).font(lf(12)).foregroundStyle(C.text2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if comp.estimated == true {
                            Text(t("composition.probableVehicle")).font(lf(12, 600)).foregroundStyle(C.violet)
                        }
                    }
                }
                ChipsWithOccupancy(d: d) { chips(comp, above: ill?.shownAbove ?? []) }
                    .padding(.top, 12)
            } else {
                // Véhicule pas encore connu : une ligne de texte, l'affluence toujours à droite
                ChipsWithOccupancy(d: d) {
                    HStack(spacing: 10) {
                        LucideIcon(name: Lucide.mode(d.train.mode), size: 22, tint: C.text2)
                        Text(t(d.train.mode == Mode.train ? "train.compositionPending" : "app.course.vehiclePending"))
                            .font(T.small).foregroundStyle(C.text2)
                    }
                    .frame(minHeight: 48)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func modelNames(_ comp: TrainComposition) -> [String] {
        var out: [String] = []
        for u in comp.units ?? [] {
            guard let full = u["model"]?["name"]?.string else { continue }
            var n = full.components(separatedBy: " — ").first ?? full
            if u["model"]?["kind"]?.string == "multiple-unit", n.range(of: "^[A-Z]{2}[0-9]", options: .regularExpression) != nil {
                n = "Automotrice \(n)"
            }
            if !out.contains(n) { out.append(n) }
        }
        return out
    }

    @ViewBuilder private func chips(_ comp: TrainComposition, above: Set<String>) -> some View {
        let summary = comp.summary ?? [:]
        let toiletsAbove = above.contains("wc") || above.contains("wc-pmr")
        let acc = summary["accessibleToilet"]
        if comp.source == "irail", let len = comp.lengthMeters {
            Chip(label: "\(Int(len)) m") {
                ChipValue(text: "\(Int(len)) m")
                EquipmentIcon(key: "train", size: 22)
            }
        }
        ForEach(EQUIPMENT.indices, id: \.self) { i in
            let key = EQUIPMENT[i].0, icon = EQUIPMENT[i].1, label = EQUIPMENT[i].2
            let v = summary[key]
            let skip = (v != "all" && v != "some")
                || (key == "toilets" && (acc == "all" || acc == "some"))
                || (toiletsAbove && (key == "toilets" || key == "accessibleToilet"))
                || (above.contains("luggage") && key == "luggage")
                || (above.contains("strollers") && key == "strollers")
            if !skip {
                let located = key == "toilets" || key == "accessibleToilet" || key == "luggage"
                let partial = v == "some" && !located
                let text = t("composition.\(label)")
                Chip(label: partial ? "\(text) (\(t("composition.some")))" : text) {
                    EquipmentIcon(key: icon, size: 22)
                    if partial { Text("*").font(T.tiny).foregroundStyle(C.text2) }
                }
            }
        }
        if !above.contains("pmr") && (comp.wheelchairArea == "all" || comp.wheelchairArea == "some") {
            Chip(label: comp.wheelchairSpaces.map { t("composition.wheelchair", ["count": $0]) } ?? t("composition.wheelchairArea")) {
                if let n = comp.wheelchairSpaces { ChipValue(text: "\(n)") }
                EquipmentIcon(key: "pmr", size: 22)
            }
        }
        if !above.contains("bike") && (comp.bikeArea == "all" || comp.bikeArea == "some") {
            Chip(label: comp.bikeSpaces.map { t("composition.bikes", ["count": $0]) } ?? t("composition.bikeArea")) {
                if let n = comp.bikeSpaces { ChipValue(text: "\(n)") }
                EquipmentIcon(key: "bike", size: 22)
            }
        }
    }
}

/// Bus de remplacement SNCB : dessin du car seulement.
struct ReplacementBusCard: View {
    let d: TrainDetailResponse

    var body: some View {
        VStack(spacing: 0) {
            if let svg = Illustrations.shared.replacementBus() { SvgImage(svg: svg, scale: vehicleScale(Illustrations.size(svg).height)) }
            Text(t("train.replacementBus")).font(lf(13, 700)).foregroundStyle(C.bg)
                .padding(.horizontal, 10).padding(.vertical, 4).background(C.violet)
                .padding(.top, 8)
            ChipsWithOccupancy(d: d) { EmptyView() }.padding(.top, 12)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .card()
    }
}

private struct Chip<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 8) { content }
            .padding(.horizontal, 11)
            .frame(minHeight: 48)
            .background(C.surface2, in: square2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
    }
}

private struct ChipValue: View {
    let text: String
    var body: some View { Text(text).font(lf(17, 700)).monospacedDigit().foregroundStyle(C.text2) }
}

/// Pastilles d'équipement à gauche (passent à la ligne si besoin) et affluence toujours à droite.
/// Un toucher sur l'affluence ouvre le signalement (bus, tram, métro du jour), comme sur Android.
struct ChipsWithOccupancy<Content: View>: View {
    let d: TrainDetailResponse
    @ViewBuilder let chips: Content
    @State private var reporting = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var reporter: OccupancyReporter { .shared }

    var body: some View {
        // Une fois l'avis envoyé, la pastille n'ouvre plus rien : le panneau se replie
        let voted = reporter.vote(d) != nil
        let canReport = reporter.canReport(d) && !voted
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 6) {
                FlowLayout(spacing: 6) { chips }
                    .frame(maxWidth: .infinity, alignment: .leading)
                OccupancyChip(value: reporter.value(d), expanded: reporting, onTap: canReport ? {
                    withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .snappy(duration: 0.28)) { reporting.toggle() }
                } : nil)
            }
            if reporting && canReport {
                OccupancyReportPanel(d: d)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .snappy(duration: 0.28), value: voted)
        .onChange(of: voted) { _, v in if v { reporting = false } }
    }
}

/// Jauge d'affluence : trois silhouettes, colorées selon le niveau.
struct OccupancyGauge: View {
    let o: Occupancy
    var size: CGFloat = 18

    var body: some View {
        let filled = o.level == "low" ? 1 : o.level == "medium" ? 2 : 3
        let tone = o.level == "low" ? C.ok : o.level == "medium" ? C.late : C.cancel
        HStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { i in
                LucideIcon(name: "user", size: size, tint: tone).opacity(i < filled ? 1 : 0.25)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(t("occupancy.sr", ["level": t("occupancy.\(o.level)")]))
    }
}

/// Pastille d'affluence alignée sur les équipements ; touchable quand les voyageurs peuvent la signaler.
struct OccupancyChip: View {
    let value: Occupancy?
    var expanded = false
    var onTap: (() -> Void)? = nil

    var body: some View {
        if let onTap {
            Button(action: onTap) { chip }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityHint(t("occupancy.suggest"))
                .accessibilityAddTraits(.isButton)
        } else {
            chip
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
        }
    }

    private var label: String {
        value.map { t("occupancy.sr", ["level": t("occupancy.\($0.level)")]) } ?? t("occupancy.unknownShort")
    }

    private var chip: some View {
        HStack(spacing: 8) {
            if let value {
                OccupancyGauge(o: value)
            } else {
                LucideIcon(name: "users", size: 20, tint: C.text2)
                Text("?").font(lf(17, 700)).foregroundStyle(C.text2)
            }
            if onTap != nil {
                LucideIcon(name: "chevronDown", size: 14, tint: C.text2)
                    .rotationEffect(.degrees(expanded ? 180 : 0))
            }
        }
        .padding(.horizontal, 11)
        .frame(minHeight: 48)
        .background(C.surface2, in: square2)
        .overlay(square2.stroke(expanded ? C.violet : .clear, lineWidth: 1))
        .contentShape(square2)
    }
}

/// Disposition en lignes qui passent à la ligne quand la place manque (FlowRow d'Android).
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW {
                y += rowH + spacing
                x = 0
                rowH = 0
            }
            x += s.width + spacing
            rowH = max(rowH, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: subviews.isEmpty ? 0 : y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX {
                y += rowH + spacing
                x = bounds.minX
                rowH = 0
            }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}
