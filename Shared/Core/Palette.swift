import SwiftUI
#if os(iOS)
import UIKit
#endif

/// How colors are made, and the level colors the watch face uses. The colors of
/// the screens and the character are in `Theme` and `Buddy`. The Watch is
/// always dark and uses the dark values.
enum Palette {
    /// Good / low stress / recovered.
    static let good = adaptive(light: 0x16A34A, dark: 0x4ADE80)
    /// Middling / moderate stress.
    static let fair = adaptive(light: 0xD97706, dark: 0xFBBF24)
    /// Poor / high stress / low recovery.
    static let poor = adaptive(light: 0xE11D48, dark: 0xFB7185)

    /// The same color in light and dark mode.
    static func fixed(_ rgb: UInt32) -> Color { adaptive(light: rgb, dark: rgb) }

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
