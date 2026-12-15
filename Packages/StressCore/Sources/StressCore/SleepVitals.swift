import Foundation

/// Overnight vital signs next to your own usual range, like the sleep vitals
/// of StressWatch or WHOOP's Health Monitor: HRV and heart rate while asleep,
/// breathing rate, blood oxygen and wrist temperature.
///
/// This only says whether last night was unusual for you. It is not a
/// medical range and does not say whether a value is healthy.
public enum VitalKind: String, Sendable, CaseIterable, Codable {
    case hrv
    case heartRate
    case respiratoryRate
    case oxygenSaturation
    case wristTemperature

    /// Half-width of the usual range at the least, so a very steady history
    /// does not flag tiny changes: ms, bpm, breaths/min, percentage points, °C.
    public var minimumHalfRange: Double {
        switch self {
        case .hrv: 6
        case .heartRate: 3
        case .respiratoryRate: 1
        case .oxygenSaturation: 2
        case .wristTemperature: 0.3
        }
    }
}

/// One value from Health with the time it covers, e.g. a blood oxygen
/// reading or a whole night's wrist temperature.
public struct VitalPoint: Sendable, Equatable {
    public let start: Date
    public let end: Date
    public let value: Double

    public init(start: Date, end: Date? = nil, value: Double) {
        self.start = start
        self.end = max(end ?? start, start)
        self.value = value
    }
}

public struct VitalReading: Sendable, Equatable, Identifiable {
    public enum Status: String, Sendable {
        case usual
        case above
        case below
        /// Fewer than `SleepVitalsAnalyzer.minimumNights` earlier nights to compare with.
        case learning
    }

    public var id: VitalKind { kind }

    public let kind: VitalKind
    /// Last night's value.
    public let value: Double
    /// Median of the earlier nights, and the edges of the usual range.
    public let usual: Double?
    public let usualLow: Double?
    public let usualHigh: Double?
    public let status: Status

    public var isUnusual: Bool { status == .above || status == .below }
    /// Value minus usual, e.g. +0.4 °C.
    public var deviation: Double? { usual.map { value - $0 } }
}

public enum SleepVitalsAnalyzer {
    /// Earlier nights needed before a usual range is shown.
    public static let minimumNights = 5
    /// Earlier nights the usual range looks back on, at most.
    public static let windowNights = 14
    /// Robust standard deviations from the median that still count as usual.
    public static let rangeWidth = 2.0
    /// Points this close outside a night still belong to it: Apple Watch
    /// writes the wrist temperature for a sleep with the sleep's own times,
    /// which may differ a little from the sleep stages.
    static let margin: TimeInterval = 30 * 60

    /// Mean of the points that overlap `night`, or nil without any.
    public static func nightlyValue(_ points: [VitalPoint], night: SleepNight) -> Double? {
        let start = night.start.addingTimeInterval(-margin)
        let end = night.end.addingTimeInterval(margin)
        let values = points.filter { $0.end >= start && $0.start <= end }.map(\.value)
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    /// Compares `tonight` with the values of earlier nights.
    public static func reading(kind: VitalKind, tonight: Double, earlier: [Double]) -> VitalReading {
        let history = Array(earlier.suffix(windowNights))
        guard history.count >= minimumNights,
              let median = Statistics.median(history),
              let spread = Statistics.robustSpread(history) else {
            return VitalReading(kind: kind, value: tonight, usual: nil, usualLow: nil, usualHigh: nil, status: .learning)
        }
        let half = max(rangeWidth * spread, kind.minimumHalfRange)
        let low = median - half
        let high = median + half
        let status: VitalReading.Status = tonight > high ? .above : tonight < low ? .below : .usual
        return VitalReading(kind: kind, value: tonight, usual: median, usualLow: low, usualHigh: high, status: status)
    }

    /// One reading per kind that has a value for `current`, in the order of
    /// `VitalKind.allCases`.
    ///
    /// - Parameters:
    ///   - current: The sleep to describe, usually last night's.
    ///   - earlierNights: Main sleeps before it, any order.
    ///   - points: The Health values of each kind, covering all those nights.
    public static func analyze(
        current: SleepNight,
        earlierNights: [SleepNight],
        points: [VitalKind: [VitalPoint]]
    ) -> [VitalReading] {
        let earlier = earlierNights.filter { $0.end < current.start }.sorted { $0.end < $1.end }
        return VitalKind.allCases.compactMap { kind in
            let series = points[kind] ?? []
            guard let tonight = nightlyValue(series, night: current) else { return nil }
            return reading(kind: kind, tonight: tonight, earlier: earlier.compactMap { nightlyValue(series, night: $0) })
        }
    }
}
