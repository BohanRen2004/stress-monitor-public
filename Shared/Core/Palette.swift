import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The app's colors. Each one has a light and a dark variant, tuned so text
/// and thin strokes stay readable on both (plain system yellow, for example,
/// is too faint on white). The Watch is always dark and uses the dark values.
enum Palette {
    /// Brand accent: buttons, selected tab, links.
    static let accent = adaptive(light: 0x0D9488, dark: 0x2DD4BF)

    /// Good / low stress / recovered.
    static let good = adaptive(light: 0x16A34A, dark: 0x4ADE80)
    /// Middling / moderate stress.
    static let fair = adaptive(light: 0xD97706, dark: 0xFBBF24)
    /// Poor / high stress / low recovery.
    static let poor = adaptive(light: 0xE11D48, dark: 0xFB7185)

    static let strain = adaptive(light: 0x2563EB, dark: 0x60A5FA)
    static let sleep = adaptive(light: 0x7C3AED, dark: 0xA78BFA)
    static let heart = adaptive(light: 0xE11D48, dark: 0xFB7185)
    static let calm = adaptive(light: 0x0891B2, dark: 0x22D3EE)

    /// Screen background behind the cards.
    static let background = adaptive(light: 0xF2F4F7, dark: 0x090C10)
    /// Card surface.
    static let surface = adaptive(light: 0xFFFFFF, dark: 0x141920)
    /// Inset areas inside a card (tiles, tracks).
    static let inset = adaptive(light: 0xF1F3F6, dark: 0x1E252E)
    /// Unfilled part of a ring, meter or bar.
    static let track = adaptive(light: 0xE4E7EC, dark: 0x262E38)
    /// Thin border around cards in dark mode.
    static let hairline = adaptive(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0, darkAlpha: 0.06)

    static func adaptive(light: UInt32, dark: UInt32, lightAlpha: Double = 1, darkAlpha: Double = 1) -> Color {
        #if os(iOS)
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(rgb: dark, alpha: darkAlpha)
                : UIColor(rgb: light, alpha: lightAlpha)
        })
        #else
        Color(rgb: dark, alpha: darkAlpha)
        #endif
    }
}

#if os(iOS)
private extension UIColor {
    convenience init(rgb: UInt32, alpha: Double) {
        self.init(red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                  blue: CGFloat(rgb & 0xFF) / 255, alpha: alpha)
    }
}
#else
private extension Color {
    init(rgb: UInt32, alpha: Double) {
        self.init(red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255,
                  blue: Double(rgb & 0xFF) / 255, opacity: alpha)
    }
}
#endif
