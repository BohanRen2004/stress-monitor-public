import Foundation

/// Everything the iPhone app, the Watch app and the complication need, computed
/// from raw HealthKit readings in one place so all three agree.
public struct StressAnalysis: Sendable, Equatable {
    public enum Status: Sendable, Equatable {
        /// Health returned no HRV reading at all: access may be off, or the
        /// Watch has not measured yet. Waiting alone may never fix this, so it
        /// is not the same as `collecting`.
        case noData
        /// Not enough history yet to know what "normal" is for this person.
        case collecting(days: Int, needed: Int)
        /// No reading taken awake yet today.
        case noReadingToday
        case ready
    }

    public let status: Status
    /// When "today" began, see `dayStart(now:sessions:calendar:)`.
    public let dayStart: Date
    /// The stress baseline: what readings taken awake usually look like.
    public let baseline: Baseline?
    /// Today's scores, oldest first. Only readings taken awake are scored.
    public let todayScores: [StressScore]
    public let todayRestingHR: Double?
    /// Sleep so far today, oldest first, so a chart can show why it has no
    /// points there. Empty without sleep data.
    public var todaySleep: [DateInterval] = []
    /// How many of today's readings were taken asleep and left unscored.
    public var todayAsleepReadings = 0

    public var current: StressScore? { todayScores.last }

    /// Midnight, unless you are still up from the day before: then today goes
    /// on from when you woke, so an evening does not vanish at 12 o'clock.
    /// Without sleep since midnight that lasts up to 20 hours after waking.
    public static func dayStart(now: Date, sessions: [DateInterval], calendar: Calendar = .current) -> Date {
        let midnight = calendar.startOfDay(for: now)
        // An hour of sleep since midnight, and a new day has begun.
        if sessions.contains(where: { $0.end > midnight && $0.duration >= 3600 }) { return midnight }
        // A nap is not the start of a day.
        guard let woke = sessions.filter({ $0.end <= midnight && $0.duration >= 3 * 3600 }).map(\.end).max(),
              now.timeIntervalSince(woke) < DailyAnalyzer.lastSleepLimit else { return midnight }
        return woke
    }

    /// What a chart of today spans: the calendar day, or 24 hours from waking
    /// while the day before goes on.
    public func chartDay(calendar: Calendar = .current) -> ClosedRange<Date> {
        let midnight = calendar.startOfDay(for: dayStart)
        let start = midnight == dayStart ? midnight : calendar.dateInterval(of: .hour, for: dayStart)?.start ?? dayStart
        // Not a fixed 24 h: DST days are 23 or 25 hours long.
        return start...(calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(24 * 3600))
    }

    /// - Parameters:
    ///   - sleep: Sleep from Health for the same period as `hrv`. Readings
    ///     taken asleep are left out of the baseline and of today's scores.
    ///     Without it every reading counts as awake.
    ///   - preferredBaseline: A baseline computed elsewhere, e.g. the
    ///     30-day baseline the iPhone sends to the Watch, whose own Health store
    ///     only keeps recent data. Used instead of building one from `hrv`.
    public static func analyze(
        hrv: [HRVSample],
        restingHR: [RestingHRSample],
        workouts: [DateInterval],
        sleep: [SleepSegment] = [],
        now: Date,
        preferredBaseline: Baseline? = nil,
        baselineConfig: BaselineConfig = BaselineConfig(),
        scorer: StressScorer = StressScorer(),
        calendar: Calendar = .current
    ) -> StressAnalysis {
        let startOfToday = calendar.startOfDay(for: now)
        let sessions = SleepAnalyzer.sleepSessions(sleep)
        let readings = SleepAnalyzer.split(
            hrv.filter { !scorer.isAffectedByWorkout($0, workouts: workouts) },
            sessions: sessions
        )
        let dayStart = Self.dayStart(now: now, sessions: sessions, calendar: calendar)
        let isToday = { (reading: HRVSample) in reading.date >= dayStart && reading.date <= now }

        let todaySleep: [DateInterval] = sessions.compactMap { session -> DateInterval? in
            let start = max(session.start, dayStart)
            let end = min(session.end, now)
            return end > start ? DateInterval(start: start, end: end) : nil
        }
        let todayAsleepReadings = readings.asleep.filter(isToday).count

        // Apple Watch usually publishes today's resting HR later in the day;
        // until then the score is based on HRV alone.
        let restingStart = calendar.startOfDay(for: dayStart)
        let todayRestingHR = restingHR
            .filter { $0.date >= restingStart && $0.date <= now }
            .max { $0.date < $1.date }?
            .bpm

        let baseline = preferredBaseline ?? BaselineBuilder.build(
            hrv: readings.awake,
            restingHR: restingHR,
            endingBefore: startOfToday,
            config: baselineConfig,
            calendar: calendar
        )

        guard let baseline else {
            let days = Set(readings.awake.filter { $0.date < startOfToday }.map { calendar.startOfDay(for: $0.date) }).count
            return StressAnalysis(
                status: hrv.isEmpty ? .noData : .collecting(days: days, needed: baselineConfig.minimumDays),
                dayStart: dayStart,
                baseline: nil,
                todayScores: [],
                todayRestingHR: todayRestingHR,
                todaySleep: todaySleep,
                todayAsleepReadings: todayAsleepReadings
            )
        }

        let todayScores = scorer.scores(
            for: readings.awake.filter(isToday),
            restingHR: todayRestingHR,
            workouts: [],
            baseline: baseline
        )

        return StressAnalysis(
            status: todayScores.isEmpty ? .noReadingToday : .ready,
            dayStart: dayStart,
            baseline: baseline,
            todayScores: todayScores,
            todayRestingHR: todayRestingHR,
            todaySleep: todaySleep,
            todayAsleepReadings: todayAsleepReadings
        )
    }
}

