import SwiftUI
import UIKit
import CoreText

/// Charte graphique linigo v1.0 (globals.css du site), thème sombre.
enum C {
    static let yellow = Color(hex: 0xFFE45C)
    static let violet = Color(hex: 0xB6A6FF)
    static let bg = Color(hex: 0x0E1013)
    static let surface = Color(hex: 0x191D23)
    static let surface2 = Color(hex: 0x20252D)
    static let line = Color(hex: 0x2C323B)
    static let text = Color(hex: 0xF4F5F7)
    static let text2 = Color(hex: 0xAEB8C4)
    static let onYellow = Color(hex: 0x0E1013)
    static let ok = Color(hex: 0x7EE2A8)
    static let late = Color(hex: 0xFFB27A)
    static let cancel = Color(hex: 0xFF8F8F)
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
    /// Fond et filet 1 pt de la charte (encarts)
    func card(_ bg: Color = C.surface, border: Color = C.line) -> some View {
        background(bg, in: square2).overlay(square2.stroke(border, lineWidth: 1))
    }
}
