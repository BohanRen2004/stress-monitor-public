import Foundation

// Local notifications on iPhone, in the style of StressWatch: a note for a
// new reading, an hourly summary, a summary after waking, big changes in
// stress and a review of the day. This file only decides what is due; the app
// fetches the Health data, writes the text and posts the notifications.
//
// Apple Watch on watchOS 27 writes an HRV reading about every 5 minutes, and
// the person this was built for sleeps from about 5 AM to 2 PM, so nothing
// here is timed by the clock alone and every kind has its own throttle.

/// Which kinds of notification the person wants.
public struct NotificationPreferences: Sendable, Equatable {
    public var readings: Bool
    public var hourly: Bool
    public var sleep: Bool
    public var changes: Bool
    public var dailyReview: Bool
    /// The Watch app sends its own high-stress alerts, so the iPhone leaves
    /// those out: both would end up on the wrist.
    public var watchSendsHighStress: Bool

    public init(readings: Bool = true, hourly: Bool = true, sleep: Bool = true, changes: Bool = true, dailyReview: Bool = true,
                watchSendsHighStress: Bool = false) {
        self.readings = readings
        self.hourly = hourly
        self.sleep = sleep
        self.changes = changes
        self.dailyReview = dailyReview
        self.watchSendsHighStress = watchSendsHighStress
    }

    public var anyEnabled: Bool { readings || hourly || sleep || changes || dailyReview }
}

/// What has been sent already, so nothing goes out twice. Saved between runs.
public struct NotificationLedger: Codable, Sendable, Equatable {
    /// Start time of the newest reading a reading or change notification covered.
    public var lastReading: Date?
    public var lastReadingSentAt: Date?
    /// Start of the last clock hour that got a summary.
    public var lastHourStart: Date?
    /// When "stress has eased" was last sent.
    public var lastChangeSentAt: Date?
    /// Optional so that a ledger saved by an older version still loads.
    public var highStress: HighStressAlerts?
    /// End of the last sleep that got a summary.
    public var lastSleepEnd: Date?
    /// Start of the waking day that last got a review.
    public var lastReviewDay: Date?
    /// When notifications were switched on. Nothing due before then is sent:
    /// no review that was already late, no sleep or reading from before.
    public var startedAt: Date?

    public init() {}

    /// The ledger for notifications switched on at `now`: everything that
    /// happened before counts as already sent, so the first run announces
    /// nothing from before switching on.
    public static func startingAt(_ now: Date, calendar: Calendar = .current) -> NotificationLedger {
        var ledger = NotificationLedger()
        ledger.startedAt = now
        ledger.lastReading = now
        // Neither the hour before nor the hour in progress, which began
        // before switching on, is summarised; the first is the next full hour.
        ledger.lastHourStart = calendar.dateInterval(of: .hour, for: now)?.start ?? now
        ledger.lastSleepEnd = now
        return ledger
    }
}

/// The usual time someone falls asleep and wakes up, learned from their own
/// recorded sleep rather than assumed from the clock.
public struct SleepSchedule: Sendable, Equatable {
    /// Minutes after midnight, 0..<1440.
    public let bedtime: Int
    public let wakeTime: Int

    public init(bedtime: Int, wakeTime: Int) {
        self.bedtime = ((bedtime % 1440) + 1440) % 1440
        self.wakeTime = ((wakeTime % 1440) + 1440) % 1440
    }

    /// Sleeps shorter than this are naps and say nothing about the schedule.
    public static let mainSleepMinimum: TimeInterval = 3 * 3600

    /// The circular average of the main sleeps of the last 14 days. Nil with
    /// fewer than 3 of them.
    public static func learn(sessions: [DateInterval], now: Date, calendar: Calendar = .current) -> SleepSchedule? {
        let since = now.addingTimeInterval(-14 * 24 * 3600)
        let main = sessions.filter { $0.duration >= mainSleepMinimum && $0.end > since && $0.end <= now }
        guard main.count >= 3,
              let bedtime = circularMean(main.map { minuteOfDay($0.start, calendar: calendar) }),
              let wakeTime = circularMean(main.map { minuteOfDay($0.end, calendar: calendar) })
        else { return nil }
        return SleepSchedule(bedtime: bedtime, wakeTime: wakeTime)
    }

    /// Minutes from bedtime to waking.
    public var length: Int { (wakeTime - bedtime + 1440) % 1440 }

