import Foundation

/// The last 7 days against the 7 before them, like the weekly reports of
/// WHOOP or StressWatch, but computed on the device from `DaySummary`s.
public struct WeeklyRecap: Equatable, Sendable {
    public struct Metric: Equatable, Sendable {
        /// Mean over the days that have a value; nil when none has.
        public let thisWeek: Double?
        public let lastWeek: Double?

        /// This week minus last week, when both are known.
        public var change: Double? {
            guard let thisWeek, let lastWeek else { return nil }
            return thisWeek - lastWeek
        }
    }

    public let recovery: Metric
    /// Hours asleep per night.
    public let sleepHours: Metric
    public let stress: Metric
    public let strain: Metric
    /// The day this week with the highest recovery, and with the highest average stress.
    public let bestRecoveryDay: Date?
    public let mostStressedDay: Date?
    /// Days this week with at least one of recovery, sleep or stress.
    public let daysWithData: Int

    /// Fewer days than this with data is not worth a recap.
    public static let minimumDays = 3

    /// - Parameter days: Oldest first, the last one today (as in `DailyReport.days`).
    public static func make(days: [DaySummary]) -> WeeklyRecap? {
        let thisWeek = Array(days.suffix(7))
        let lastWeek = Array(days.dropLast(7).suffix(7))

        func hasData(_ day: DaySummary) -> Bool {
            day.recovery != nil || day.sleep != nil || day.averageStress != nil
        }
        let daysWithData = thisWeek.filter(hasData).count
        guard daysWithData >= minimumDays else { return nil }

        func mean(_ week: [DaySummary], _ value: (DaySummary) -> Double?) -> Double? {
            let values = week.compactMap(value)
            return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
        func metric(_ value: @escaping (DaySummary) -> Double?) -> Metric {
            Metric(thisWeek: mean(thisWeek, value), lastWeek: lastWeek.contains(where: hasData) ? mean(lastWeek, value) : nil)
        }

        // Strain only counts days that have other data too, so an empty day
        // (watch off) does not pull the average down with a zero, and not
        // today, whose strain is still building up.
        let today = days.last?.day
        return WeeklyRecap(
            recovery: metric { $0.recovery.map { Double($0.value) } },
            sleepHours: metric { $0.sleep.map { $0.asleep / 3600 } },
            stress: metric { $0.averageStress },
            strain: metric { hasData($0) && $0.day != today ? $0.strain.value : nil },
            bestRecoveryDay: thisWeek.filter { $0.recovery != nil }.max { $0.recovery!.value < $1.recovery!.value }?.day,
            mostStressedDay: thisWeek.filter { $0.averageStress != nil }.max { $0.averageStress! < $1.averageStress! }?.day,
            daysWithData: daysWithData
        )
    }
}
