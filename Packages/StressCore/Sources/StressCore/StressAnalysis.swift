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
        let isToday = { (reading: HRVSample) in reading.date >= startOfToday && reading.date <= now }

        let todaySleep: [DateInterval] = sessions.compactMap { session -> DateInterval? in
            let start = max(session.start, startOfToday)
            let end = min(session.end, now)
            return end > start ? DateInterval(start: start, end: end) : nil
        }
        let todayAsleepReadings = readings.asleep.filter(isToday).count

        // Apple Watch usually publishes today's resting HR later in the day;
        // until then the score is based on HRV alone.
        let todayRestingHR = restingHR
            .filter { $0.date >= startOfToday && $0.date <= now }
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

    /// A reading from an earlier day says nothing about how you are now.
    public func isCurrent(at now: Date, calendar: Calendar = .current) -> Bool {
        calendar.isDate(date, inSameDayAs: now)
    }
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
    /// Taken within `maxAge`.
    case fresh
    /// Taken today, but more than `maxAge` ago.
    case stale
    /// No reading from today.
    case none

    public static let defaultMaxAge: TimeInterval = 4 * 3600

    public init(readingDate: Date?, now: Date, maxAge: TimeInterval = defaultMaxAge, calendar: Calendar = .current) {
        guard let readingDate, calendar.isDate(readingDate, inSameDayAs: now) else {
            self = .none
            return
        }
        self = now.timeIntervalSince(readingDate) <= maxAge ? .fresh : .stale
    }
}