    /// True when `now` falls in the usual sleep window and no sleep has been
    /// recorded since that window began. Apple Watch writes a night's sleep
    /// only after waking, so until then readings taken asleep look like
    /// waking ones and must not be announced.
    public func isLikelyAsleep(at now: Date, sessions: [DateInterval], calendar: Calendar = .current) -> Bool {
        let offset = (Self.minuteOfDay(now, calendar: calendar) - bedtime + 1440) % 1440
        guard offset < length else { return false }
        let windowStart = now.addingTimeInterval(-Double(offset) * 60)
        return !sessions.contains { $0.end > windowStart }
    }

    static func minuteOfDay(_ date: Date, calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    static func circularMean(_ minutes: [Int]) -> Int? {
        guard !minutes.isEmpty else { return nil }
        let angles = minutes.map { Double($0) / 1440 * 2 * .pi }
        let x = angles.map { cos($0) }.reduce(0, +)
        let y = angles.map { sin($0) }.reduce(0, +)
        guard abs(x) > 1e-9 || abs(y) > 1e-9 else { return nil }
        var angle = atan2(y, x)
        if angle < 0 { angle += 2 * .pi }
        return Int((angle / (2 * .pi) * 1440).rounded()) % 1440
    }
}

/// One finished main sleep.
public struct SleepNote: Sendable, Equatable {
    public let start: Date
    public let end: Date
    public let asleep: TimeInterval
    /// Asleep time against the personal sleep need, 0...1.
    public let performance: Double
}

public enum PlannedNotification: Sendable, Equatable {
    /// The newest reading taken awake.
    case reading(StressScore)
    /// The average of the readings in the clock hour starting at `hourStart`.
    case hourly(hourStart: Date, averageStress: Int, readings: Int)
    /// Stress is high, or still high (`HighStressAlerts`).
    case highStress(HighStressAlerts.Kind, score: StressScore)
    /// Stress left the high band it was in for the hour or so before.
    case eased(from: StressLevel, to: StressLevel, score: StressScore)
    case sleep(SleepNote)
    /// The waking day since `wake`. The app adds steps and exercise.
    case dailyReview(wake: Date, averageStress: Int?, sleep: SleepNote?)
}

public enum NotificationPlanner {
    public struct Input: Sendable {
        /// HRV readings of the last day and a half at least.
        public var hrv: [HRVSample]
        public var restingHR: [RestingHRSample]
        public var workouts: [DateInterval]
        /// Health's sleep records of the last two weeks, for the schedule and the sleep need.
        public var sleep: [SleepSegment]
        public var baseline: Baseline

        public init(hrv: [HRVSample], restingHR: [RestingHRSample], workouts: [DateInterval], sleep: [SleepSegment], baseline: Baseline) {
            self.hrv = hrv
            self.restingHR = restingHR
            self.workouts = workouts
            self.sleep = sleep
            self.baseline = baseline
        }
    }

    /// A reading older than this is no longer news. iPhone hears about new
    /// Watch data in batches, often an hour or more late.
    public static let readingMaxAge: TimeInterval = 2 * 3600
    /// At most one reading notification per hour (a few minutes' slack for
    /// HealthKit's hourly deliveries).
    public static let readingGap: TimeInterval = 55 * 60
    /// At most one "stress has eased" in this time. High stress has its own
    /// rhythm, see `HighStressAlerts`.
    public static let easedGap: TimeInterval = 2 * 3600
    public static let hourlyMinimumReadings = 3
    /// The sleep summary is sent within this long of waking up.
    public static let sleepMaxAge: TimeInterval = 8 * 3600
    /// The review goes out about an hour before the usual bedtime...
    public static let reviewLead = 60
    /// ...but no earlier than this long after waking up...
    public static let reviewMinimumDay: TimeInterval = 6 * 3600
    /// ...and not at all once this much later than planned. With a learned
    /// schedule the window closes at the usual bedtime (`reviewLead`), and
    /// never while the person is likely asleep.
    public static let reviewWindow: TimeInterval = 3 * 3600
    /// Without any sleep records the review goes out at 9 PM.
    public static let defaultReviewMinute = 21 * 60

