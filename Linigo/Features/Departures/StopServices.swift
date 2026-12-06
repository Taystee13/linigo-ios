import SwiftUI

/// Services d'une gare, d'un arrêt ou d'un pôle, « l'essentiel d'abord » : le guichet et ses horaires,
/// puis l'accessibilité PMR (détail d'un toucher), puis les autres services en grille d'icônes,
/// toilettes, ascenseurs et Point Cash en tête.
struct StopServices: View {
    let groups: [StopServiceGroup]
    @State private var accessOpen = false

    /// Détail de l'accessibilité, dans l'ordre d'importance
    private static let access = ["platformHeight", "elevator", "wheelchairAssistance", "ramp", "escalator", "disabledParking", "inductionLoop"]
    /// Grille : les plus utiles d'abord
    private static let grid = ["toilets", "elevator", "cashMachine", "parking", "bikeParking", "blueBike", "taxi", "luggageLockers", "shops", "escalator"]

    private var kinds: Set<String> { Set(groups.flatMap { $0.kinds ?? [] }) }

    var body: some View {
        let k = kinds
        let gridKinds = Self.grid.filter { k.contains($0) }
        let accessKinds = Self.access.filter { k.contains($0) }
        let tickets = k.contains("ticketOffice") || k.contains("ticketMachines")
        if tickets || !accessKinds.isEmpty || !gridKinds.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(t("stopServices.title")).font(lf(20, 700)).foregroundStyle(C.text)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 4)
                if tickets { ticketCard(office: k.contains("ticketOffice"), machines: k.contains("ticketMachines")) }
                if !accessKinds.isEmpty { accessCard(accessKinds) }
                if !gridKinds.isEmpty {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                        ForEach(gridKinds, id: \.self) { tile($0) }
                    }
                    .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Guichet

