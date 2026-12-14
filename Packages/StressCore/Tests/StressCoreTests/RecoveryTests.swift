import Foundation
import XCTest
@testable import StressCore

final class RecoveryTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private lazy var today = calendar.date(from: DateComponents(year: 2026, month: 9, day: 30, hour: 14))!
    private lazy var midnight = calendar.startOfDay(for: today)

    private func hours(_ h: Double) -> Date { midnight.addingTimeInterval(h * 3600) }

    private func baseline(hrv: Double = 50, rhr: Double = 60) -> Baseline {
        Baseline(lnHRVMedian: log(hrv), lnHRVSpread: 0.15, restingHRMedian: rhr, restingHRSpread: 3,
                 daysOfData: 20, isCalibrated: true)
    }

    // MARK: Sleep

    func testNightBelongsToTheMorningAndCountsOverlapOnce() {
        let segments = [
            SleepSegment(start: hours(-1), end: hours(2), stage: .core),
            SleepSegment(start: hours(2), end: hours(3.5), stage: .deep),
            SleepSegment(start: hours(3.5), end: hours(3.75), stage: .awake),
            SleepSegment(start: hours(3.75), end: hours(6), stage: .rem),
            // An iPhone "asleep" block over the same night must not double count.
            SleepSegment(start: hours(-1), end: hours(6), stage: .asleepUnspecified),
            // Tomorrow night's sleep is not part of today.
            SleepSegment(start: hours(23), end: hours(30), stage: .core),
        ]
        let night = SleepAnalyzer.night(endingOn: today, segments: segments, calendar: calendar)!
        XCTAssertEqual(night.asleep, 6.75 * 3600, accuracy: 1)
        XCTAssertEqual(night.deep, 1.5 * 3600, accuracy: 1)
        XCTAssertEqual(night.awake, 0.25 * 3600, accuracy: 1)
        XCTAssertEqual(night.start, hours(-1))
        XCTAssertEqual(night.end, hours(6))
        XCTAssertEqual(night.efficiency, 6.75 / 7, accuracy: 0.001)
    }

    func testSleepNeedIsClampedAndDebtAddsUp() {
        func night(_ hoursAsleep: Double) -> SleepNight {
            SleepNight(start: hours(0), end: hours(hoursAsleep), asleep: hoursAsleep * 3600,
                       deep: 0, rem: 0, core: 0, awake: 0)
        }
        XCTAssertEqual(SleepAnalyzer.sleepNeed(recentNights: [night(5)]), 8 * 3600)
        XCTAssertEqual(SleepAnalyzer.sleepNeed(recentNights: [night(5), night(5), night(6)]), 7 * 3600)
        XCTAssertEqual(SleepAnalyzer.sleepNeed(recentNights: [night(8), night(7.5), night(8.5)]), 8 * 3600)
        XCTAssertEqual(SleepAnalyzer.debt(nights: [night(6), night(9), night(7)], need: 8 * 3600), 3 * 3600)
    }

    // MARK: Recovery

    func testRecoveryAtBaselineWithFullSleepIsGreenish() {
        let score = RecoveryCalculator.score(nightlyHRVMs: 50, restingHR: 60, sleepPerformance: 1, baseline: baseline())
        XCTAssertEqual(score.value, 64) // 0.55*55 + 0.25*55 + 0.20*100
        XCTAssertEqual(score.zone, .yellow)
    }

    func testRecoveryDropsWithLowHRVHighRHRAndShortSleep() {
        let score = RecoveryCalculator.score(nightlyHRVMs: 30, restingHR: 68, sleepPerformance: 0.6, baseline: baseline())
        XCTAssertEqual(score.zone, .red)
        let good = RecoveryCalculator.score(nightlyHRVMs: 65, restingHR: 56, sleepPerformance: 1, baseline: baseline())
        XCTAssertEqual(good.zone, .green)
    }

    func testRecoveryRescalesWhenPartsAreMissing() {
        let score = RecoveryCalculator.score(nightlyHRVMs: 50, restingHR: nil, sleepPerformance: nil, baseline: baseline())
        XCTAssertEqual(score.value, 55)
        XCTAssertNil(score.restingHRPart)
    }

    func testNightlyHRVPrefersReadingsDuringSleep() {
        let night = SleepNight(start: hours(-1), end: hours(6), asleep: 7 * 3600, deep: 0, rem: 0, core: 0, awake: 0)
        let samples = [
            HRVSample(date: hours(2), sdnnMs: 40),
            HRVSample(date: hours(4), sdnnMs: 90),
            HRVSample(date: hours(10), sdnnMs: 20),
        ]
        let nightly = RecoveryCalculator.nightlyHRV(samples: samples, night: night, day: today, calendar: calendar)!
        XCTAssertEqual(nightly, 60, accuracy: 0.001) // geometric mean of 40 and 90
        let fallback = RecoveryCalculator.nightlyHRV(samples: samples, night: nil, day: today, calendar: calendar)
        XCTAssertEqual(fallback, 40)
    }

    func testReadinessFollowsRecoveryAndSleepDebt() {
        let green = RecoveryCalculator.score(nightlyHRVMs: 70, restingHR: 55, sleepPerformance: 1, baseline: baseline())
        XCTAssertEqual(ReadinessAdvice.make(recovery: green, sleepDebt: 0).level, .push)
        XCTAssertEqual(ReadinessAdvice.make(recovery: green, sleepDebt: 3 * 3600).level, .moderate)
        let red = RecoveryCalculator.score(nightlyHRVMs: 25, restingHR: 70, sleepPerformance: 0.5, baseline: baseline())
        XCTAssertEqual(ReadinessAdvice.make(recovery: red, sleepDebt: 0).targetStrain, 0...10)
    }

    // MARK: Strain

    func testRestingDayHasNoStrainAndAnHourInZoneThreeIsAboutTwelve() {
        let maxHR = StrainCalculator.maxHeartRate(age: 25) // 190.5
        let resting = stride(from: 0.0, to: 24, by: 0.1).map { HeartRateSample(date: hours($0), bpm: 65) }
        XCTAssertEqual(StrainCalculator.strain(samples: resting, from: midnight, to: hours(24), maxHeartRate: maxHR).value, 0)

        // One sample a minute at 75 % of max HR for 60 minutes.
        let run = (0..<60).map { HeartRateSample(date: hours(8).addingTimeInterval(Double($0) * 60), bpm: 0.75 * maxHR) }
            + [HeartRateSample(date: hours(9), bpm: 70)]
        let strain = StrainCalculator.strain(samples: run, from: midnight, to: hours(24), maxHeartRate: maxHR)
        XCTAssertEqual(strain.minutesInZones[2], 60, accuracy: 0.01)
        XCTAssertEqual(strain.value, 12, accuracy: 0.2)
    }

    func testStrainCapsGapsBetweenSparseSamples() {
        // Two samples 3 hours apart must not count as 3 hours of exercise.
        let samples = [HeartRateSample(date: hours(8), bpm: 150), HeartRateSample(date: hours(11), bpm: 60)]
        let strain = StrainCalculator.strain(samples: samples, from: midnight, to: hours(24), maxHeartRate: 190)
        XCTAssertEqual(strain.minutesInZones.reduce(0, +), 10, accuracy: 0.01)
    }

    // MARK: Body age

    func testBodyAge() {
        let fit = BodyAgeEstimator.estimate(BodyAgeInputs(age: 30, restingHR: 52, vo2Max: 50,
                                                          averageDailySteps: 11_000, averageSleepHours: 7.5))!
        XCTAssertLessThan(fit.bodyAge, 30)
        let unfit = BodyAgeEstimator.estimate(BodyAgeInputs(age: 30, restingHR: 78, vo2Max: 30,
                                                            averageDailySteps: 2_000, averageSleepHours: 5))!
        XCTAssertEqual(unfit.bodyAge, 40) // clamped to +10
        XCTAssertNil(BodyAgeEstimator.estimate(BodyAgeInputs(age: 30)))
    }

    // MARK: Daily report

    func testDailyReportBuildsTodayWithReadiness() {
        let segments = [SleepSegment(start: hours(-1), end: hours(7), stage: .core)]
        // Taken at 3 AM, asleep, so it is compared with the overnight baseline.
        let hrv = [HRVSample(date: hours(3), sdnnMs: 50)]
        let report = DailyAnalyzer.report(
            dayCount: 3, now: today, sleepSegments: segments, hrv: hrv, heartRate: [],
            restingHR: [RestingHRSample(date: hours(8), bpm: 60)], workouts: [],
            baseline: baseline(), overnightBaseline: baseline(), maxHeartRate: 190, calendar: calendar
        )
        XCTAssertEqual(report.days.count, 3)
        XCTAssertEqual(report.today?.day, midnight)
        XCTAssertEqual(report.today?.sleep?.asleep, 8 * 3600)
        XCTAssertEqual(report.today?.recovery?.value, 64)
        XCTAssertNotNil(report.readiness)
        XCTAssertNil(report.days.first?.recovery)
        XCTAssertFalse(report.todaySleepIsFromYesterday)
    }
}
