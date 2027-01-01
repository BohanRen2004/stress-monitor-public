import Foundation

/// Sleep, recovery, strain and stress for one calendar day.
public struct DaySummary: Sendable, Equatable, Identifiable {
    public var id: Date { day }

    /// Start of the day.
    public let day: Date
    /// All sleep of this day, see `SleepAnalyzer.night`.
    public let sleep: SleepNight?
    public let sleepNeed: TimeInterval
    public let sleepPerformance: Double?
    public let recovery: RecoveryScore?
    public let strain: StrainScore
    /// Mean stress score of the day's HRV readings taken awake.
    public let averageStress: Double?
}

/// Everything needed for the Today screen and its trends.
public struct DailyReport: Sendable, Equatable {
    /// Oldest first; the last entry is today.
    public let days: [DaySummary]
    /// Today for the cards at the top. The same as `days.last`, except that
    /// before today's sleep it still shows the sleep and recovery you are
    /// living on (see `todaySleepIsFromYesterday`).
    public let today: DaySummary?
    /// True when `today` shows the sleep that ended yesterday, because none
    /// has ended today yet. That is the normal state after midnight for
    /// someone who goes to bed late.
    public let todaySleepIsFromYesterday: Bool
    /// Missed sleep over the last 7 nights.
    public let sleepDebt: TimeInterval
    public let readiness: ReadinessAdvice?
    /// Mean load of the earlier days, see `DailyAnalyzer.usualLoad`.
    public let usualLoad: Double?
    /// How hard to go today. Nil without a recovery.
    public let plan: DayPlan?
    /// Enough nights are known to score one. Without a recovery it is then
    /// only last night that is missing.
    public let knowsYourNights: Bool
}

extension DailyReport {
    /// The day a journal entry made now belongs to: the day before the next
    /// sleep, whose recovery the tags are compared with. That is today, except
    /// before a late sleeper has slept (`todaySleepIsFromYesterday`): at 2 AM
    /// with bedtime at 5 AM, tonight's sleep still follows yesterday.
    public var journalDay: Date? {
        guard let last = days.last else { return nil }
        if todaySleepIsFromYesterday, days.count >= 2 { return days[days.count - 2].day }
        return last.day
    }
}

public enum DailyAnalyzer {
    /// A sleep that ended longer ago than this no longer stands in for today's.
    public static let lastSleepLimit: TimeInterval = 20 * 3600

    /// A day with less heart rate than this says nothing about how active it was.
    static let minimumMinutesMeasured = 4 * 60.0
    static let minimumLoadDays = 5

    /// Mean load of the days before today, rest days included. Nil with fewer
    /// than 5 days on which the Watch was worn.
    static func usualLoad(earlier days: [DaySummary]) -> Double? {
        let loads = days.filter { $0.strain.minutesMeasured >= minimumMinutesMeasured }.map(\.strain.trimp)
        guard loads.count >= minimumLoadDays else { return nil }
        return loads.reduce(0, +) / Double(loads.count)
    }

    /// Builds summaries for the last `dayCount` days, ending today.
    ///
    /// Past days are scored against today's baselines, which is a
    /// simplification: it shows how each day compares with your current normal.
    ///
    /// - Parameters:
    ///   - hrv: Every usable reading. Sleep decides which ones were taken
    ///     awake (stress) and which asleep (recovery).
    ///   - baseline: The stress baseline, of readings taken awake.
    ///   - overnightBaseline: From `BaselineBuilder.buildOvernight`. Without
    ///     it, or for a night with no readings taken asleep, recovery falls
    ///     back to a waking estimate against `baseline`.
    ///   - history: On the Watch, what the iPhone knows about the last weeks.
    ///     It replaces what would otherwise come from the readings passed in.
    public static func report(
        dayCount: Int = 14,
        now: Date,
        sleepSegments: [SleepSegment],
        hrv: [HRVSample],
        heartRate: [HeartRateSample],
        restingHR: [RestingHRSample],
        workouts: [DateInterval],
        baseline: Baseline?,
        overnightBaseline: Baseline? = nil,
        maxHeartRate: Double,
        history: RecoveryHistory? = nil,
        calendar: Calendar = .current
    ) -> DailyReport {
        let today = calendar.startOfDay(for: now)
        let days = (0..<dayCount).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }

        func night(daysAgo offset: Int) -> SleepNight? {
            calendar.date(byAdding: .day, value: -offset, to: today)
                .flatMap { SleepAnalyzer.night(endingOn: $0, segments: sleepSegments, calendar: calendar) }
        }
        let need = history?.sleepNeed ?? SleepAnalyzer.sleepNeed(recentNights: (0..<14).compactMap(night(daysAgo:)))
        let scorer = StressScorer()
        let sessions = SleepAnalyzer.sleepSessions(sleepSegments)
        let readings = SleepAnalyzer.split(hrv, sessions: sessions)
        // Recovery describes a sleep. Someone who records sleep gets it only
        // for a recorded sleep; without any sleep data the morning stands in.
        let recordsSleep = !sessions.isEmpty