    /// What is due now, in the order to post it. Updates `ledger` for what it returns.
    public static func plan(
        _ input: Input,
        preferences: NotificationPreferences,
        ledger: inout NotificationLedger,
        now: Date,
        calendar: Calendar = .current
    ) -> [PlannedNotification] {
        var result: [PlannedNotification] = []
        let sessions = SleepAnalyzer.sleepSessions(input.sleep)
        let schedule = SleepSchedule.learn(sessions: sessions, now: now, calendar: calendar)
        let likelyAsleep = schedule?.isLikelyAsleep(at: now, sessions: sessions, calendar: calendar) ?? false
        let scores = awakeScores(input, now: now, sessions: sessions, calendar: calendar)
        let lastSleep = latestMainSleep(sessions: sessions, segments: input.sleep, now: now)

        // Sleep summary: once per main sleep, soon after waking.
        if preferences.sleep, let sleep = lastSleep,
           sleep.end > (ledger.lastSleepEnd ?? .distantPast),
           now.timeIntervalSince(sleep.end) <= sleepMaxAge {
            result.append(.sleep(sleep))
            ledger.lastSleepEnd = sleep.end
        }

        if !likelyAsleep {
            // Hourly summary of the last full clock hour.
            var hourlyLevel: StressLevel?
            if preferences.hourly, let thisHour = calendar.dateInterval(of: .hour, for: now)?.start,
               let lastHour = calendar.date(byAdding: .hour, value: -1, to: thisHour),
               lastHour > (ledger.lastHourStart ?? .distantPast) {
                let inHour = scores.filter { $0.date >= lastHour && $0.date < thisHour }
                if inHour.count >= hourlyMinimumReadings {
                    let average = Int((Double(inHour.map(\.value).reduce(0, +)) / Double(inHour.count)).rounded())
                    result.append(.hourly(hourStart: lastHour, averageStress: average, readings: inHour.count))
                    ledger.lastHourStart = lastHour
                    hourlyLevel = StressLevel(score: average)
                }
            }

            if let newest = scores.last,
               newest.date > (ledger.lastReading ?? .distantPast),
               now.timeIntervalSince(newest.date) <= readingMaxAge {
                var highStress = ledger.highStress ?? HighStressAlerts()
                let alert = preferences.changes && !preferences.watchSendsHighStress
                    ? highStress.next(scores: scores, now: now) : nil
                ledger.highStress = highStress

                if let alert {
                    result.append(.highStress(alert, score: newest))
                    ledger.lastReading = newest.date
                    ledger.lastReadingSentAt = now
                } else if preferences.changes,
                          now.timeIntervalSince(ledger.lastChangeSentAt ?? .distantPast) >= easedGap,
                          let shift = easing(in: scores) {
                    result.append(.eased(from: shift.from, to: shift.to, score: newest))
                    ledger.lastChangeSentAt = now
                    ledger.lastReading = newest.date
                    ledger.lastReadingSentAt = now
                } else if preferences.readings,
                          now.timeIntervalSince(ledger.lastReadingSentAt ?? .distantPast) >= readingGap {
                    // The hourly summary already says the same thing.
                    if hourlyLevel != newest.level {
                        result.append(.reading(newest))
                    }
                    ledger.lastReading = newest.date
                    ledger.lastReadingSentAt = now
                }
            }
        }

        if preferences.dailyReview,
           !likelyAsleep,
           let review = review(scores: scores, lastSleep: lastSleep, schedule: schedule, ledger: ledger, now: now, calendar: calendar) {
            result.append(review)
            if case .dailyReview(let wake, _, _) = review { ledger.lastReviewDay = wake }
        }
        return result
    }

    /// Scores of the readings taken awake in the last 36 hours, oldest first.
    /// Not only today's: a late sleeper's waking day runs past midnight.
    static func awakeScores(_ input: Input, now: Date, sessions: [DateInterval], calendar: Calendar) -> [StressScore] {
        let since = now.addingTimeInterval(-36 * 3600)
        let recent = input.hrv.filter { $0.date >= since && $0.date <= now }
        let awake = SleepAnalyzer.split(recent, sessions: sessions).awake
        let startOfToday = calendar.startOfDay(for: now)
        let restingHR = input.restingHR
            .filter { $0.date >= startOfToday && $0.date <= now }
            .max { $0.date < $1.date }?
            .bpm
        return StressScorer().scores(for: awake, restingHR: restingHR, workouts: input.workouts, baseline: input.baseline)
    }

