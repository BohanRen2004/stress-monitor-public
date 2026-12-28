import Foundation

/// Stress over the last weeks, hour by hour, like the trends page of
/// StressWatch: which hours of the day are usually tense or calm, how many
/// days were calm, and how daytime HRV and resting heart rate moved.
///
/// Everything is built from scores of readings taken awake, so a late
/// sleeper's sleeping hours are simply empty instead of looking calm.
public struct StressPatterns: Sendable, Equatable {
    /// One hour of one day with at least one reading.
    public struct HourCell: Sendable, Equatable {
        /// Start of the day.
        public let day: Date
        /// 0...23, in the calendar's time zone.
        public let hour: Int
        public let averageScore: Double
        public let count: Int

        public var level: StressLevel { StressLevel(score: Int(averageScore.rounded())) }
    }

    /// A three-hour stretch of the day (0–3, 3–6, ... 21–24) and the usual
    /// stress in it. Every day has one vote, however many readings it had.
    public struct HourBlock: Sendable, Equatable, Identifiable {
        public var id: Int { startHour }
        public let startHour: Int
        public let averageScore: Double
        /// Days with at least one reading in this stretch.
        public let days: Int

        public var endHour: Int { startHour + StressPatterns.blockHours }
        public var level: StressLevel { StressLevel(score: Int(averageScore.rounded())) }
    }

    public struct HRVMoment: Sendable, Equatable {
        public let date: Date
        public let hrvMs: Double
    }

    public struct Day: Sendable, Equatable, Identifiable {
        public var id: Date { day }
        public let day: Date
        /// Mean score of the day's readings; nil without readings.
        public let averageScore: Double?
        public let readings: Int
        /// Mean HRV of the readings taken awake.
        public let averageHRVMs: Double?
        /// The day's resting heart rate from Apple Watch.
        public let restingHR: Double?
        public let isWorkday: Bool

        public var level: StressLevel? { averageScore.map { StressLevel(score: Int($0.rounded())) } }
    }

    /// An average over every day with a value, and over Monday to Friday only.
    public struct Average: Sendable, Equatable {
        public let all: Double?
        public let workdays: Double?
    }

    public struct LevelCounts: Sendable, Equatable {
        public let low: Int
        public let moderate: Int
        public let high: Int

        public var total: Int { low + moderate + high }

        public func count(_ level: StressLevel) -> Int {
            switch level {
            case .low: low
            case .moderate: moderate
            case .high: high
            }
        }

        public func share(_ level: StressLevel) -> Double {
            total == 0 ? 0 : Double(count(level)) / Double(total)
        }
    }

    public static let blockHours = 3

    /// Oldest first, one entry per day of the period, the last one today.
    public let days: [Day]
    public let cells: [HourCell]
    public let levels: LevelCounts
    /// The stretches of the day that have readings, earliest first.
    public let blocks: [HourBlock]
    /// The stretches with the highest and the lowest usual stress, among those
    /// with readings on `minimumBlockDays` days. Both nil when they are less
    /// than `minimumBlockDifference` points apart: then no time stands out.
    public let mostTenseBlock: HourBlock?
    public let calmestBlock: HourBlock?
    public let lowestHRV: HRVMoment?
    public let highestHRV: HRVMoment?
    /// Days whose average stress was Low, and days whose average was
    /// Moderate or High.
    public let calmDays: Int
    public let tenseDays: Int
    /// The same counts for the period before, when it has enough days with
    /// readings to compare with (`minimumDaysToCompare`).
    public let previousCalmDays: Int?
    public let previousTenseDays: Int?
    public let hrv: Average
    public let restingHR: Average

    public static let minimumDaysToCompare = 7
    public static let minimumBlockDays = 3
    public static let minimumBlockDifference = 5.0