    /// Billets : le guichet et ses horaires du jour, les automates en dessous ; seulement des automates : en grand
    private func ticketCard(office: Bool, machines: Bool) -> some View {
        let s: (title: String, subtitle: String?, open: Bool?) = office ? ticketStatus() : (t("app.services.machinesAvailable"), nil, nil)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                LucideIcon(name: office ? "ticketCheck" : "ticket", size: 26, tint: s.open == true ? C.ok : C.violet)
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.title).font(lf(17, 700)).foregroundStyle(s.open == true ? C.ok : C.text)
                    if let sub = s.subtitle { Text(sub).font(T.small).monospacedDigit().foregroundStyle(C.text2) }
                }
                Spacer(minLength: 0)
            }
            if office && machines {
                Rectangle().fill(C.line).frame(height: 1).padding(.leading, 38).padding(.vertical, 10)
                HStack(spacing: 12) {
                    LucideIcon(name: "ticket", size: 20, tint: C.violet).frame(width: 26)
                    Text(t("app.services.machinesAvailable")).font(T.small).foregroundStyle(C.text)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .accessibilityElement(children: .combine)
    }

    /// Ouvert maintenant ? D'après les horaires du jour (« 06:15–20:00 »), à l'heure de Bruxelles
    private func ticketStatus() -> (title: String, subtitle: String?, open: Bool?) {
        guard let hours = groups.compactMap(\.values).compactMap(\.ticketOfficeHours).first else {
            return (t("app.services.ticketOffice"), nil, nil)
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = BRUSSELS
        let now = Date()
        let i = (cal.component(.weekday, from: now) + 5) % 7 // lundi = 0
        let today = i < hours.count ? hours[i].trimmingCharacters(in: .whitespaces) : ""
        if today.isEmpty { return (t("app.services.ticketClosed"), t("app.services.closedToday"), false) }
        let parts = today.components(separatedBy: CharacterSet(charactersIn: "–-—")).map { $0.trimmingCharacters(in: .whitespaces) }
        func minutes(_ s: String) -> Int? {
            let hm = s.split(separator: ":").compactMap { Int($0) }
            return hm.count == 2 ? hm[0] * 60 + hm[1] : nil
        }
        let nowMin = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
        guard parts.count == 2, let a = minutes(parts[0]), let b = minutes(parts[1]) else {
            return (t("app.services.ticketOffice"), t("app.services.today", ["hours": today]), nil)
        }
        // Horaire du jour en entier : « 07:30 – 20:00 »
        let range = "\(parts[0]) – \(parts[1])"
        let open = nowMin >= a && nowMin < b
        return (t(open ? "app.services.ticketOpen" : "app.services.ticketClosed"), range, open)
    }

    // MARK: Accessibilité PMR

    private func accessCard(_ list: [String]) -> some View {
        let height = groups.compactMap(\.values).compactMap(\.platformHeightCm).first
        // Accès en fauteuil probable : quais hauts, ascenseurs ou rampe
        let good = (height ?? 0) >= 76 || list.contains("elevator") || list.contains("ramp")
        let summary = list.prefix(3).compactMap { shortAccess($0, height) }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.easeOut(duration: 0.2)) { accessOpen.toggle() } } label: {
                HStack(spacing: 12) {
                    LucideIcon(name: "accessibility", size: 26, tint: good ? C.ok : C.violet)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t("app.services.pmrTitle")).font(lf(17, 700)).foregroundStyle(good ? C.ok : C.text)
                        Text(summary.prefix(1).uppercased() + summary.dropFirst()).font(T.small).foregroundStyle(C.text2)
                    }
                    Spacer(minLength: 0)
                    LucideIcon(name: accessOpen ? "chevronUp" : "chevronDown", size: 18, tint: C.text2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(t(accessOpen ? "app.services.hide" : "app.services.details"))
            if accessOpen {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(list, id: \.self) { kind in
                        HStack(spacing: 10) {
                            if let icon = Self.icon(kind) {
                                LucideIcon(name: icon, size: 17, tint: C.violet)
                            } else {
                                EquipmentIcon(key: kind == "platformHeight" ? "level" : "pmr", size: 17)
                            }
                            Text(longLabel(kind)).font(T.small).foregroundStyle(C.text)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 8)
                        .overlay(alignment: .top) { Rectangle().fill(C.line).frame(height: 1) }
                    }
                }
                .padding(.top, 10)
                .transition(.opacity)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func shortAccess(_ kind: String, _ cm: Int?) -> String? {
        switch kind {
        case "platformHeight":
            guard let cm else { return nil }
            return t(cm >= 76 ? "app.services.platformHigh" : cm >= 55 ? "app.services.platformMid" : "app.services.platformLow")
        case "elevator": return t("app.services.elevator")
        case "wheelchairAssistance": return t("app.services.assistance")
        case "ramp": return t("app.services.ramp")
        case "escalator": return t("app.services.escalator")
        case "disabledParking": return t("app.services.disabledParking")
        case "inductionLoop": return t("app.services.inductionLoop")
        default: return nil
        }
    }

    /// Libellé complet du site (« Quais à hauteur (76 cm) »…)
    private func longLabel(_ kind: String) -> String {
        let v = groups.compactMap(\.values)
        switch kind {
        case "platformHeight":
            guard let cm = v.compactMap(\.platformHeightCm).first else { break }
            return t(cm >= 76 ? "stopServices.platformHigh" : cm >= 55 ? "stopServices.platformMid" : "stopServices.platformLow", ["cm": cm])
        case "disabledParking":
            return v.compactMap(\.disabledParkingSpots).first.map { t("stopServices.disabledParking", ["count": $0]) } ?? t("stopServices.disabledParkingSome")
        default: break
        }
        return t("stopServices.\(kind)")
    }

    // MARK: Grille

    private func tile(_ kind: String) -> some View {
        VStack(spacing: 4) {
            LucideIcon(name: Self.icon(kind) ?? "info", size: 22, tint: C.violet)
            Text(t("app.services.\(shortKey(kind))"))
                .font(lf(12, 600)).foregroundStyle(C.text)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, minHeight: 64)
        .padding(.horizontal, 2)
        .background(C.surface2, in: square2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(longLabel(kind))
    }

    private func shortKey(_ kind: String) -> String {
        switch kind {
        case "elevator": return "elevatorShort"
        case "escalator": return "escalatorShort"
        case "cashMachine": return "cash"
        default: return kind
        }
    }

    private static func icon(_ kind: String) -> String? {
        switch kind {
        case "ticketMachines": return "ticket"
        case "ticketOffice": return "ticketCheck"
        case "toilets": return "toilet"
        case "shops": return "store"
        case "cashMachine": return "banknote"
        case "parking": return "circleParking"
        case "bikeParking", "blueBike": return "bike"
        case "taxi": return "carTaxiFront"
        case "luggageLockers": return "luggage"
        case "elevator": return "arrowUpDown"
        case "escalator": return "chevronsUp"
        case "ramp": return "trendingUp"
        case "disabledParking": return "squareParking"
        case "inductionLoop": return "ear"
        default: return nil
        }
    }
}
