import SwiftUI
import UIKit
import CoreText

/// Charte graphique linigo v1.0 (globals.css du site, Theme.kt d'Android) : sombre par défaut, clair au choix.
/// Chaque couleur suit le thème de la fenêtre (réglage de l'app ou de l'appareil).
enum C {
    static let yellow = dyn(0xFFE45C, 0xFFE45C)
    static let violet = dyn(0xB6A6FF, 0x654CC4)
    static let bg = dyn(0x0E1013, 0xF5F7F9)
    static let surface = dyn(0x191D23, 0xFFFFFF)
    static let surface2 = dyn(0x20252D, 0xEEF1F4)
    static let line = dyn(0x2C323B, 0xD9DEE5)
    static let text = dyn(0xF4F5F7, 0x18212B)
    static let text2 = dyn(0xAEB8C4, 0x546170)
    static let onYellow = dyn(0x0E1013, 0x18212B)
    static let ok = dyn(0x7EE2A8, 0x1E7A46)
    static let late = dyn(0xFFB27A, 0xA63F08)
    static let cancel = dyn(0xFF8F8F, 0xB42318)

    /// Couleur UIKit qui change avec le thème
    static func ui(_ dark: UInt32, _ light: UInt32) -> UIColor {
        UIColor { $0.userInterfaceStyle == .light ? UIColor(rgb: light) : UIColor(rgb: dark) }
    }

    private static func dyn(_ dark: UInt32, _ light: UInt32) -> Color { Color(uiColor: ui(dark, light)) }
}

extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                  blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }
}

/// Thème choisi dans les réglages (ThemeChoice d'Android)
enum ThemeChoice: String, CaseIterable {
    case dark, light, system

    var style: UIUserInterfaceStyle {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return .unspecified
        }
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }

    /// Couleur « #RRGGBB » venant de l'API (couleur de ligne).
    init(api: String?, fallback: Color) {
        let h = (api ?? "").trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
        if h.count == 6, let v = UInt32(h, radix: 16) {
            self.init(hex: v)
        } else {
            self = fallback
        }
    }
}

/// Atkinson Hyperlegible Next, police variable (graisses 400 à 700 comme le site).
enum AppFont {
    private static let descriptor: CTFontDescriptor? = {
        guard let url = Bundle.main.url(forResource: "AtkinsonNext", withExtension: "ttf") else { return nil }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        guard let list = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] else { return nil }
        return list.first
    }()

    private static var cache: [String: Font] = [:]

    /// Police à la taille et à la graisse demandées (axe « wght » de la police variable)
    static func font(_ size: CGFloat, _ weight: Int) -> Font {
        let key = "\(size)-\(weight)"
        if let f = cache[key] { return f }
        let f: Font
        if let d = descriptor {
            let wght = NSNumber(value: 0x7767_6874 as UInt32) // « wght »
            let varied = CTFontDescriptorCreateCopyWithVariation(d, wght as CFNumber, CGFloat(weight))
            f = Font(CTFontCreateWithFontDescriptor(varied, size, nil))
        } else {
            f = .system(size: size, weight: weight >= 700 ? .bold : weight >= 600 ? .semibold : weight >= 500 ? .medium : .regular)
        }
        cache[key] = f
        return f
    }
}

/// Raccourci : police linigo (taille en points, graisse 400 à 900)
func lf(_ size: CGFloat, _ weight: Int = 400) -> Font { AppFont.font(size, weight) }

enum T {
    static let body = lf(16)
    static let row = lf(17, 500)
    static let small = lf(14)
    static let tiny = lf(13)
    static let countdown = lf(24, 700)
}

/// Coins droits : 2 pt au plus, comme sur le site.
let square2 = RoundedRectangle(cornerRadius: 2, style: .continuous)

extension View {
    /// Liquid Glass (iOS 26) pour la couche de navigation : boutons et panneaux posés sur la carte, boutons
    /// d'action. Jamais sur le contenu (départs, encarts) : il doit rester plat et lisible.
    /// Avant iOS 26 : l'encart plein de la charte (fond et filet 1 pt), même forme.
    /// tint : teinte du verre (bouton actif) ; fill : fond de secours (sinon la teinte, sinon C.surface)
    @ViewBuilder
    func glassSurface(radius: CGFloat = 2, tint: Color? = nil, fill: Color? = nil, interactive: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(iOS 26.0, *) {
            glassEffect(makeGlass(tint, interactive), in: shape)
        } else {
            background(fill ?? tint ?? C.surface, in: shape)
                .overlay(shape.stroke(fill == nil ? (tint ?? C.line) : C.line, lineWidth: 1))
        }
    }

    /// Fond et filet 1 pt de la charte (encarts)
    func card(_ bg: Color = C.surface, border: Color = C.line) -> some View {
        background(bg, in: square2).overlay(square2.stroke(border, lineWidth: 1))
    }
}

@available(iOS 26.0, *)
private func makeGlass(_ tint: Color?, _ interactive: Bool) -> Glass {
    var g = Glass.regular
    if let tint { g = g.tint(tint) }
    if interactive { g = g.interactive() }
    return g
}
