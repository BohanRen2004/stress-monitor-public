import Foundation
import XCTest
@testable import StressCore

final class DayPlanTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private lazy var midnight = calendar.date(from: DateComponents(year: 2026, month: 12, day: 31))!
    private func hours(_ h: Double) -> Date { midnight.addingTimeInterval(h * 3600) }

    private func baseline() -> Baseline {
        Baseline(lnHRVMedian: log(50), lnHRVSpread: 0.15, restingHRMedian: 60, restingHRSpread: 3, daysOfData: 20, isCalibrated: true)
    }

    private func recovery(_ value: Int) -> RecoveryScore {
        RecoveryScore(value: value, zone: RecoveryZone(score: value), hrvPart: 50, restingHRPart: nil, sleepPart: nil, nightlyHRVMs: 50)
    }

    private func plan(_ value: Int, usual: Double? = 100, load: Double, isLate: Bool = false) -> DayPlan {
        DayPlan(recovery: recovery(value), advice: .make(recovery: recovery(value), sleepDebt: 0, usualLoad: usual),
                load: load, isLate: isLate)
    }

    private func assertRange(_ range: ClosedRange<Double>, _ low: Double, _ high: Double, line: UInt = #line) {
        XCTAssertEqual(range.lowerBound, low, accuracy: 0.001, line: line)
        XCTAssertEqual(range.upperBound, high, accuracy: 0.001, line: line)
    }

    func testTargetFollowsRecoveryAndWhatYouAreUsedTo() {
        assertRange(plan(80, load: 0).target, 120, 220)
        assertRange(plan(50, load: 0).target, 70, 130)
        assertRange(plan(20, load: 0).target, 0, 60)
        // Someone who hardly moves, and someone not known yet, start from the floor.
        assertRange(plan(50, usual: 5, load: 0).target, 31.5, 58.5)
        assertRange(plan(50, usual: nil, load: 0).target, 31.5, 58.5)
        // Never more than a very hard day.
        assertRange(plan(80, usual: 900, load: 0).target, 300, 550)
    }

    func testStatus() {
        XCTAssertEqual(plan(50, load: 20).status, .more)
        XCTAssertFalse(plan(80, load: 20).isHeldBackBySleep)
        let tired = ReadinessAdvice.make(recovery: recovery(80), sleepDebt: 3 * 3600, usualLoad: 100)
        XCTAssertTrue(DayPlan(recovery: recovery(80), advice: tired, load: 0, isLate: false).isHeldBackBySleep)
        XCTAssertEqual(plan(50, load: 100).status, .enough)
        XCTAssertEqual(plan(50, load: 131).status, .tooMuch)
        XCTAssertEqual(plan(20, load: 0).status, .rest)
        XCTAssertEqual(plan(20, load: 61).status, .tooMuch)
        XCTAssertEqual(plan(50, load: 20, isLate: true).status, .late)
        XCTAssertEqual(plan(50, load: 100, isLate: true).status, .enough)
    }

    func testMinutesLeadToTheMiddleOfTheTarget() {
        // The middle is 100; 80 is missing.
        XCTAssertEqual(plan(50, load: 20).briskWalkMinutes, 40)
        XCTAssertEqual(plan(50, load: 20).jogMinutes, 25) // 22.9
        // Never a silly 5 minutes, never hours.
        XCTAssertEqual(plan(50, usual: nil, load: 31).jogMinutes, 10)
        XCTAssertEqual(plan(80, usual: 250, load: 0).briskWalkMinutes, 90)
        XCTAssertEqual(plan(80, usual: 250, load: 0).jogMinutes, 60)
        for done in [plan(50, load: 100), plan(20, load: 0), plan(50, load: 20, isLate: true)] {
            XCTAssertNil(done.briskWalkMinutes)
            XCTAssertNil(done.jogMinutes)
        }
    }

    func testLateIsCountedFromWaking() {
        // Up since 2 PM: 1 AM is still mid-day for a late sleeper.
        XCTAssertFalse(DayPlan.isLate(now: hours(25), wake: hours(14), calendar: calendar))
        XCTAssertTrue(DayPlan.isLate(now: hours(22), wake: hours(7), calendar: calendar))
        XCTAssertTrue(DayPlan.isLate(now: hours(22), wake: nil, calendar: calendar))
        XCTAssertFalse(DayPlan.isLate(now: hours(12), wake: nil, calendar: calendar))
    }

    /// One sample a minute from `start`, at 75 % of 190 bpm: zone 3.
    private func run(at start: Date, minutes: Int) -> [HeartRateSample] {
        (0..<minutes).map { HeartRateSample(date: start.addingTimeInterval(Double($0) * 60), bpm: 142.5) }
            + [HeartRateSample(date: start.addingTimeInterval(Double(minutes) * 60), bpm: 60)]
    }

    private func quietDay(_ offset: Double) -> [HeartRateSample] {
        stride(from: 8.0, to: 20, by: 1.0 / 12).map { HeartRateSample(date: hours(offset * 24 + $0), bpm: 65) }
    }

    func testUsualLoadLeavesOutDaysWithoutTheWatch() {
        // Six worn days before today, one of them with a 60-minute run (load
        // 180, a little less for the quiet sample it overlaps), and the rest
        // of the two weeks not worn.
        var heartRate = (1...6).flatMap { quietDay(-Double($0)) }
        heartRate += run(at: hours(-24 + 21), minutes: 60)
        let report = DailyAnalyzer.report(now: hours(12), sleepSegments: [], hrv: [], heartRate: heartRate, restingHR: [],
                                          workouts: [], baseline: baseline(), maxHeartRate: 190, calendar: calendar)
        XCTAssertEqual(report.usualLoad ?? 0, 30, accuracy: 0.01)
        XCTAssertNil(report.plan, "no recovery, no plan")

        let fewer = DailyAnalyzer.report(now: hours(12), sleepSegments: [], hrv: [], heartRate: (1...4).flatMap { quietDay(-Double($0)) },
                                         restingHR: [], workouts: [], baseline: baseline(), maxHeartRate: 190, calendar: calendar)
        XCTAssertNil(fewer.usualLoad)
    }

    func testLoadCountsFromWakingAcrossMidnight() {
        // Slept 5 AM to 1 PM yesterday, ran at 10 PM and again at half past
        // midnight; it is now 2 AM. A run before that sleep belongs to the day before.
        let sleep = [SleepSegment(start: hours(-19), end: hours(-11), stage: .core)]
        let hrv = [HRVSample(date: hours(-15), sdnnMs: 50)]
        let heartRate = run(at: hours(-22), minutes: 30) + run(at: hours(-2), minutes: 20) + run(at: hours(0.5), minutes: 10)
        let report = DailyAnalyzer.report(now: hours(2), sleepSegments: sleep, hrv: hrv, heartRate: heartRate, restingHR: [],
                                          workouts: [], baseline: baseline(), overnightBaseline: baseline(), maxHeartRate: 190, calendar: calendar)
        XCTAssertTrue(report.todaySleepIsFromYesterday)
        XCTAssertEqual(report.plan?.load ?? 0, 90, accuracy: 0.01)
        XCTAssertEqual(report.plan?.isLate, false)
    }

    /// The Watch has two days of its own data and the iPhone's history, and
    /// must come to the same answer.
    func testWatchWithHistoryAgreesWithIPhone() throws {
        var sleep: [SleepSegment] = []
        var hrv: [HRVSample] = []
        var restingHR: [RestingHRSample] = []
        var heartRate: [HeartRateSample] = []
        for day in 0..<30 {
            let start = -24 * Double(day)
            sleep.append(SleepSegment(start: hours(start - 1), end: hours(start + (day % 3 == 0 ? 6 : 7)), stage: .core))
            hrv.append(HRVSample(date: hours(start + 3), sdnnMs: 50 + Double(day % 5) * 3))
            if day > 0 { hrv.append(HRVSample(date: hours(start + 15), sdnnMs: 42 + Double(day % 4))) }
            restingHR.append(RestingHRSample(date: hours(start + 8), bpm: 58 + Double(day % 3)))
            if day < 14 { heartRate += run(at: hours(start + 9), minutes: day % 2 == 0 ? 10 : 40) + (day > 0 ? quietDay(-Double(day)).filter { $0.date > hours(start + 10) } : []) }
        }
        let now = hours(12)
        let phone = DailyAnalysis.make(now: now, sleep: sleep, heartRate: heartRate, hrv: hrv, restingHR: restingHR,
                                       workouts: [], age: 30, calendar: calendar)
        let history = try JSONDecoder().decode(RecoveryHistory.self, from: JSONEncoder().encode(phone.history))
        XCTAssertTrue(history.isUsable(at: now))
        XCTAssertFalse(history.isUsable(at: now.addingTimeInterval(15 * 24 * 3600)))

        let recent = hours(-30)
        let watch = DailyAnalyzer.report(
            dayCount: 2, now: now, sleepSegments: sleep.filter { $0.end > recent }, hrv: hrv.filter { $0.date > recent },
            heartRate: heartRate.filter { $0.date > recent }, restingHR: restingHR.filter { $0.date > recent }, workouts: [],
            baseline: phone.baseline, overnightBaseline: history.overnightBaseline, maxHeartRate: history.maxHeartRate,
            history: history, calendar: calendar
        )
        XCTAssertNotNil(phone.report.plan)
        XCTAssertEqual(watch.plan, phone.report.plan)
        XCTAssertEqual(watch.sleepDebt, phone.report.sleepDebt, accuracy: 1)
        XCTAssertTrue(watch.knowsYourNights)
    }

    func testHeartCheck() {
        var usual = baseline()
        XCTAssertEqual(HeartCheck(bpm: 70, baseline: usual), .unknown)
        usual.readingHRMedian = 66
        usual.readingHRSpread = 4
        XCTAssertEqual(HeartCheck(bpm: 59, baseline: usual), .slower)
        XCTAssertEqual(HeartCheck(bpm: 71, baseline: usual), .usual)
        XCTAssertEqual(HeartCheck(bpm: 73, baseline: usual), .faster)
        XCTAssertEqual(HeartCheck(bpm: 78, baseline: usual), .muchFaster)

        let samples = [(5.0, 110.0), (25, 70), (45, 74)].map { HeartRateSample(date: hours(0).addingTimeInterval($0.0), bpm: $0.1) }
        XCTAssertEqual(HeartCheck.average(samples, startedAt: hours(0)), 72)
        XCTAssertNil(HeartCheck.average(Array(samples.prefix(1)), startedAt: hours(0)))
    }
}
