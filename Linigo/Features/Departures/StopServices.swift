import SwiftUI

/// Services sur place et accessibilité d'une gare, d'un arrêt ou d'un pôle (StopServices.kt d'Android,
/// stop-services.tsx du site) : guichets, distributeurs, toilettes, parking, ascenseurs…
struct StopServices: View {
    let groups: [StopServiceGroup]

    private static let access: Set<String> = ["platformHeight", "elevator", "escalator", "wheelchairAssistance", "ramp", "disabledParking", "inductionLoop"]

    var body: some View {
        let kinds = groups.flatMap { $0.kinds ?? [] }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if !kinds.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(t("stopServices.title")).font(lf(20, 700)).foregroundStyle(C.text)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 4).padding(.bottom, 2)
                section("stopServices.services", kinds.filter { !Self.access.contains($0) })
                section("stopServices.accessibility", kinds.filter { Self.access.contains($0) })
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func section(_ title: String, _ list: [String]) -> some View {
        if !list.isEmpty {
            Text(t(title)).font(lf(14, 600)).foregroundStyle(C.text).padding(.top, 10)
            FlowLayout(spacing: 8) {
                ForEach(list, id: \.self) { kind in
                    HStack(spacing: 8) {
                        if let name = Self.icon(kind) {
                            LucideIcon(name: name, size: 17, tint: C.violet)
                        } else {
                            EquipmentIcon(key: kind == "platformHeight" ? "level" : "pmr", size: 17)
                        }
                        Text(label(kind)).font(lf(14, 600)).foregroundStyle(C.text)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .frame(minHeight: 36)
                    .background(C.surface2, in: square2)
                }
            }
            .padding(.top, 6)
        }
    }

    /// Pictogrammes Lucide des services ; quais et PMR : pictogrammes d'équipement du site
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

    private var values: (height: Int?, spots: Int?, hours: [String]?) {
        let v = groups.compactMap(\.values)
        return (v.compactMap(\.platformHeightCm).first, v.compactMap(\.disabledParkingSpots).first, v.compactMap(\.ticketOfficeHours).first)
    }

    private func label(_ kind: String) -> String {
        let v = values
        switch kind {
        case "platformHeight":
            guard let cm = v.height else { break }
            return t(cm >= 76 ? "stopServices.platformHigh" : cm >= 55 ? "stopServices.platformMid" : "stopServices.platformLow", ["cm": cm])
        case "disabledParking":
            return v.spots.map { t("stopServices.disabledParking", ["count": $0]) } ?? t("stopServices.disabledParkingSome")
        case "ticketOffice":
            guard let hours = v.hours else { break }
            // Lundi = 0 … dimanche = 6, à l'heure de Bruxelles
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = BRUSSELS
            let i = (cal.component(.weekday, from: Date()) + 5) % 7
            let today = i < hours.count ? hours[i].trimmingCharacters(in: .whitespaces) : ""
            return today.isEmpty ? t("stopServices.ticketOfficeClosed") : t("stopServices.ticketOfficeToday", ["hours": today])
        default: break
        }
        return t("stopServices.\(kind)")
    }
}
