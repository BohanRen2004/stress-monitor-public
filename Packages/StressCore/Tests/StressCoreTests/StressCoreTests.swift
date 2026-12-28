import Foundation
import XCTest
@testable import StressCore

final class StressCoreTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private let today = Date(timeIntervalSince1970: 1_790_000_000) // fixed reference day

    private func history(days: Int, hrv: (Int) -> Double, rhr: Double = 60) -> ([HRVSample], [RestingHRSample]) {
        let startOfToday = calendar.startOfDay(for: today)
        var hrvSamples: [HRVSample] = []
        var rhrSamples: [RestingHRSample] = []
        for d in 1...days {
            let day = calendar.date(byAdding: .day, value: -d, to: startOfToday)!
            hrvSamples.append(HRVSample(date: day.addingTimeInterval(3 * 3600), sdnnMs: hrv(d)))
            rhrSamples.append(RestingHRSample(date: day.addingTimeInterval(8 * 3600), bpm: rhr))
        }
        return (hrvSamples, rhrSamples)
    }

    func testNoBaselineWithTooFewDays() {
        let (hrv, rhr) = history(days: 5) { _ in 50 }
        XCTAssertNil(BaselineBuilder.build(hrv: hrv, restingHR: rhr,
                                           endingBefore: calendar.startOfDay(for: today), calendar: calendar))
    }

    func testCalibrationFlag() {
        let end = calendar.startOfDay(for: today)
        let (hrv10, rhr10) = history(days: 10) { 45 + Double($0 % 3) * 5 }
        let partial = BaselineBuilder.build(hrv: hrv10, restingHR: rhr10, endingBefore: end, calendar: calendar)
        XCTAssertEqual(partial?.isCalibrated, false)

        let (hrv20, rhr20) = history(days: 20) { 45 + Double($0 % 3) * 5 }
        let full = BaselineBuilder.build(hrv: hrv20, restingHR: rhr20, endingBefore: end, calendar: calendar)
        XCTAssertEqual(full?.isCalibrated, true)
        XCTAssertEqual(full?.daysOfData, 20)
    }

    func testBaselineIgnoresTodayAndOldData() {
        let end = calendar.startOfDay(for: today)
        let (history40, rhr) = history(days: 40) { $0 > 30 ? 500 : 50 } // days 31...40 are outliers outside window
        var hrv = history40
        hrv.append(HRVSample(date: end.addingTimeInterval(3600), sdnnMs: 5)) // today, must be excluded
        let baseline = BaselineBuilder.build(hrv: hrv, restingHR: rhr, endingBefore: end, calendar: calendar)!
        XCTAssertEqual(baseline.hrvMedianMs, 50, accuracy: 0.001)
        XCTAssertEqual(baseline.daysOfData, 30)
    }

    func testReadingAtBaselineIsLow() {
        let end = calendar.startOfDay(for: today)
        let (hrv, rhr) = history(days: 20) { 40 + Double($0 % 5) * 5 } // 40...60, median 50
        let baseline = BaselineBuilder.build(hrv: hrv, restingHR: rhr, endingBefore: end, calendar: calendar)!
        let score = StressScorer().score(hrv: HRVSample(date: today, sdnnMs: baseline.hrvMedianMs),
                                         restingHR: 60, baseline: baseline)
        XCTAssertEqual(score.value, 30)
        XCTAssertEqual(score.level, .low)
    }

    func testLowHRVAndHighRestingHRIsHigh() {
        let end = calendar.startOfDay(for: today)
        let (hrv, rhr) = history(days: 20) { 40 + Double($0 % 5) * 5 }
        let baseline = BaselineBuilder.build(hrv: hrv, restingHR: rhr, endingBefore: end, calendar: calendar)!
        let score = StressScorer().score(hrv: HRVSample(date: today, sdnnMs: 25), restingHR: 70, baseline: baseline)
        XCTAssertEqual(score.level, .high)
        XCTAssertEqual(score.hrvChangeFromBaseline, -0.5, accuracy: 0.001)
    }

    func testHighHRVClampsAtZero() {
        let end = calendar.startOfDay(for: today)
        let (hrv, rhr) = history(days: 20) { _ in 50 }
        let baseline = BaselineBuilder.build(hrv: hrv, restingHR: rhr, endingBefore: end, calendar: calendar)!
        let score = StressScorer().score(hrv: HRVSample(date: today, sdnnMs: 200), restingHR: nil, baseline: baseline)
        XCTAssertEqual(score.value, 0)
    }

    func testWorkoutReadingsAreSkipped() {
        let end = calendar.startOfDay(for: today)
        let (hrv, rhr) = history(days: 20) { _ in 50 }
        let baseline = BaselineBuilder.build(hrv: hrv, restingHR: rhr, endingBefore: end, calendar: calendar)!
        let workout = DateInterval(start: end.addingTimeInterval(10 * 3600), duration: 3600)
        let samples = [
            HRVSample(date: end.addingTimeInterval(9 * 3600), sdnnMs: 50),       // before workout: kept
            HRVSample(date: end.addingTimeInterval(10.5 * 3600), sdnnMs: 20),    // during: skipped
            HRVSample(date: end.addingTimeInterval(11.25 * 3600), sdnnMs: 20),   // 15 min after: skipped
            HRVSample(date: end.addingTimeInterval(12 * 3600), sdnnMs: 50),      // 60 min after: kept
        ]
        let scores = StressScorer().scores(for: samples, restingHR: 60, workouts: [workout], baseline: baseline)
        XCTAssertEqual(scores.count, 2)
    }
    func testAnalysisCollectingWithoutHistory() {
        let (hrv, rhr) = history(days: 3) { _ in 50 }
        let analysis = StressAnalysis.analyze(hrv: hrv, restingHR: rhr, workouts: [], now: today, calendar: calendar)
        XCTAssertEqual(analysis.status, .collecting(days: 3, needed: 7))
        XCTAssertNil(analysis.current)
    }

    func testAnalysisTellsNoDataFromLearning() {
        let empty = StressAnalysis.analyze(hrv: [], restingHR: [], workouts: [], now: today, calendar: calendar)
        XCTAssertEqual(empty.status, .noData)

        // The first reading ever, today: learning has begun, with no full day yet.
        let first = HRVSample(date: calendar.startOfDay(for: today).addingTimeInterval(3600), sdnnMs: 50)
        let started = StressAnalysis.analyze(hrv: [first], restingHR: [], workouts: [], now: today, calendar: calendar)
        XCTAssertEqual(started.status, .collecting(days: 0, needed: 7))
    }

    func testAnalysisUsesPreferredBaseline() {
        let end = calendar.startOfDay(for: today)
        let (longHistory, rhr) = history(days: 20) { _ in 80 }
        let phoneBaseline = BaselineBuilder.build(hrv: longHistory, restingHR: rhr, endingBefore: end, calendar: calendar)!

        // The Watch only has today's reading, which is well below the phone's baseline.
        let reading = HRVSample(date: end.addingTimeInterval(3600), sdnnMs: 40)
        let analysis = StressAnalysis.analyze(hrv: [reading], restingHR: [], workouts: [], now: today,
                                              preferredBaseline: phoneBaseline, calendar: calendar)
        XCTAssertEqual(analysis.status, .ready)
        XCTAssertEqual(analysis.current?.level, .high)
    }

    func testAnalysisNoReadingToday() {
        let (hrv, rhr) = history(days: 10) { _ in 50 }
        let analysis = StressAnalysis.analyze(hrv: hrv, restingHR: rhr, workouts: [], now: today, calendar: calendar)
        XCTAssertEqual(analysis.status, .noReadingToday)
        XCTAssertNotNil(analysis.baseline)
    }

    func testSnapshotRoundTripsAndExpires() throws {
        let snapshot = StressSnapshot(date: today, value: 62, level: .moderate, hrvMs: 42,
                                      baselineHRVMs: 51, isCalibrated: true)
        let decoded = try JSONDecoder().decode(StressSnapshot.self, from: JSONEncoder().encode(snapshot))
        XCTAssertEqual(decoded, snapshot)
        XCTAssertTrue(snapshot.isCurrent(at: today, calendar: calendar))
        XCTAssertFalse(snapshot.isCurrent(at: today.addingTimeInterval(2 * 24 * 3600), calendar: calendar))
    }
}

final class ReadingFreshnessTests: XCTestCase {
    func testFreshStaleAndNone() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 9, day: 30, hour: 18))!

        XCTAssertEqual(ReadingFreshness(readingDate: now.addingTimeInterval(-3600), now: now, calendar: calendar), .fresh)
        XCTAssertEqual(ReadingFreshness(readingDate: now.addingTimeInterval(-5 * 3600), now: now, calendar: calendar), .stale)
        XCTAssertEqual(ReadingFreshness(readingDate: now.addingTimeInterval(-20 * 3600), now: now, calendar: calendar), .none)
        XCTAssertEqual(ReadingFreshness(readingDate: nil, now: now, calendar: calendar), .none)
        // Half past midnight: a reading from 11 PM is still about now.
        let late = calendar.startOfDay(for: now).addingTimeInterval(1800)
        XCTAssertEqual(ReadingFreshness(readingDate: late.addingTimeInterval(-5400), now: late, calendar: calendar), .fresh)
        XCTAssertEqual(ReadingFreshness(readingDate: late.addingTimeInterval(-5 * 3600), now: late, calendar: calendar), .none)
    }
}
