import Foundation

/// A rough, lifestyle-based "body age": your real age moved up or down by
/// fitness and habit markers. It is a motivational estimate, not a medical
/// measurement. Rules (each clamped, total clamped to ±10 years):
///
/// - Resting heart rate: +0.3 years per bpm above 60, −0.3 below (±4)
/// - VO2 max vs. a rough norm for your age and sex: −0.4 years per ml/kg/min above (±5)
/// - Daily steps: ≥10k −1, ≥7.5k −0.5, <5k +1, <3k +2
/// - Sleep: <6 h +1.5, <7 h +0.5, >9.5 h +0.5
public struct BodyAgeEstimate: Sendable, Equatable {
    public struct Factor: Sendable, Equatable {
        public let name: String
        /// Positive makes the body older.
        public let years: Double
    }

    public let chronologicalAge: Int
    public let bodyAge: Double
    public let factors: [Factor]
}

public struct BodyAgeInputs: Sendable {
    public var age: Int
    public var isFemale: Bool?
    public var restingHR: Double?
    public var vo2Max: Double?
    public var averageDailySteps: Double?
    public var averageSleepHours: Double?

    public init(age: Int, isFemale: Bool? = nil, restingHR: Double? = nil, vo2Max: Double? = nil,
                averageDailySteps: Double? = nil, averageSleepHours: Double? = nil) {
        self.age = age
        self.isFemale = isFemale
        self.restingHR = restingHR
        self.vo2Max = vo2Max
        self.averageDailySteps = averageDailySteps
        self.averageSleepHours = averageSleepHours
    }
}

public enum BodyAgeEstimator {
    /// `nil` when none of the markers is available.
    public static func estimate(_ inputs: BodyAgeInputs) -> BodyAgeEstimate? {
        func clamp(_ value: Double, _ limit: Double) -> Double { min(max(value, -limit), limit) }
        var factors: [BodyAgeEstimate.Factor] = []

        if let rhr = inputs.restingHR {
            factors.append(.init(name: "Resting heart rate", years: clamp(0.3 * (rhr - 60), 4)))
        }
        if let vo2 = inputs.vo2Max {
            let norm = (inputs.isFemale == true ? 39.0 : 45.0) - 0.3 * Double(inputs.age - 25)
            factors.append(.init(name: "Cardio fitness (VO2 max)", years: clamp(-0.4 * (vo2 - norm), 5)))
        }
        if let steps = inputs.averageDailySteps {
            let years: Double = switch steps {
            case 10_000...: -1
            case 7_500...: -0.5
            case ..<3_000: 2
            case ..<5_000: 1
            default: 0
            }
            factors.append(.init(name: "Daily steps", years: years))
        }
        if let hours = inputs.averageSleepHours {
            let years: Double = switch hours {
            case ..<6: 1.5
            case ..<7: 0.5
            case 9.5...: 0.5
            default: 0
            }
            factors.append(.init(name: "Sleep", years: years))
        }

        guard !factors.isEmpty else { return nil }
        let delta = clamp(factors.map(\.years).reduce(0, +), 10)
        return BodyAgeEstimate(
            chronologicalAge: inputs.age,
            bodyAge: ((Double(inputs.age) + delta) * 10).rounded() / 10,
            factors: factors
        )
    }
}
