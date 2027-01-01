import Foundation
import XCTest
@testable import StressCore

/// Edge cases found in the engineering review: damaged baselines, band
/// boundaries, the heart-rate query windows and sleep sources.
final class RobustnessTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private let today = Date(timeIntervalSince1970: 1_790_000_000)

    private var baseline: Baseline {
        Baseline(lnHRVMedian: log(50), lnHRVSpread: 0.2, restingHRMedian: 60, restingHRSpread: 3,
                 readingHRMedian: 65, readingHRSpread: 4, daysOfData: 20, isCalibrated: true)
    }

    // MARK: - Damaged baselines must not crash

    func testBuiltBaselineIsUsable() {
        XCTAssertTrue(baseline.isUsable)
        let hrvOnly = Baseline(lnHRVMedian: log(50), lnHRVSpread: 0.2, restingHRMedian: nil, restingHRSpread: nil,
                               daysOfData: 7, isCalibrated: false)
        XCTAssertTrue(hrvOnly.isUsable)
    }

    func testZeroSpreadBaselineIsRejectedAndDoesNotCrash() {
        let broken = Baseline(lnHRVMedian: log(50), lnHRVSpread: 0, restingHRMedian: 60, restingHRSpread: 0,
                              daysOfData: 20, isCalibrated: true)
        XCTAssertFalse(broken.isUsable)

        // ln(50) - ln(50) = 0, and 0 / 0 is NaN, which used to crash Int(_:).
        let score = StressScorer().score(hrv: HRVSample(date: today, sdnnMs: 50), restingHR: 60, baseline: broken)
        XCTAssertEqual(score.value, 30)

        let recovery = RecoveryCalculator.score(nightlyHRVMs: 50, restingHR: 60, sleepPerformance: 1, baseline: broken)
        XCTAssertTrue((0...100).contains(recovery.value))
    }

    func testBaselineWithHalfAPairIsRejected() {
        let broken = Baseline(lnHRVMedian: log(50), lnHRVSpread: 0.2, restingHRMedian: 60, restingHRSpread: nil,
                              daysOfData: 20, isCalibrated: true)
        XCTAssertFalse(broken.isUsable)
    }

    // MARK: - Bands

    func testStressLevelBoundaries() {
        XCTAssertEqual(StressLevel(score: 0), .low)
        XCTAssertEqual(StressLevel(score: 39), .low)
        XCTAssertEqual(StressLevel(score: 40), .moderate)
        XCTAssertEqual(StressLevel(score: 69), .moderate)
        XCTAssertEqual(StressLevel(score: 70), .high)
        XCTAssertEqual(StressLevel(score: 100), .high)
    }

    func testRecoveryZoneBoundaries() {
        XCTAssertEqual(RecoveryZone(score: 33), .red)
        XCTAssertEqual(RecoveryZone(score: 34), .yellow)
        XCTAssertEqual(RecoveryZone(score: 66), .yellow)
        XCTAssertEqual(RecoveryZone(score: 67), .green)
    }

    func testHeartRateZones() {
        XCTAssertEqual(StrainCalculator.maxHeartRate(age: nil), 190.5, accuracy: 0.001)
        XCTAssertEqual(StrainCalculator.maxHeartRate(age: 40), 180, accuracy: 0.001)
        XCTAssertNil(StrainCalculator.zone(for: 94, maxHeartRate: 190))
        XCTAssertEqual(StrainCalculator.zone(for: 95, maxHeartRate: 190), 1)
        XCTAssertEqual(StrainCalculator.zone(for: 140, maxHeartRate: 190), 3)
        XCTAssertEqual(StrainCalculator.zone(for: 175, maxHeartRate: 190), 5)
        XCTAssertEqual(StrainCalculator.zone(for: 230, maxHeartRate: 190), 5)
    }

    func testStatistics() {
        XCTAssertNil(Statistics.median([]))
        XCTAssertEqual(Statistics.median([3, 1, 2]), 2)
        XCTAssertEqual(Statistics.median([4, 1, 3, 2]), 2.5)
        XCTAssertEqual(Statistics.robustSpread([5, 5, 5]), 0)
        // MAD of [1, 2, 3, 4, 100] is 1, so one outlier barely moves it.
        XCTAssertEqual(Statistics.robustSpread([1, 2, 3, 4, 100]) ?? 0, 1.4826, accuracy: 0.0001)
    }

    // MARK: - Heart rate query windows

    func testHeartRateWindowsMergeOverlapsAndSkipKnownReadings() {
        let readings = [
            HRVSample(date: today.addingTimeInterval(3600), sdnnMs: 50),
            HRVSample(date: today, sdnnMs: 50),
            HRVSample(date: today.addingTimeInterval(100), sdnnMs: 50), // overlaps the first window
            HRVSample(date: today.addingTimeInterval(7200), sdnnMs: 50, heartRate: 70), // already known
        ]
        let windows = HRVSample.heartRateWindows(for: readings)
        XCTAssertEqual(windows, [
            DateInterval(start: today.addingTimeInterval(-60), end: today.addingTimeInterval(220)),
            DateInterval(start: today.addingTimeInterval(3540), end: today.addingTimeInterval(3720)),
        ])
        XCTAssertTrue(HRVSample.heartRateWindows(for: []).isEmpty)
    }

    func testOnlyHeartRateInsideTheWindowsIsNeeded() {
        let readings = (0..<20).map { HRVSample(date: today.addingTimeInterval(Double($0) * 1800), sdnnMs: 50) }
        let allDay = stride(from: -600.0, to: 40_000, by: 30).map {
            HeartRateSample(date: today.addingTimeInterval($0), bpm: 60 + ($0.truncatingRemainder(dividingBy: 90)) / 10)
        }
        let windows = HRVSample.heartRateWindows(for: readings)
        let inWindows = allDay.filter { sample in windows.contains { $0.contains(sample.date) } }
        XCTAssertLessThan(inWindows.count, allDay.count / 5)
        XCTAssertEqual(HRVSample.attachingHeartRate(to: readings, from: inWindows),
                       HRVSample.attachingHeartRate(to: readings, from: allDay))
    }

    func testNearestReading() {
        let readings = [
            HRVSample(date: today.addingTimeInterval(-3000), sdnnMs: 40),
            HRVSample(date: today.addingTimeInterval(600), sdnnMs: 55),
            HRVSample(date: today.addingTimeInterval(10), sdnnMs: 0), // invalid, ignored
        ]
        XCTAssertEqual(HRVSample.nearest(to: today, in: readings, within: 7200)?.sdnnMs, 55)
        XCTAssertNil(HRVSample.nearest(to: today, in: readings, within: 300))
        XCTAssertNil(HRVSample.nearest(to: today, in: [], within: 7200))
    }

    // MARK: - Analysis

    func testWorkoutReadingsDoNotEnterTheBaseline() {
        let startOfToday = calendar.startOfDay(for: today)
        var hrv: [HRVSample] = []
        var workouts: [DateInterval] = []
        for d in 1...10 {
            let day = calendar.date(byAdding: .day, value: -d, to: startOfToday)!
            hrv.append(HRVSample(date: day.addingTimeInterval(3 * 3600), sdnnMs: 50))
            // A very low reading right after an evening workout every day.
            hrv.append(HRVSample(date: day.addingTimeInterval(19 * 3600), sdnnMs: 10))
            workouts.append(DateInterval(start: day.addingTimeInterval(18 * 3600), duration: 3000))
        }
        let analysis = StressAnalysis.analyze(hrv: hrv, restingHR: [], workouts: workouts,
                                              now: today, calendar: calendar)
        XCTAssertEqual(analysis.baseline?.hrvMedianMs ?? 0, 50, accuracy: 0.001)
        XCTAssertEqual(analysis.status, .noReadingToday)
    }

    func testDailyReportWithoutBaselineHasNoRecoveryOrReadiness() {
        let report = DailyAnalyzer.report(now: today, sleepSegments: [], hrv: [], heartRate: [], restingHR: [],
                                          workouts: [], baseline: nil, maxHeartRate: 190, calendar: calendar)
        XCTAssertEqual(report.days.count, 14)
        XCTAssertNil(report.today?.recovery)
        XCTAssertNil(report.today?.averageStress)
        XCTAssertNil(report.readiness)
        XCTAssertEqual(report.today?.strain.value, 0)
    }

    func testBaselineTransferRoundTripsAndExpires() throws {
        let transfer = BaselineTransfer(baseline: baseline, computedAt: today)
        let decoded = try JSONDecoder().decode(BaselineTransfer.self, from: JSONEncoder().encode(transfer))
        XCTAssertEqual(decoded, transfer)
        XCTAssertTrue(transfer.isFresh(at: today.addingTimeInterval(2 * 86400)))
        XCTAssertFalse(transfer.isFresh(at: today.addingTimeInterval(4 * 86400)))
    }

    // MARK: - Sleep sources

    func testUnstagedSleepIsUsedWhenNoSourceHasStages() {
        let morning = calendar.startOfDay(for: today)
        let segments = [
            SleepSegment(start: morning.addingTimeInterval(-3600), end: morning.addingTimeInterval(6 * 3600),
                         stage: .asleepUnspecified),
            SleepSegment(start: morning.addingTimeInterval(-7200), end: morning.addingTimeInterval(7 * 3600),
                         stage: .inBed),
        ]
        let night = SleepAnalyzer.night(endingOn: morning, segments: segments, calendar: calendar)
        XCTAssertEqual(night?.asleep, 7 * 3600)
        XCTAssertEqual(night?.hasStages, false)
    }

    func testStagedSleepWinsOverAPhoneEstimateOfTheSameNight() {
        let morning = calendar.startOfDay(for: today)
        let segments = [
            // iPhone's unstaged estimate covers more time than the Watch says was asleep.
            SleepSegment(start: morning.addingTimeInterval(-3 * 3600), end: morning.addingTimeInterval(7 * 3600),
                         stage: .asleepUnspecified),
            SleepSegment(start: morning.addingTimeInterval(-3600), end: morning.addingTimeInterval(2 * 3600), stage: .core),
            SleepSegment(start: morning.addingTimeInterval(2 * 3600), end: morning.addingTimeInterval(3 * 3600), stage: .deep),
        ]
        let night = SleepAnalyzer.night(endingOn: morning, segments: segments, calendar: calendar)
        XCTAssertEqual(night?.asleep, 4 * 3600)
        XCTAssertEqual(night?.deep, 3600)
    }

    func testNapsCountButDoNotStretchTheNight() {
        let morning = calendar.startOfDay(for: today)
        let segments = [
            // Early-evening doze the day before, 19:00–19:40.
            SleepSegment(start: morning.addingTimeInterval(-5 * 3600), end: morning.addingTimeInterval(-5 * 3600 + 2400), stage: .core),
            // The night, 23:00–06:30.
            SleepSegment(start: morning.addingTimeInterval(-3600), end: morning.addingTimeInterval(6.5 * 3600), stage: .core),
            // Afternoon nap, 14:00–14:40.
            SleepSegment(start: morning.addingTimeInterval(14 * 3600), end: morning.addingTimeInterval(14 * 3600 + 2400), stage: .core),
        ]
        let night = SleepAnalyzer.night(endingOn: morning, segments: segments, calendar: calendar)
        XCTAssertEqual(night?.start, morning.addingTimeInterval(-3600))
        XCTAssertEqual(night?.end, morning.addingTimeInterval(6.5 * 3600))
        XCTAssertEqual(night?.asleep, 7.5 * 3600 + 2 * 2400)
        XCTAssertEqual(night?.others.count, 2)
        XCTAssertEqual(night?.efficiency, 1)
    }

    private func segment(_ from: Double, _ to: Double, _ stage: SleepStage) -> SleepSegment {
        let midnight = calendar.startOfDay(for: today)
        return SleepSegment(start: midnight.addingTimeInterval(from * 3600), end: midnight.addingTimeInterval(to * 3600), stage: stage)
    }

    /// Two real days: three sleeps on the first, one without stages on the
    /// second. The nap that ended at 18:05 used to leave its last segment to
    /// the second day, whose own sleep was then thrown out for having no
    /// stages: "0 h 29 m" instead of 4 h 2 m.
    private var splitSleeper: [SleepSegment] {
        [
            segment(-29.5, -26.5, .asleepUnspecified),                                     // 18:30–21:30 two evenings ago
            segment(-20, -18, .core), segment(-18, -16.75, .deep),                         // 04:00–07:15
            segment(-9.25, -7, .core), segment(-7, -6.4, .rem), segment(-6.4, -5.917, .core), // 14:45–18:05
            segment(11, 13.5, .asleepUnspecified), segment(13.5, 13.7, .awake), segment(13.7, 15.233, .asleepUnspecified),
        ]
    }

    func testSleepWithoutStagesCountsNextToAnEarlierNap() throws {
        let midnight = calendar.startOfDay(for: today)
        let second = try XCTUnwrap(SleepAnalyzer.night(endingOn: midnight, segments: splitSleeper, calendar: calendar))
        XCTAssertEqual(second.asleep, (2.5 + 1.533) * 3600, accuracy: 1)
        XCTAssertEqual(second.start, midnight.addingTimeInterval(11 * 3600))
        XCTAssertFalse(second.hasStages)
        XCTAssertTrue(second.others.isEmpty)

        let first = try XCTUnwrap(SleepAnalyzer.night(endingOn: midnight.addingTimeInterval(-86400), segments: splitSleeper, calendar: calendar))
        XCTAssertEqual(first.asleep, (3 + 3.25 + 3.333) * 3600, accuracy: 1)
        XCTAssertEqual(first.stretches.count, 3)
        XCTAssertEqual(first.unstaged, 3 * 3600, accuracy: 1)
    }

    func testEverySleepBelongsToOneDay() {
        let midnight = calendar.startOfDay(for: today)
        func day(_ from: Double, _ to: Double) -> Double {
            let sleep = DateInterval(start: midnight.addingTimeInterval(from * 3600), end: midnight.addingTimeInterval(to * 3600))
            return SleepAnalyzer.day(of: sleep, calendar: calendar).timeIntervalSince(midnight) / 86400
        }
        XCTAssertEqual(day(-1, 7), 0)     // an ordinary night
        XCTAssertEqual(day(5, 14), 0)     // a late sleeper
        XCTAssertEqual(day(14.75, 18.1), 0)
        XCTAssertEqual(day(17.5, 26), 1)
        XCTAssertEqual(day(18, 21), 1)
        XCTAssertEqual(day(13, 21), 0)    // before a night shift
    }

    func testAnEveningDozeDoesNotReplaceTheLastSleep() {
        let midnight = calendar.startOfDay(for: today)
        let now = midnight.addingTimeInterval(3600)
        let slept = segment(-19, -10, .core)
        let doze = segment(-5, -4.5, .core)
        func report(_ sleep: [SleepSegment]) -> DailyReport {
            DailyAnalyzer.report(dayCount: 2, now: now, sleepSegments: sleep, hrv: [], heartRate: [], restingHR: [], workouts: [],
                                 baseline: nil, maxHeartRate: 190, calendar: calendar)
        }
        XCTAssertEqual(report([slept, doze]).today?.sleep?.asleep, 9 * 3600)
        XCTAssertTrue(report([slept, doze]).todaySleepIsFromYesterday)
        XCTAssertEqual(SleepAnalyzer.current(segments: [slept, doze], now: now, calendar: calendar)?.asleep, 9 * 3600)
        // Three hours is a sleep of its own, and a doze is better than nothing.
        XCTAssertEqual(report([slept, segment(-5, -2, .core)]).today?.sleep?.asleep, 3 * 3600)
        XCTAssertEqual(report([doze]).today?.sleep?.asleep, 1800)
    }

    func testShortWakeUpsStayInTheSameNight() {
        let morning = calendar.startOfDay(for: today)
        let segments = [
            SleepSegment(start: morning.addingTimeInterval(-3600), end: morning.addingTimeInterval(2 * 3600), stage: .core),
            SleepSegment(start: morning.addingTimeInterval(2 * 3600), end: morning.addingTimeInterval(3 * 3600), stage: .awake),
            SleepSegment(start: morning.addingTimeInterval(3 * 3600), end: morning.addingTimeInterval(6 * 3600), stage: .deep),
        ]
        let night = SleepAnalyzer.night(endingOn: morning, segments: segments, calendar: calendar)
        XCTAssertEqual(night?.asleep, 6 * 3600)
        XCTAssertEqual(night?.awake, 3600)
        XCTAssertEqual(night?.end, morning.addingTimeInterval(6 * 3600))
    }

    func testEmptyNightHasNoSleep() {
        XCTAssertNil(SleepAnalyzer.night(endingOn: today, segments: [], calendar: calendar))
        XCTAssertEqual(SleepAnalyzer.sleepNeed(recentNights: []), 8 * 3600)
    }
}
