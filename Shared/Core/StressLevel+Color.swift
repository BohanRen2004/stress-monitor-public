import StressCore
import SwiftUI

extension StressLevel {
    /// The state as a headline.
    var headline: String {
        switch self {
        case .low: tr("You’re calm")
        case .moderate: tr("You’re a bit stressed")
        case .high: tr("You’re stressed")
        }
    }

    /// The state inside a sentence or after a colon: "usually a bit stressed".
    var phrase: String {
        switch self {
        case .low: tr("calm")
        case .moderate: tr("a bit stressed")
        case .high: tr("stressed")
        }
    }

    var color: Color {
        switch self {
        case .low: Palette.good
        case .moderate: Palette.fair
        case .high: Palette.poor
        }
    }
}

extension Gradient {
    /// Green → amber → red, matching the Low / Moderate / High bands.
    static let stress = Gradient(stops: [
        .init(color: Palette.good, location: 0),
        .init(color: Palette.good, location: 0.3),
        .init(color: Palette.fair, location: 0.55),
        .init(color: Palette.poor, location: 0.85),
    ])
}
