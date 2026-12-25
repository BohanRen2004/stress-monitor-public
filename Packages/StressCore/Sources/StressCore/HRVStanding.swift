import Foundation

/// One HRV reading next to the range that is usual for this person.
///
/// The comparison uses the rounded numbers people see: a reading shown as 44
/// next to "usually 44 to 58" is never called lower than usual.
public struct HRVStanding: Sendable, Equatable {
    public enum Side: Sendable, Equatable {
        case lower, usual, higher
    }

    public let milliseconds: Int
    /// One robust standard deviation either side of the median: where about
    /// two thirds of this person's readings fall.
    public let usualRange: ClosedRange<Int>
    public let side: Side

    public init(hrvMs: Double, baseline: Baseline) {
        let range = Self.usualRange(baseline)
        milliseconds = Int(hrvMs.rounded())
        usualRange = range
        side = milliseconds < range.lowerBound ? .lower : milliseconds > range.upperBound ? .higher : .usual
    }

    public static func usualRange(_ baseline: Baseline) -> ClosedRange<Int> {
        let spread = abs(baseline.lnHRVSpread) * ReadingInsight.threshold
        return Int(exp(baseline.lnHRVMedian - spread).rounded())...Int(exp(baseline.lnHRVMedian + spread).rounded())
    }
}

/// The average HRV of one day; `averageMs` is nil without readings.
public struct HRVDay: Sendable, Equatable, Identifiable {
    public var id: Date { day }
    public let day: Date
    public let averageMs: Double?

    /// The `count` days before today, oldest first.
    /// - Parameter awake: Readings taken awake, so the days compare with a
    ///   reading taken now.
    public static func before(_ now: Date, count: Int, awake: [HRVSample], calendar: Calendar = .current) -> [HRVDay] {
        let today = calendar.startOfDay(for: now)
        let byDay = Dictionary(grouping: awake.filter { $0.sdnnMs > 0 }) { calendar.startOfDay(for: $0.date) }
        return (1...max(count, 1)).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let values = (byDay[day] ?? []).map(\.sdnnMs)
            return HRVDay(day: day, averageMs: values.isEmpty ? nil : values.reduce(0, +) / Double(values.count))
        }
    }
}