/// The small piece of state the complication shows. Saved by the Watch app in
/// shared App Group storage and read by the widget extension.
public struct StressSnapshot: Codable, Sendable, Equatable {
    public let date: Date
    public let value: Int
    public let level: StressLevel
    public let hrvMs: Double
    public let baselineHRVMs: Double
    public let isCalibrated: Bool

    public init(date: Date, value: Int, level: StressLevel, hrvMs: Double, baselineHRVMs: Double, isCalibrated: Bool) {
        self.date = date
        self.value = value
        self.level = level
        self.hrvMs = hrvMs
        self.baselineHRVMs = baselineHRVMs
        self.isCalibrated = isCalibrated
    }

    public init(score: StressScore, baseline: Baseline) {
        self.init(
            date: score.date,
            value: score.value,
            level: score.level,
            hrvMs: score.hrvMs,
            baselineHRVMs: baseline.hrvMedianMs,
            isCalibrated: baseline.isCalibrated
        )
    }

    /// A reading from an earlier day says nothing about how you are now,
    /// unless it was taken late last evening.
    public func isCurrent(at now: Date, calendar: Calendar = .current) -> Bool {
        ReadingFreshness(readingDate: date, now: now, calendar: calendar) != .none
    }

    /// When a widget has to stop showing this reading: at midnight, or once
    /// it is stale if that is later.
    public func expires(calendar: Calendar = .current) -> Date {
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) ?? date
        return max(midnight, staleAt)
    }

    /// One second past the limit: at exactly 4 h a reading still counts as fresh.
    public var staleAt: Date { date.addingTimeInterval(ReadingFreshness.defaultMaxAge + 1) }
}

/// What the iPhone sends to the Watch over WatchConnectivity.
public struct BaselineTransfer: Codable, Sendable, Equatable {
    /// Raised whenever the baseline starts to mean something else. Version 2
    /// is the baseline of readings taken awake; earlier builds sent one that
    /// mixed sleeping and waking readings and wrote no version at all.
    public static let currentAlgorithm = 2

    public let baseline: Baseline
    public let computedAt: Date
    public var algorithm: Int?

    public init(baseline: Baseline, computedAt: Date, algorithm: Int? = BaselineTransfer.currentAlgorithm) {
        self.baseline = baseline
        self.computedAt = computedAt
        self.algorithm = algorithm
    }

    /// False for a baseline left over from another version of the app. Scores
    /// against it would be on a different scale, so the Watch uses its own
    /// data until the iPhone app has sent a new one.
    public var isCurrentAlgorithm: Bool { algorithm == Self.currentAlgorithm }

    /// The phone recomputes daily; an old transfer means the phone app has not
    /// been opened for a while, so the Watch falls back to its own data.
    public func isFresh(at now: Date, maxAge: TimeInterval = 3 * 24 * 3600) -> Bool {
        now.timeIntervalSince(computedAt) <= maxAge
    }
}

/// How much a reading still says about "now". Apple Watch takes HRV readings
/// only a few times a day, so a score can quietly go stale.
public enum ReadingFreshness: Equatable, Sendable {
    /// Taken within `maxAge`, also when midnight has passed since.
    case fresh
    /// Taken today, but more than `maxAge` ago.
    case stale
    /// No reading, or only one from an earlier day.
    case none

    public static let defaultMaxAge: TimeInterval = 4 * 3600

    public init(readingDate: Date?, now: Date, maxAge: TimeInterval = defaultMaxAge, calendar: Calendar = .current) {
        guard let readingDate else {
            self = .none
            return
        }
        if now.timeIntervalSince(readingDate) <= maxAge {
            self = .fresh
        } else {
            self = calendar.isDate(readingDate, inSameDayAs: now) ? .stale : .none
        }
    }
}
