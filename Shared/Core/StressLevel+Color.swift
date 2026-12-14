import StressCore
import SwiftUI

extension StressLevel {
    /// The level as a feeling, for headlines on iPhone and Watch.
    var feeling: String {
        switch self {
        case .low: tr("Calm")
        case .moderate: tr("Some stress")
        case .high: tr("Stress is high")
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

    /// Red → amber → green, matching the recovery zones (higher is better).
    static let recovery = Gradient(stops: [
        .init(color: Palette.poor, location: 0),
        .init(color: Palette.fair, location: 0.45),
        .init(color: Palette.good, location: 0.8),
    ])
}