    /// - Parameters:
    ///   - scores: Scores of readings taken awake, from `scoreHistory`, for
    ///     this period and ideally the one before it.
    ///   - restingHR: Apple Watch's daily resting heart rate.
    ///   - dayCount: Length of the period, ending today.
    /// - Returns: Nil when the period has no scored reading at all.
    public static func make(
        scores: [StressScore],
        restingHR: [RestingHRSample],
        now: Date,
        dayCount: Int = 30,
        calendar: Calendar = .current
    ) -> StressPatterns? {
        let today = calendar.startOfDay(for: now)
        guard dayCount > 0,
              let start = calendar.date(byAdding: .day, value: -(dayCount - 1), to: today),
              let previousStart = calendar.date(byAdding: .day, value: -dayCount, to: start)
        else { return nil }

        let inPeriod = scores.filter { $0.date >= start && $0.date <= now }
        guard !inPeriod.isEmpty else { return nil }

        let byDay = Dictionary(grouping: inPeriod) { calendar.startOfDay(for: $0.date) }
        let days: [Day] = (0..<dayCount).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: start),
                  let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
            let scores = byDay[day] ?? []
            let resting = restingHR.filter { $0.date >= day && $0.date < next }.max { $0.date < $1.date }?.bpm
            return Day(
                day: day,
                averageScore: mean(scores.map { Double($0.value) }),
                readings: scores.count,
                averageHRVMs: mean(scores.map(\.hrvMs)),
                restingHR: resting,
                isWorkday: !calendar.isDateInWeekend(day)
            )
        }

        // Hour cells.
        var cellScores: [Date: [Int: [Double]]] = [:]
        for score in inPeriod {
            let day = calendar.startOfDay(for: score.date)
            let hour = calendar.component(.hour, from: score.date)
            cellScores[day, default: [:]][hour, default: []].append(Double(score.value))
        }
        let cells = cellScores.keys.sorted().flatMap { day in
            (cellScores[day] ?? [:]).keys.sorted().map { hour in
                let values = cellScores[day]![hour]!
                return HourCell(day: day, hour: hour, averageScore: mean(values)!, count: values.count)
            }
        }

        let levels = LevelCounts(
            low: inPeriod.filter { $0.level == .low }.count,
            moderate: inPeriod.filter { $0.level == .moderate }.count,
            high: inPeriod.filter { $0.level == .high }.count
        )

        // Blocks: the mean of each day's own mean, so a day with a hundred
        // readings does not outweigh one with five.
        let blocks: [HourBlock] = stride(from: 0, to: 24, by: blockHours).compactMap { startHour -> HourBlock? in
            let dailyMeans = cellScores.values.compactMap { hours -> Double? in
                mean((startHour..<(startHour + blockHours)).flatMap { hours[$0] ?? [] })
            }
            guard let average = mean(dailyMeans.sorted()) else { return nil }
            return HourBlock(startHour: startHour, averageScore: average, days: dailyMeans.count)
        }
        let comparable = blocks.filter { $0.days >= minimumBlockDays }
        let tensest = comparable.max { $0.averageScore < $1.averageScore }
        let calmest = comparable.min { $0.averageScore < $1.averageScore }
        let standsOut = (tensest?.averageScore ?? 0) - (calmest?.averageScore ?? 0) >= minimumBlockDifference

        let lowest = inPeriod.min { $0.hrvMs < $1.hrvMs }
        let highest = inPeriod.max { $0.hrvMs < $1.hrvMs }

        func dayCounts(_ days: [Double]) -> (calm: Int, tense: Int) {
            let calm = days.filter { StressLevel(score: Int($0.rounded())) == .low }.count
            return (calm, days.count - calm)
        }
        let current = dayCounts(days.compactMap(\.averageScore))
        let previousScores = scores.filter { $0.date >= previousStart && $0.date < start }
        let previousAverages = Dictionary(grouping: previousScores) { calendar.startOfDay(for: $0.date) }
            .values
            .compactMap { mean($0.map { Double($0.value) }) }
        let previous = previousAverages.count >= minimumDaysToCompare ? dayCounts(previousAverages) : nil

        func average(_ value: (Day) -> Double?) -> Average {
            Average(all: mean(days.compactMap(value)), workdays: mean(days.filter(\.isWorkday).compactMap(value)))
        }

        return StressPatterns(
            days: days,
            cells: cells,
            levels: levels,
            blocks: blocks,
            mostTenseBlock: standsOut ? tensest : nil,
            calmestBlock: standsOut ? calmest : nil,
            lowestHRV: lowest.map { HRVMoment(date: $0.date, hrvMs: $0.hrvMs) },
            highestHRV: highest.map { HRVMoment(date: $0.date, hrvMs: $0.hrvMs) },
            calmDays: current.calm,
            tenseDays: current.tense,
            previousCalmDays: previous?.calm,
            previousTenseDays: previous?.tense,
            hrv: average(\.averageHRVMs),
            restingHR: average(\.restingHR)
        )
    }

    /// Scores every reading taken awake between `start` and `now` against
    /// `baseline`, each with its own day's resting heart rate. Past days are
    /// scored against today's baseline, as in `DailyAnalyzer`: it shows how
    /// each day compares with your current normal.
    public static func scoreHistory(
        hrv: [HRVSample],
        restingHR: [RestingHRSample],
        workouts: [DateInterval],
        sleep: [SleepSegment],
        baseline: Baseline,
        from start: Date,
        to now: Date,
        scorer: StressScorer = StressScorer(),
        calendar: Calendar = .current
    ) -> [StressScore] {
        let awake = SleepAnalyzer.split(
            hrv.filter { $0.date >= start && $0.date <= now },
            sessions: SleepAnalyzer.sleepSessions(sleep)
        ).awake
        let byDay = Dictionary(grouping: awake) { calendar.startOfDay(for: $0.date) }
        return byDay.keys.sorted().flatMap { day -> [StressScore] in
            let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day
            let resting = restingHR.filter { $0.date >= day && $0.date < next }.max { $0.date < $1.date }?.bpm
            return scorer.scores(for: byDay[day] ?? [], restingHR: resting, workouts: workouts, baseline: baseline)
        }
    }

    /// The hour with the highest average stress on `day` (the start of a day),
    /// the earlier one on a tie. Nil without readings.
    public func peak(on day: Date) -> HourCell? {
        Self.peak(in: cells.filter { $0.day == day })
    }

    /// The same for readings newer than the patterns, such as today's.
    public static func peak(of scores: [StressScore], calendar: Calendar = .current) -> HourCell? {
        guard let first = scores.first else { return nil }
        let day = calendar.startOfDay(for: first.date)
        let byHour = Dictionary(grouping: scores) { calendar.component(.hour, from: $0.date) }
        return peak(in: byHour.sorted { $0.key < $1.key }.compactMap { hour, scores in
            mean(scores.map { Double($0.value) }).map { HourCell(day: day, hour: hour, averageScore: $0, count: scores.count) }
        })
    }

    private static func peak(in cells: [HourCell]) -> HourCell? {
        cells.reduce(nil) { best, cell in
            guard let best else { return cell }
            return cell.averageScore > best.averageScore ? cell : best
        }
    }

    static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}