        let summaries = days.map { day -> DaySummary in
            let dayEnd = min(calendar.date(byAdding: .day, value: 1, to: day)!, now)
            let night = SleepAnalyzer.night(endingOn: day, segments: sleepSegments, calendar: calendar)
            let performance = night.map { SleepAnalyzer.performance($0, need: need) }
            let dayRestingHR = restingHR.filter { $0.date >= day && $0.date < dayEnd }.max { $0.date < $1.date }?.bpm

            var recovery: RecoveryScore?
            if let overnightBaseline, let night,
               let overnight = RecoveryCalculator.overnightHRV(asleep: readings.asleep, night: night) {
                // Like with like: last night's sleeping HRV against other nights'.
                recovery = RecoveryCalculator.score(
                    nightlyHRVMs: overnight,
                    restingHR: dayRestingHR,
                    sleepPerformance: performance,
                    baseline: overnightBaseline
                )
            } else if let baseline, night != nil || !recordsSleep,
                      let nightly = RecoveryCalculator.nightlyHRV(samples: readings.awake, night: night, day: day, calendar: calendar) {
                // No sleeping readings to go on (the first nights, or the Watch
                // was off overnight): waking readings against waking readings.
                recovery = RecoveryCalculator.score(
                    nightlyHRVMs: nightly,
                    restingHR: dayRestingHR,
                    sleepPerformance: performance,
                    baseline: baseline
                )
            }

            var averageStress: Double?
            if let baseline {
                let scores = scorer.scores(
                    for: readings.awake.filter { $0.date >= day && $0.date < dayEnd },
                    restingHR: dayRestingHR,
                    workouts: workouts,
                    baseline: baseline
                )
                if !scores.isEmpty {
                    averageStress = Double(scores.map(\.value).reduce(0, +)) / Double(scores.count)
                }
            }

            return DaySummary(
                day: day,
                sleep: night,
                sleepNeed: need,
                sleepPerformance: performance,
                recovery: recovery,
                strain: StrainCalculator.strain(samples: heartRate, from: day, to: dayEnd, maxHeartRate: maxHeartRate),
                averageStress: averageStress
            )
        }

        // Until today's sleep is recorded, the sleep that ended yesterday is
        // still the one you are living on. Someone who sleeps from 5 AM to
        // 2 PM would otherwise see an empty screen from midnight to bedtime.
        var current = summaries.last
        var sleepIsFromYesterday = false
        if let latest = current, latest.sleep?.isOnlyADoze(before: latest.day) ?? true, summaries.count >= 2 {
            let previous = summaries[summaries.count - 2]
            if let lastSleep = previous.sleep, now.timeIntervalSince(lastSleep.end) < lastSleepLimit {
                current = DaySummary(
                    day: latest.day,
                    sleep: lastSleep,
                    sleepNeed: latest.sleepNeed,
                    sleepPerformance: previous.sleepPerformance,
                    recovery: previous.recovery,
                    strain: latest.strain,
                    averageStress: latest.averageStress
                )
                sleepIsFromYesterday = true
            }
        }

        let debt = (0..<7).reduce(0.0) { total, offset in
            let day = calendar.date(byAdding: .day, value: -offset, to: today)
            let asleep = night(daysAgo: offset)?.asleep ?? history?.nights.first { $0.day == day }?.asleep
            return total + (asleep.map { max(0, need - $0) } ?? 0)
        }
        let usualLoad = history == nil ? Self.usualLoad(earlier: Array(summaries.dropLast())) : history?.usualLoad
        let readiness = current?.recovery.map { ReadinessAdvice.make(recovery: $0, sleepDebt: debt, usualLoad: usualLoad) }

        // A day of moving about runs from waking up, not from midnight.
        let wake = current?.sleep?.end
        var plan: DayPlan?
        if let recovery = current?.recovery, let readiness {
            let load = StrainCalculator.strain(samples: heartRate, from: wake ?? today, to: now, maxHeartRate: maxHeartRate).trimp
            plan = DayPlan(recovery: recovery, advice: readiness, load: load,
                           isLate: DayPlan.isLate(now: now, wake: wake, calendar: calendar))
        }

        return DailyReport(
            days: summaries,
            today: current,
            todaySleepIsFromYesterday: sleepIsFromYesterday,
            sleepDebt: debt,
            readiness: readiness,
            usualLoad: usualLoad,
            plan: plan,
            knowsYourNights: overnightBaseline != nil
        )
    }
}
