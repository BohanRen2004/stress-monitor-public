import Foundation
import XCTest
@testable import StressCore

/// What the iPhone notifies about, and when, for someone who sleeps from
/// 5 AM to 2 PM and whose Watch writes a reading every 5 minutes.
final class NotificationPlannerTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private lazy var midnight = calendar.date(from: DateComponents(year: 2026, month: 12, day: 10))!

    /// `h` hours after midnight today; negative for yesterday.
    private func hours(_ h: Double) -> Date { midnight.addingTimeInterval(h * 3600) }

    /// `h`:`m` today in whole minutes, so dates compare exactly.
    private func at(_ h: Int, _ m: Int = 0) -> Date { midnight.addingTimeInterval(Double(h * 60 + m) * 60) }

    /// HRV only: 50 ms scores 30 (Low), 40 ms 60 (Moderate), 33 ms 85 (High).
    private let baseline = Baseline(lnHRVMedian: log(50), lnHRVSpread: 0.15, restingHRMedian: nil,
                                    restingHRSpread: nil, daysOfData: 20, isCalibrated: true)

    /// Sleep from 5 AM to 2 PM on the 5 days before today, and today too when asked.
    private func sleep(today: Bool) -> [SleepSegment] {
        let days = today ? Array(0...5) : Array(1...5)
        return days.map { d in
            SleepSegment(start: hours(Double(-24 * d) + 5), end: hours(Double(-24 * d) + 14), stage: .core)
        }
    }

    /// Five-minute readings from `from` up to and including `to`.
    private func readings(from: Date, to: Date, ms: Double) -> [HRVSample] {
        stride(from: 0.0, through: to.timeIntervalSince(from), by: 300).map {
            HRVSample(date: from.addingTimeInterval($0), sdnnMs: ms, duration: 300)
        }
    }

    private func input(_ hrv: [HRVSample], sleepToday: Bool = true) -> NotificationPlanner.Input {
        NotificationPlanner.Input(hrv: hrv, restingHR: [], workouts: [], sleep: sleep(today: sleepToday), baseline: baseline)
    }

    private func only(_ keep: (inout NotificationPreferences) -> Void) -> NotificationPreferences {
        var preferences = NotificationPreferences(readings: false, hourly: false, sleep: false, changes: false, dailyReview: false)
        keep(&preferences)
        return preferences
    }

    // MARK: - Sleep schedule

    func testLearnsALateSleepersSchedule() {
        let sessions = SleepAnalyzer.sleepSessions(sleep(today: false))
        let schedule = SleepSchedule.learn(sessions: sessions, now: hours(8), calendar: calendar)
        XCTAssertEqual(schedule, SleepSchedule(bedtime: 5 * 60, wakeTime: 14 * 60))

        // 8 AM, today's sleep not yet written by the Watch: likely asleep.
        XCTAssertEqual(schedule?.isLikelyAsleep(at: hours(8), sessions: sessions, calendar: calendar), true)
        // 3 PM is the usual waking day.
        XCTAssertEqual(schedule?.isLikelyAsleep(at: hours(15), sessions: sessions, calendar: calendar), false)
        // Woke up early and the Watch already wrote this morning's sleep.
        let early = SleepAnalyzer.sleepSessions(sleep(today: false) + [SleepSegment(start: hours(5), end: hours(7.5), stage: .core)])
        XCTAssertEqual(schedule?.isLikelyAsleep(at: hours(8), sessions: early, calendar: calendar), false)
    }

    func testNoScheduleFromTooFewSleeps() {
        let two = Array(sleep(today: false).prefix(2))
        XCTAssertNil(SleepSchedule.learn(sessions: SleepAnalyzer.sleepSessions(two), now: hours(8), calendar: calendar))
    }

    func testCircularMeanAcrossMidnight() {
        XCTAssertEqual(SleepSchedule.circularMean([23 * 60 + 30, 30]), 0)
    }

    // MARK: - Readings

    func testReadingNotificationAtMostHourly() {
        var ledger = NotificationLedger()
        let preferences = only { $0.readings = true }

        var plan = NotificationPlanner.plan(input(readings(from: at(15), to: at(16), ms: 50)), preferences: preferences,
                                            ledger: &ledger, now: at(16, 10), calendar: calendar)
        guard case .reading(let score)? = plan.first, plan.count == 1 else { return XCTFail("\(plan)") }
        XCTAssertEqual(score.date, hours(16))
        XCTAssertEqual(score.value, 30)

        // Half an hour later: too soon for another.
        plan = NotificationPlanner.plan(input(readings(from: at(15), to: at(16, 35), ms: 50)), preferences: preferences,
                                        ledger: &ledger, now: at(16, 40), calendar: calendar)
        XCTAssertEqual(plan, [])

        // An hour later: the newest reading.
        plan = NotificationPlanner.plan(input(readings(from: at(15), to: at(17, 5), ms: 50)), preferences: preferences,
                                        ledger: &ledger, now: at(17, 10), calendar: calendar)
        guard case .reading(let later)? = plan.first else { return XCTFail("\(plan)") }
        XCTAssertEqual(later.date, at(17, 5))
    }

    func testNothingAboutReadingsWhileUsuallyAsleep() {
        // 8 AM, the Watch has not written today's sleep yet, so these
        // readings look like waking ones.
        var ledger = NotificationLedger()
        let plan = NotificationPlanner.plan(input(readings(from: at(7), to: at(8), ms: 60), sleepToday: false),
                                            preferences: NotificationPreferences(), ledger: &ledger,
                                            now: at(8, 10), calendar: calendar)
        XCTAssertEqual(plan, [])
    }

    func testOldReadingIsNotNews() {
        var ledger = NotificationLedger()
        let plan = NotificationPlanner.plan(input(readings(from: at(15), to: at(16), ms: 50)), preferences: only { $0.readings = true },
                                            ledger: &ledger, now: hours(18.5), calendar: calendar)
        XCTAssertEqual(plan, [])
    }

    // MARK: - Hourly

    func testHourlySummaryOncePerHour() {
        var ledger = NotificationLedger()
        let preferences = only { $0.hourly = true }
        let data = input(readings(from: at(15), to: at(16), ms: 40))
        var plan = NotificationPlanner.plan(data, preferences: preferences, ledger: &ledger,
                                            now: at(16, 10), calendar: calendar)
        XCTAssertEqual(plan, [.hourly(hourStart: hours(15), averageStress: 60, readings: 12)])

        plan = NotificationPlanner.plan(data, preferences: preferences, ledger: &ledger,
                                        now: at(16, 30), calendar: calendar)
        XCTAssertEqual(plan, [])
    }

    func testHourlySummaryReplacesSameLevelReading() {
        var ledger = NotificationLedger()
        let plan = NotificationPlanner.plan(input(readings(from: at(15), to: at(16, 5), ms: 50)),
                                            preferences: NotificationPreferences(), ledger: &ledger,
                                            now: at(16, 10), calendar: calendar)
        XCTAssertTrue(plan.contains(.hourly(hourStart: hours(15), averageStress: 30, readings: 12)), "\(plan)")
        XCTAssertFalse(plan.contains { if case .reading = $0 { true } else { false } }, "\(plan)")
        // Still counts as sent, so it does not come an hour later.
        XCTAssertEqual(ledger.lastReading, at(16, 5))
    }

    // MARK: - Changes

    func testStressEasingFromHigh() {
        var ledger = NotificationLedger()
        let hrv = readings(from: at(15), to: at(15, 50), ms: 33) + readings(from: at(16), to: at(16, 5), ms: 50)
        let plan = NotificationPlanner.plan(input(hrv), preferences: only { $0.changes = true }, ledger: &ledger,
                                            now: at(16, 10), calendar: calendar)
        guard case let .eased(from, to, score)? = plan.first, plan.count == 1 else { return XCTFail("\(plan)") }
        XCTAssertEqual(from, .high)
        XCTAssertEqual(to, .low)
        XCTAssertEqual(score.date, at(16, 5))
    }

    func testOneNoisyReadingIsNotAChange() {
        var ledger = NotificationLedger()
        let hrv = readings(from: at(15), to: at(16), ms: 33) + readings(from: at(16, 5), to: at(16, 5), ms: 50)
        let plan = NotificationPlanner.plan(input(hrv), preferences: only { $0.changes = true }, ledger: &ledger,
                                            now: at(16, 10), calendar: calendar)
        XCTAssertEqual(plan, [])
    }

    // MARK: - High stress

    /// One planner run with 5-minute readings up to `now`.
    private func alerts(_ hrv: [HRVSample], at now: Date, ledger: inout NotificationLedger, onWatch: Bool = false) -> [HighStressAlerts.Kind] {
        var preferences = only { $0.changes = true }
        preferences.watchSendsHighStress = onWatch
        return NotificationPlanner.plan(input(hrv.filter { $0.date <= now }), preferences: preferences,
                                        ledger: &ledger, now: now, calendar: calendar)
            .compactMap { if case let .highStress(kind, _) = $0 { kind } else { nil } }
    }

    func testStayingHighAlertsAboutEvery30MinutesThreeTimes() {
        var ledger = NotificationLedger()
        let hrv = readings(from: at(15), to: at(19), ms: 33)
        var sent: [Date: HighStressAlerts.Kind] = [:]
        // The app wakes every 15 minutes for 4 hours.
        for minute in stride(from: 0, through: 240, by: 15) {
            let now = at(15, minute)
            for kind in alerts(hrv, at: now, ledger: &ledger) { sent[now] = kind }
        }
        // 3 in a row, quiet for 2 hours, then it starts over.
        XCTAssertEqual(sent, [at(15): .first, at(15, 30): .still, at(16): .last,
                              at(18): .first, at(18, 30): .still, at(19): .last])
    }

    func testEasingStartsOver() {
        var ledger = NotificationLedger()
        let hrv = readings(from: at(15), to: at(16, 5), ms: 33) + readings(from: at(16, 10), to: at(16, 25), ms: 50)
            + readings(from: at(16, 30), to: at(17), ms: 33)
        XCTAssertEqual(alerts(hrv, at: at(15), ledger: &ledger), [.first])
        XCTAssertEqual(alerts(hrv, at: at(15, 30), ledger: &ledger), [.still])
        XCTAssertEqual(alerts(hrv, at: at(16), ledger: &ledger), [.last])
        // High again at 4:30, backed up at 4:35: a new stretch, not silence.
        XCTAssertEqual(alerts(hrv, at: at(16, 30), ledger: &ledger), [])
        XCTAssertEqual(alerts(hrv, at: at(16, 35), ledger: &ledger), [.first])
    }

    func testDippingToModerateDoesNotStartOver() {
        var ledger = NotificationLedger()
        // 40 ms scores 60: below High, but not clearly eased.
        let hrv = readings(from: at(15), to: at(16, 5), ms: 33) + readings(from: at(16, 10), to: at(16, 25), ms: 40)
            + readings(from: at(16, 30), to: at(17), ms: 33)
        for minute in [0, 30, 60] { XCTAssertEqual(alerts(hrv, at: at(15, minute), ledger: &ledger).count, 1) }
        XCTAssertEqual(alerts(hrv, at: at(16, 45), ledger: &ledger), [])
    }

    func testOneNoisyHighReadingIsNoAlertButALoneOneIs() {
        var ledger = NotificationLedger()
        let noisy = readings(from: at(15), to: at(16), ms: 50) + readings(from: at(16, 5), to: at(16, 5), ms: 33)
        XCTAssertEqual(alerts(noisy, at: at(16, 10), ledger: &ledger), [])
        // An older watch: readings hours apart.
        ledger = NotificationLedger()
        let sparse = readings(from: at(15), to: at(15), ms: 50) + readings(from: at(18), to: at(18), ms: 33)
        XCTAssertEqual(alerts(sparse, at: at(18, 10), ledger: &ledger), [.first])
    }

    func testWatchAlertsAreNotRepeatedOnThePhone() {
        var ledger = NotificationLedger()
        let hrv = readings(from: at(15), to: at(16), ms: 33)
        XCTAssertEqual(alerts(hrv, at: at(16), ledger: &ledger, onWatch: true), [])
    }

    func testLedgerFromAnOlderVersionStillLoads() throws {
        let old = Data(#"{"lastReading":700000000}"#.utf8)
        let ledger = try JSONDecoder().decode(NotificationLedger.self, from: old)
        XCTAssertNotNil(ledger.lastReading)
        XCTAssertNil(ledger.highStress)
    }

    // MARK: - Sleep and daily review

    func testSleepSummaryOnceAfterWaking() {
        var ledger = NotificationLedger()
        let preferences = only { $0.sleep = true }
        var plan = NotificationPlanner.plan(input([]), preferences: preferences, ledger: &ledger,
                                            now: hours(14.5), calendar: calendar)
        guard case .sleep(let note)? = plan.first, plan.count == 1 else { return XCTFail("\(plan)") }
        XCTAssertEqual(note.end, hours(14))
        XCTAssertEqual(note.asleep, 9 * 3600, accuracy: 1)
        // Need is the median of the earlier sleeps (9 h), so 100%.
        XCTAssertEqual(note.performance, 1, accuracy: 0.001)

        plan = NotificationPlanner.plan(input([]), preferences: preferences, ledger: &ledger,
                                        now: hours(15), calendar: calendar)
        XCTAssertEqual(plan, [])
    }

    func testDailyReviewAnHourBeforeUsualBedtime() {
        // Waking day from yesterday 2 PM; at 4:30 AM today, bedtime is usually 5 AM.
        var ledger = NotificationLedger()
        let preferences = only { $0.dailyReview = true }
        let hrv = readings(from: at(-4), to: at(-2), ms: 50)
        var plan = NotificationPlanner.plan(input(hrv, sleepToday: false), preferences: preferences, ledger: &ledger,
                                            now: hours(4.5), calendar: calendar)
        guard case let .dailyReview(wake, average, sleep)? = plan.first, plan.count == 1 else { return XCTFail("\(plan)") }
        XCTAssertEqual(wake, hours(-10))
        XCTAssertEqual(average, 30)
        XCTAssertEqual(sleep?.end, hours(-10))

        plan = NotificationPlanner.plan(input(hrv, sleepToday: false), preferences: preferences, ledger: &ledger,
                                        now: hours(4.75), calendar: calendar)
        XCTAssertEqual(plan, [])
    }

    func testNoDailyReviewEarlyInTheWakingDay() {
        var ledger = NotificationLedger()
        // 9 PM yesterday: a clock-based review would go out now; this sleeper's goes out at 4 AM.
        let plan = NotificationPlanner.plan(input(readings(from: at(-4), to: at(-3, -30), ms: 50), sleepToday: false),
                                            preferences: only { $0.dailyReview = true }, ledger: &ledger,
                                            now: hours(-3), calendar: calendar)
        XCTAssertEqual(plan, [])
    }

    // MARK: - Switching on, and bedtime

    func testSwitchingOnAnnouncesNothingFromBefore() {
        // Switched on at 4:05 PM: this afternoon's wake-up (2 PM), the hour
        // 3-4 PM, and a drop from High at 4 PM all happened before.
        var ledger = NotificationLedger.startingAt(at(16, 5), calendar: calendar)
        let before = readings(from: at(15), to: at(15, 50), ms: 33) + readings(from: at(16), to: at(16), ms: 50)
        var plan = NotificationPlanner.plan(input(before), preferences: NotificationPreferences(), ledger: &ledger,
                                            now: at(16, 5), calendar: calendar)
        XCTAssertEqual(plan, [])

        // An hour later only the new reading counts. The hour 4-5 PM began
        // before switching on, so it gets no summary either.
        let later = before + readings(from: at(16, 5), to: at(17, 5), ms: 50)
        plan = NotificationPlanner.plan(input(later), preferences: NotificationPreferences(), ledger: &ledger,
                                        now: at(17, 10), calendar: calendar)
        guard case .reading(let score)? = plan.first, plan.count == 1 else { return XCTFail("\(plan)") }
        XCTAssertEqual(score.date, at(17, 5))

        // Tonight's review still comes: it falls due after switching on.
        plan = NotificationPlanner.plan(input(later), preferences: only { $0.dailyReview = true }, ledger: &ledger,
                                        now: at(28, 30), calendar: calendar)
        guard case .dailyReview(let wake, _, _)? = plan.first else { return XCTFail("\(plan)") }
        XCTAssertEqual(wake, at(14))
    }

    func testReviewAlreadyDueWhenSwitchedOnIsNotSentLate() {
        // Due at 4 AM; switched on at 4:20.
        var ledger = NotificationLedger.startingAt(at(4, 20), calendar: calendar)
        let plan = NotificationPlanner.plan(input(readings(from: at(-4), to: at(-2), ms: 50), sleepToday: false),
                                            preferences: only { $0.dailyReview = true }, ledger: &ledger,
                                            now: at(4, 30), calendar: calendar)
        XCTAssertEqual(plan, [])
    }

    func testDailyReviewWindowClosesAtUsualBedtime() {
        let hrv = readings(from: at(-4), to: at(-2), ms: 50)
        // Usual bedtime 5 AM: the first chance after 4 AM is 5:10, too late.
        var ledger = NotificationLedger()
        var plan = NotificationPlanner.plan(input(hrv, sleepToday: false), preferences: only { $0.dailyReview = true },
                                            ledger: &ledger, now: at(5, 10), calendar: calendar)
        XCTAssertEqual(plan, [])
        // 4:55 is still before bedtime.
        ledger = NotificationLedger()
        plan = NotificationPlanner.plan(input(hrv, sleepToday: false), preferences: only { $0.dailyReview = true },
                                        ledger: &ledger, now: at(4, 55), calendar: calendar)
        XCTAssertEqual(plan.count, 1, "\(plan)")
    }
}