// MARK: - Today against recent days

/// Today's average HRV and resting heart rate next to the days before, for
/// the "53 ms · recent average 59 ms" line on the Stress tab.
public struct RecentComparison: Sendable, Equatable {
    /// Mean HRV of today's readings taken awake.
    public let todayHRV: Double?
    /// Mean of the daily means over the days before today.
    public let recentHRV: Double?
    public let todayRestingHR: Double?
    public let recentRestingHR: Double?
    /// Daily mean HRV and resting heart rate, oldest first, the last one
    /// today; nil on days without data. For small sparklines.
    public let dailyHRV: [Double?]
    public let dailyRestingHR: [Double?]

    /// - Parameters:
    ///   - awake: Readings taken awake, workouts already left out.
    ///   - days: How many days before today count as "recent".
    public static func make(
        awake: [HRVSample],
        restingHR: [RestingHRSample],
        now: Date,
        days: Int = 7,
        calendar: Calendar = .current
    ) -> RecentComparison {
        let today = calendar.startOfDay(for: now)
        let dayStarts: [Date] = (0...max(days, 0)).reversed().compactMap {
            calendar.date(byAdding: .day, value: -$0, to: today)
        }
        let dailyHRV: [Double?] = dayStarts.map { day in
            let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day
            return StressPatterns.mean(awake.filter { $0.date >= day && $0.date < next && $0.date <= now && $0.sdnnMs > 0 }.map(\.sdnnMs))
        }
        let dailyResting: [Double?] = dayStarts.map { day in
            let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day
            return restingHR.filter { $0.date >= day && $0.date < next && $0.date <= now }.max { $0.date < $1.date }?.bpm
        }
        return RecentComparison(
            todayHRV: dailyHRV.last ?? nil,
            recentHRV: StressPatterns.mean(dailyHRV.dropLast().compactMap { $0 }),
            todayRestingHR: dailyResting.last ?? nil,
            recentRestingHR: StressPatterns.mean(dailyResting.dropLast().compactMap { $0 }),
            dailyHRV: dailyHRV,
            dailyRestingHR: dailyResting
        )
    }
}