    /// The newest reading's level, and the typical level of the hour or so
    /// before it, when that was High and the newest is not. A single reading
    /// is backed up by the one before it when there is one within 20 minutes,
    /// so one noisy reading does not announce anything.
    static func easing(in scores: [StressScore]) -> (from: StressLevel, to: StressLevel)? {
        guard let newest = scores.last else { return nil }
        let to = newest.level
        if scores.count >= 2 {
            let previous = scores[scores.count - 2]
            if newest.date.timeIntervalSince(previous.date) <= 20 * 60, previous.level != to { return nil }
        }
        let earlier = scores.filter {
            $0.date <= newest.date.addingTimeInterval(-15 * 60) && $0.date >= newest.date.addingTimeInterval(-2 * 3600)
        }
        guard earlier.count >= 2, let median = Statistics.median(earlier.map { Double($0.value) }) else { return nil }
        let from = StressLevel(score: Int(median.rounded()))
        guard from == .high, to != .high else { return nil }
        return (from, to)
    }

    /// The newest sleep of at least 3 hours that has ended.
    static func latestMainSleep(sessions: [DateInterval], segments: [SleepSegment], now: Date) -> SleepNote? {
        let main = sessions.filter { $0.end <= now }.compactMap { session -> SleepNote? in
            let asleep = asleepTime(in: session, segments: segments)
            guard asleep >= SleepSchedule.mainSleepMinimum else { return nil }
            return SleepNote(start: session.start, end: session.end, asleep: asleep, performance: 0)
        }
        guard let last = main.last else { return nil }
        let earlier = main.dropLast().filter { $0.end > last.end.addingTimeInterval(-14 * 24 * 3600) }
        let nights = earlier.map {
            SleepNight(start: $0.start, end: $0.end, asleep: $0.asleep, deep: 0, rem: 0, core: 0, awake: 0)
        }
        let need = SleepAnalyzer.sleepNeed(recentNights: nights)
        return SleepNote(start: last.start, end: last.end, asleep: last.asleep,
                         performance: need > 0 ? min(last.asleep / need, 1) : 0)
    }

    /// Asleep time inside `session`, counting staged records only where any exist.
    static func asleepTime(in session: DateInterval, segments: [SleepSegment]) -> TimeInterval {
        let inside = segments.compactMap { segment -> SleepSegment? in
            guard segment.stage.isAsleep else { return nil }
            let start = max(segment.start, session.start)
            let end = min(segment.end, session.end)
            return end > start ? SleepSegment(start: start, end: end, stage: segment.stage) : nil
        }
        let staged = inside.filter(\.stage.hasStageDetail)
        return SleepAnalyzer.union(staged.isEmpty ? inside : staged)
    }

    /// The review of the waking day, due an hour before the usual bedtime.
    static func review(
        scores: [StressScore],
        lastSleep: SleepNote?,
        schedule: SleepSchedule?,
        ledger: NotificationLedger,
        now: Date,
        calendar: Calendar
    ) -> PlannedNotification? {
        // The waking day starts when the last main sleep ended; without sleep
        // records, or none in the last day, at midnight.
        let recentSleep = lastSleep.flatMap { now.timeIntervalSince($0.end) < 24 * 3600 ? $0 : nil }
        let wake = recentSleep?.end ?? calendar.startOfDay(for: now)
        guard wake > (ledger.lastReviewDay ?? .distantPast) else { return nil }

        let minute = schedule.map { ($0.bedtime - reviewLead + 1440) % 1440 } ?? defaultReviewMinute
        let earliest = recentSleep == nil ? wake : wake.addingTimeInterval(reviewMinimumDay)
        guard var due = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: earliest) else { return nil }
        if due < earliest, let next = calendar.date(byAdding: .day, value: 1, to: due) { due = next }
        // A review that was already due before notifications were switched on is not sent late.
        guard due > (ledger.startedAt ?? .distantPast) else { return nil }
        // Closes at the usual bedtime: a review that arrives after it would
        // reach someone who has probably gone to bed.
        let window = schedule == nil ? reviewWindow : TimeInterval(reviewLead * 60)
        guard now >= due, now.timeIntervalSince(due) < window else { return nil }

        let today = scores.filter { $0.date >= wake && $0.date <= now }
        let average = today.count >= hourlyMinimumReadings
            ? Int((Double(today.map(\.value).reduce(0, +)) / Double(today.count)).rounded())
            : nil
        return .dailyReview(wake: wake, averageStress: average, sleep: recentSleep)
    }
}
