import Foundation

/// How hard to go today: a load to aim for from recovery and what you are used
/// to, next to the load so far since waking.
///
/// Load is Edwards' TRIMP (`StrainCalculator`): minutes in each heart-rate
/// zone times the zone number. It adds up over a day, unlike the 0...21 strain
/// drawn from it, so the rest of the day can be said in minutes of walking.
public struct DayPlan: Sendable, Equatable {
    public enum Status: String, Sendable {
        /// Below the target, with enough of the day left.
        case more
        /// Recovery is low: nothing to aim for, only a limit.
        case rest
        /// Inside the target.
        case enough
        /// Above the target.
        case tooMuch
        /// Below the target, but too late in the day to start now.
        case late
    }

    public let recovery: RecoveryScore
    public let level: ReadinessAdvice.Level
    /// Load to aim for by the end of the day.
    public let target: ClosedRange<Double>
    /// Load since waking.
    public let load: Double
    public let isLate: Bool

    public init(recovery: RecoveryScore, advice: ReadinessAdvice, load: Double, isLate: Bool) {
        self.recovery = recovery
        level = advice.level
        target = advice.targetLoad
        self.load = max(0, load)
        self.isLate = isLate
    }

    public var status: Status {
        if load > target.upperBound { return .tooMuch }
        if level == .rest { return .rest }
        if load >= target.lowerBound { return .enough }
        return isLate ? .late : .more
    }

    /// Recovered well enough to push, but held back by the sleep missed over
    /// the last week.
    public var isHeldBackBySleep: Bool { recovery.zone == .green && level == .moderate }

    /// The same numbers on the 0...21 scale.
    public var strain: Double { StrainCalculator.value(trimp: load) }
    public var targetStrain: ClosedRange<Double> {
        StrainCalculator.value(trimp: target.lowerBound)...StrainCalculator.value(trimp: target.upperBound)
    }

    /// Zone 2, and between zones 3 and 4.
    static let briskWalkPerMinute = 2.0
    static let jogPerMinute = 3.5

    /// Minutes that would bring you to the middle of the target, one or the
    /// other. Nil when there is nothing left to do.
    public var briskWalkMinutes: Int? { minutes(perMinute: Self.briskWalkPerMinute, most: 90) }
    public var jogMinutes: Int? { minutes(perMinute: Self.jogPerMinute, most: 60) }

    private func minutes(perMinute: Double, most: Int) -> Int? {
        guard status == .more else { return nil }
        let missing = (target.lowerBound + target.upperBound) / 2 - load
        // Rounded to 5: this is a rough guide, not a prescription.
        return min(max(Int((missing / perMinute / 5).rounded()) * 5, 10), most)
    }

    /// Awake longer than this, nobody is sent out to exercise.
    static let lateAfterWaking: TimeInterval = 14 * 3600

    /// Too late to start something: long after waking, or by the clock for
    /// someone whose sleep is not recorded.
    public static func isLate(now: Date, wake: Date?, calendar: Calendar = .current) -> Bool {
        if let wake { return now.timeIntervalSince(wake) > lateAfterWaking }
        return !(5..<21).contains(calendar.component(.hour, from: now))
    }
}

/// What recovery and today's plan need from the last weeks. The iPhone sends
/// it to the Watch, whose own Health store only goes back a few days, so the
/// Watch can work out this morning's recovery without the iPhone.
public struct RecoveryHistory: Codable, Sendable, Equatable {
    public struct Night: Codable, Sendable, Equatable {
        /// Start of the day the sleep ended on.
        public let day: Date
        public let asleep: TimeInterval
    }

    public let overnightBaseline: Baseline?
    public let sleepNeed: TimeInterval
    /// See `DailyAnalyzer.usualLoad`.
    public let usualLoad: Double?
    public let maxHeartRate: Double
    /// Recent main sleeps, for the sleep debt.
    public let nights: [Night]
    public let computedAt: Date

    public init(overnightBaseline: Baseline?, sleepNeed: TimeInterval, usualLoad: Double?, maxHeartRate: Double,
                nights: [Night], computedAt: Date) {
        self.overnightBaseline = overnightBaseline
        self.sleepNeed = sleepNeed
        self.usualLoad = usualLoad
        self.maxHeartRate = maxHeartRate
        self.nights = nights
        self.computedAt = computedAt
    }

    /// What is usual moves slowly, so the iPhone app need not be opened every
    /// day. A damaged transfer is not used at all.
    public func isUsable(at now: Date) -> Bool {
        now.timeIntervalSince(computedAt) <= 14 * 24 * 3600
            && overnightBaseline?.isUsable ?? true
            && sleepNeed.isFinite && sleepNeed > 0
            && maxHeartRate.isFinite && maxHeartRate > 0
            && usualLoad?.isFinite ?? true
    }
}

/// Everything the iPhone works out from a month of Health data, for the
/// screens, the morning notification and the Watch alike.
public struct DailyAnalysis: Sendable {
    public let report: DailyReport
    /// Of readings taken awake, for stress.
    public let baseline: Baseline?
    /// Of whole nights, for recovery.
    public let overnightBaseline: Baseline?
    /// Readings taken asleep, workouts' after-effects left out.
    public let asleep: [HRVSample]
    public let history: RecoveryHistory

    /// - Parameters:
    ///   - sleep: The last 30 days, like `hrv`, `restingHR` and `workouts`.
    ///   - heartRate: The last 14 days.
    public static func make(
        now: Date,
        sleep: [SleepSegment],
        heartRate: [HeartRateSample],
        hrv: [HRVSample],
        restingHR: [RestingHRSample],
        workouts: [DateInterval],
        age: Int?,
        calendar: Calendar = .current
    ) -> DailyAnalysis {
        let startOfToday = calendar.startOfDay(for: now)
        let scorer = StressScorer()
        let usable = hrv.filter { !scorer.isAffectedByWorkout($0, workouts: workouts) }
        // Two baselines, never mixed: readings taken awake for stress, whole
        // nights of readings taken asleep for recovery.
        let readings = SleepAnalyzer.split(usable, sessions: SleepAnalyzer.sleepSessions(sleep))
        let baseline = BaselineBuilder.build(hrv: readings.awake, restingHR: restingHR, endingBefore: startOfToday, calendar: calendar)
        let overnight = BaselineBuilder.buildOvernight(
            asleep: readings.asleep, sleepSegments: sleep, restingHR: restingHR, endingBefore: startOfToday, calendar: calendar
        )
        let maxHeartRate = StrainCalculator.maxHeartRate(age: age)
        let report = DailyAnalyzer.report(
            now: now, sleepSegments: sleep, hrv: usable, heartRate: heartRate, restingHR: restingHR, workouts: workouts,
            baseline: baseline, overnightBaseline: overnight, maxHeartRate: maxHeartRate, calendar: calendar
        )
        let history = RecoveryHistory(
            overnightBaseline: overnight,
            sleepNeed: report.today?.sleepNeed ?? SleepAnalyzer.sleepNeed(recentNights: []),
            usualLoad: report.usualLoad,
            maxHeartRate: maxHeartRate,
            nights: report.days.suffix(8).compactMap { day in
                day.sleep.map { RecoveryHistory.Night(day: day.day, asleep: $0.asleep) }
            },
            computedAt: now
        )
        return DailyAnalysis(report: report, baseline: baseline, overnightBaseline: overnight, asleep: readings.asleep, history: history)
    }
}
