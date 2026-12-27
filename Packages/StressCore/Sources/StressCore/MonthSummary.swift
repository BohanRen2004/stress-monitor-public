import Foundation

/// One calendar month in days: how many were relaxed, a bit tense and tense.
public struct MonthSummary: Sendable, Equatable, Identifiable {
    public struct Day: Sendable, Equatable {
        public let day: Date
        public let averageScore: Double
        public var level: StressLevel { StressLevel(score: Int(averageScore.rounded())) }
    }

    /// Seven days of the month, counted from the 1st; the last one is shorter.
    public struct Week: Sendable, Equatable, Identifiable {
        public var id: Int { firstDay }
        /// Days of the month, 1...31.
        public let firstDay: Int
        public let lastDay: Int
        /// The days with readings.
        public let days: [Day]

        public var calmDays: Int { days.filter { $0.level == .low }.count }
        /// Nil without readings.
        public var level: StressLevel? {
            StressPatterns.mean(days.map(\.averageScore)).map { StressLevel(score: Int($0.rounded())) }
        }
    }

    public var id: Date { month }
    /// Start of the month.
    public let month: Date
    /// The days with readings, oldest first.
    public let days: [Day]
    /// Up to today in the current month.
    public let weeks: [Week]

    /// The mean of the month's days.
    public var level: StressLevel {
        StressLevel(score: Int((StressPatterns.mean(days.map(\.averageScore)) ?? 0).rounded()))
    }

    public func count(_ level: StressLevel) -> Int { days.filter { $0.level == level }.count }

    /// - Parameter scores: Scores of readings taken awake. Those outside the
    ///   month, or later than `now`, are ignored.
    /// - Returns: Nil when the month has no reading.
    public static func make(scores: [StressScore], monthOf date: Date, now: Date, calendar: Calendar = .current) -> MonthSummary? {
        guard let interval = calendar.dateInterval(of: .month, for: date) else { return nil }
        let inMonth = scores.filter { $0.date >= interval.start && $0.date < interval.end && $0.date <= now }
        guard !inMonth.isEmpty else { return nil }
        let byDay = Dictionary(grouping: inMonth) { calendar.startOfDay(for: $0.date) }
        let days = byDay.keys.sorted().compactMap { day in
            StressPatterns.mean(byDay[day]!.map { Double($0.value) }).map { Day(day: day, averageScore: $0) }
        }

        let length = calendar.range(of: .day, in: .month, for: date)?.count ?? 30
        let last = now < interval.end ? calendar.component(.day, from: now) : length
        let weeks = stride(from: 1, through: last, by: 7).map { first -> Week in
            let end = min(first + 6, last)
            return Week(firstDay: first, lastDay: end,
                        days: days.filter { (first...end).contains(calendar.component(.day, from: $0.day)) })
        }
        return MonthSummary(month: interval.start, days: days, weeks: weeks)
    }

    // MARK: This month against the last one

    public enum Change: String, Sendable { case calmer, same, tenser }

    public struct Comparison: Sendable, Equatable {
        /// The day of the month both are counted up to.
        public let throughDay: Int
        public let calmDays: Int
        public let previousCalmDays: Int
        public let change: Change
    }

    /// Each side needs this many days with readings.
    public static let minimumDays = 7
    /// A smaller difference in the share of relaxed days is no difference.
    public static let minimumShare = 0.1

    /// This month so far against the same days of `previous`. The verdict
    /// compares shares, so a week without the Watch does not look like stress.
    public func compared(with previous: MonthSummary, now: Date, calendar: Calendar = .current) -> Comparison? {
        let isCurrent = calendar.isDate(month, equalTo: now, toGranularity: .month)
        let through = isCurrent ? calendar.component(.day, from: now) : 31
        let earlier = previous.days.filter { calendar.component(.day, from: $0.day) <= through }
        guard days.count >= Self.minimumDays, earlier.count >= Self.minimumDays else { return nil }
        let calm = count(.low)
        let earlierCalm = earlier.filter { $0.level == .low }.count
        let difference = Double(calm) / Double(days.count) - Double(earlierCalm) / Double(earlier.count)
        let change: Change = difference >= Self.minimumShare ? .calmer : difference <= -Self.minimumShare ? .tenser : .same
        return Comparison(throughDay: through, calmDays: calm, previousCalmDays: earlierCalm, change: change)
    }
}