// MARK: - Explaining readings and the day

/// What most moved one reading, so the app can explain it in a sentence.
public struct ReadingInsight: Sendable, Equatable {
    public enum Driver: String, Sendable {
        /// HRV clearly below the usual waking level.
        case lowHRV
        /// Heart rate during the reading clearly above usual.
        case highHeartRate
        /// Today's resting heart rate clearly above usual.
        case highRestingHR
        /// HRV clearly above the usual waking level.
        case highHRV
        /// Nothing stands out.
        case none
    }

    public let level: StressLevel
    public let driver: Driver

    /// How many robust standard deviations from usual count as "clearly".
    public static let threshold = 1.0

    public static func explain(_ score: StressScore) -> ReadingInsight {
        let loads: [(Driver, Double)] = [
            (.lowHRV, -score.hrvZ),
            (.highHeartRate, score.heartRateZ ?? -.infinity),
            (.highRestingHR, score.restingHRZ ?? -.infinity),
        ]
        // Ties go to the first entry: HRV is the main signal.
        let strongest = loads.reduce(loads[0]) { $1.1 > $0.1 ? $1 : $0 }
        if strongest.1 >= threshold {
            return ReadingInsight(level: score.level, driver: strongest.0)
        }
        if score.hrvZ >= threshold {
            return ReadingInsight(level: score.level, driver: .highHRV)
        }
        return ReadingInsight(level: score.level, driver: .none)
    }
}

/// A rule-based one-line summary of the day so far.
public struct DayStressSummary: Sendable, Equatable {
    public enum Headline: String, Sendable {
        /// No High reading and a Low average.
        case calm
        /// Mostly Low or Moderate.
        case mixed
        /// A third or more of the readings High, or a High average.
        case tense
        /// The latest readings clearly higher than the first ones.
        case rising
        /// Higher than at the start, but the newest readings come down again.
        case peaked
        /// The latest readings clearly lower than the first ones.
        case easing
    }

    public let headline: Headline
    public let levels: StressPatterns.LevelCounts
    public let averageScore: Double

    /// Points between the first and the last readings that count as a change.
    public static let trendPoints = 15.0
    /// Points the newest readings may be off the highest or lowest ones
    /// before the trend no longer goes on to the end.
    public static let turnPoints = 5.0
    /// Readings needed before a trend is called.
    public static let trendReadings = 6

    /// - Parameter scores: Today's scores, oldest first. Nil when empty.
    public static func make(scores: [StressScore]) -> DayStressSummary? {
        guard !scores.isEmpty else { return nil }
        let values = scores.map { Double($0.value) }
        let average = values.reduce(0, +) / Double(values.count)
        let levels = StressPatterns.LevelCounts(
            low: scores.filter { $0.level == .low }.count,
            moderate: scores.filter { $0.level == .moderate }.count,
            high: scores.filter { $0.level == .high }.count
        )

        var headline: Headline
        if Double(levels.high) * 3 >= Double(scores.count) || StressLevel(score: Int(average.rounded())) == .high {
            headline = .tense
        } else if levels.high == 0, StressLevel(score: Int(average.rounded())) == .low {
            headline = .calm
        } else {
            headline = .mixed
        }
        if scores.count >= trendReadings {
            let part = scores.count / 3
            let first = values.prefix(part).reduce(0, +) / Double(part)
            let last = values.suffix(part).reduce(0, +) / Double(part)
            // The end of the line decides, as someone looking at it would.
            // With many readings a few count together, so one alone does not.
            let few = max(1, part / 3)
            let steps = (0...(values.count - few)).map { values[$0..<($0 + few)].reduce(0, +) / Double(few) }
            let end = steps[steps.count - 1]
            if last - first >= trendPoints {
                headline = (steps.max() ?? end) - end >= turnPoints ? .peaked : .rising
            } else if first - last >= trendPoints {
                headline = end - (steps.min() ?? end) >= turnPoints ? .mixed : .easing
            }
        }
        return DayStressSummary(headline: headline, levels: levels, averageScore: average)
    }
}
