import Foundation

/// One HRV (SDNN) reading from HealthKit, in milliseconds.
public struct HRVSample: Sendable, Equatable, Hashable {
    /// When the measurement started.
    public let date: Date
    public let sdnnMs: Double
    /// Average heart rate while the reading was taken, when known.
    public let heartRate: Double?
    /// How long the measurement took, in seconds. Apple Watch used to write
    /// readings about a minute long; watchOS 27 writes five-minute ones.
    public let duration: TimeInterval

    public init(date: Date, sdnnMs: Double, heartRate: Double? = nil, duration: TimeInterval = 60) {
        self.date = date
        self.sdnnMs = sdnnMs
        self.heartRate = heartRate
        self.duration = max(0, duration)
    }

    /// When the measurement ended.
    public var end: Date { date.addingTimeInterval(duration) }
}

/// One resting heart rate value. Apple Watch writes roughly one per day.
public struct RestingHRSample: Sendable, Equatable, Hashable {
    public let date: Date
    public let bpm: Double

    public init(date: Date, bpm: Double) {
        self.date = date
        self.bpm = bpm
    }
}

public enum StressLevel: String, Sendable, CaseIterable, Codable {
    case low
    case moderate
    case high

    public init(score: Int) {
        switch score {
        case ..<40: self = .low
        case 40..<70: self = .moderate
        default: self = .high
        }
    }

    public var title: String {
        switch self {
        case .low: "Low"
        case .moderate: "Moderate"
        case .high: "High"
        }
    }
}

/// An estimated physiological stress score for a single HRV reading.
public struct StressScore: Sendable, Equatable, Identifiable {
    public var id: Date { date }

    public let date: Date
    /// 0...100. About 30 means "in line with your own baseline".
    public let value: Int
    public let level: StressLevel
    /// HRV reading that produced this score.
    public let hrvMs: Double
    /// Robust z-score of ln(HRV) vs. baseline. Negative = lower than usual.
    public let hrvZ: Double
    /// Robust z-score of resting HR vs. baseline. Positive = higher than usual.
    /// `nil` when no resting HR was available.
    public let restingHRZ: Double?
    /// Heart rate while the HRV reading was taken, and its robust z-score vs.
    /// your usual heart rate during readings. `nil` when unknown.
    public let heartRate: Double?
    public let heartRateZ: Double?

    /// HRV relative to baseline median, e.g. -0.25 means 25% below normal.
    public let hrvChangeFromBaseline: Double
}
