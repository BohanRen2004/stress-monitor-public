import Foundation
import XCTest
@testable import StressCore

/// The trends page (hour-by-hour patterns), today against recent days,
/// reading explanations, the day summary and sleep vitals.
final class StressPatternsTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }()

    /// ln(50) ± 0.2 and no heart-rate parts: 30 ms → 81 (High), 40 ms → 52
    /// (Moderate), 50 ms → 30, 60 ms → 12 (Low).
    private let baseline = Baseline(lnHRVMedian: log(50), lnHRVSpread: 0.2, restingHRMedian: nil, restingHRSpread: nil,
                                    daysOfData: 30, isCalibrated: true)

    private func date(_ day: Int, _ hour: Double = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day))!.addingTimeInterval(hour * 3600)
    }

    private func score(_ day: Int, _ hour: Double, _ sdnn: Double) -> StressScore {
        StressScorer().score(hrv: HRVSample(date: date(day, hour), sdnnMs: sdnn), restingHR: nil, baseline: baseline)
    }

    /// Nov 11–20: High at 10 AM, Low at 1 AM, Moderate at 2 PM every day.
    private func threeAday() -> [StressScore] {
        (11...20).flatMap { [score($0, 1, 60), score($0, 10, 30), score($0, 14, 40)] }
    }

    // MARK: Patterns

    func testScoresMatchTheDocumentedLevels() {
        XCTAssertEqual(score(1, 10, 30).value, 81)
        XCTAssertEqual(score(1, 10, 40).value, 52)
        XCTAssertEqual(score(1, 10, 60).value, 12)
    }

    func testCellsBlocksAndLevels() throws {
        let patterns = try XCTUnwrap(StressPatterns.make(scores: threeAday(), restingHR: [], now: date(20, 18), dayCount: 10, calendar: calendar))

        XCTAssertEqual(patterns.days.count, 10)
        XCTAssertEqual(patterns.days.first?.day, date(11))
        XCTAssertEqual(patterns.days.last?.day, date(20))
        XCTAssertEqual(patterns.cells.count, 30)
        XCTAssertEqual(Set(patterns.cells.map(\.hour)), [1, 10, 14])
        XCTAssertEqual(patterns.cells.first { $0.hour == 10 }?.level, .high)

        XCTAssertEqual(patterns.levels, StressPatterns.LevelCounts(low: 10, moderate: 10, high: 10))
        XCTAssertEqual(patterns.levels.share(.high), 1.0 / 3, accuracy: 1e-9)
        XCTAssertEqual(patterns.blocks.map(\.startHour), [0, 9, 12])
        XCTAssertEqual(patterns.blocks.map(\.averageScore), [12, 81, 52])
        XCTAssertEqual(patterns.mostTenseBlock?.startHour, 9)
        XCTAssertEqual(patterns.mostTenseBlock?.days, 10)
        XCTAssertEqual(patterns.mostTenseBlock?.endHour, 12)
        XCTAssertEqual(patterns.calmestBlock?.startHour, 0)
        XCTAssertEqual(patterns.lowestHRV?.hrvMs, 30)
        XCTAssertEqual(patterns.highestHRV?.hrvMs, 60)

        // Each day averages (12 + 81 + 52) / 3 = 48.3, Moderate: none is calm.
        XCTAssertEqual(try XCTUnwrap(patterns.days.last?.averageScore), 145.0 / 3, accuracy: 1e-9)
        XCTAssertEqual(patterns.calmDays, 0)
        XCTAssertEqual(patterns.tenseDays, 10)
        XCTAssertNil(patterns.previousCalmDays, "no earlier period to compare with")
    }

    func testOutsideThePeriodIsLeftOutAndEmptyMeansNil() throws {
        let patterns = try XCTUnwrap(StressPatterns.make(scores: threeAday(), restingHR: [], now: date(20, 18), dayCount: 3, calendar: calendar))
        XCTAssertEqual(patterns.cells.count, 9)
        XCTAssertEqual(patterns.levels.total, 9)
        // Readings after "now" do not count either.
        let early = try XCTUnwrap(StressPatterns.make(scores: threeAday(), restingHR: [], now: date(20, 12), dayCount: 1, calendar: calendar))
        XCTAssertEqual(early.levels.total, 2)

        XCTAssertNil(StressPatterns.make(scores: [], restingHR: [], now: date(20, 18), calendar: calendar))
        XCTAssertNil(StressPatterns.make(scores: threeAday(), restingHR: [], now: date(30, 18), dayCount: 5, calendar: calendar))
    }

    func testPeakIsTheMostStressedHourOfThatDay() throws {
        let scores = [score(19, 9, 40), score(19, 15, 30), score(19, 17, 30), score(20, 10, 60)]
        let patterns = try XCTUnwrap(StressPatterns.make(scores: scores, restingHR: [], now: date(20, 18), dayCount: 3, calendar: calendar))
        XCTAssertEqual(patterns.peak(on: date(19))?.hour, 15, "the earlier hour wins a tie")
        XCTAssertEqual(patterns.peak(on: date(20))?.level, .low)
        XCTAssertNil(patterns.peak(on: date(18)))

        // Today's readings straight from the Today tab give the same answer.
        XCTAssertEqual(StressPatterns.peak(of: Array(scores.prefix(3)), calendar: calendar), patterns.peak(on: date(19)))
        XCTAssertNil(StressPatterns.peak(of: [], calendar: calendar))
    }

    func testBlocksGiveEachDayOneVote() throws {
        // Nov 18 has three calm morning readings, the 19th and 20th one tense
        // reading each: (12 + 81 + 81) / 3, not (3 * 12 + 2 * 81) / 5.
        let scores = [score(18, 9, 60), score(18, 10, 60), score(18, 11, 60), score(19, 10, 30), score(20, 10, 30)]
        let patterns = try XCTUnwrap(StressPatterns.make(scores: scores, restingHR: [], now: date(20, 18), dayCount: 3, calendar: calendar))
        XCTAssertEqual(try XCTUnwrap(patterns.blocks.first).averageScore, 58, accuracy: 1e-9)
        XCTAssertEqual(patterns.blocks.first?.days, 3)
        XCTAssertNil(patterns.mostTenseBlock, "one stretch alone has nothing to compare with")
    }

    func testNoBlockStandsOutWithoutADifferenceOrEnoughDays() throws {
        let same = (18...20).flatMap { [score($0, 10, 40), score($0, 14, 40)] }
        let flat = try XCTUnwrap(StressPatterns.make(scores: same, restingHR: [], now: date(20, 18), dayCount: 3, calendar: calendar))
        XCTAssertEqual(flat.blocks.count, 2)
        XCTAssertNil(flat.mostTenseBlock)
        XCTAssertNil(flat.calmestBlock)

        // A single tense evening is shown but not called the usual pattern.
        let once = (18...20).flatMap { [score($0, 1, 60), score($0, 10, 40)] } + [score(19, 22, 30)]
        let patterns = try XCTUnwrap(StressPatterns.make(scores: once, restingHR: [], now: date(20, 18), dayCount: 3, calendar: calendar))
        XCTAssertEqual(patterns.blocks.map(\.startHour), [0, 9, 21])
        XCTAssertEqual(patterns.mostTenseBlock?.startHour, 9)
        XCTAssertEqual(patterns.calmestBlock?.startHour, 0)
    }

    func testPreviousPeriodIsComparedOnlyWithEnoughDays() throws {
        // Period Nov 11–20; the one before is Nov 1–10.
        let calmBefore = (2...8).map { score($0, 10, 60) }
        let patterns = try XCTUnwrap(StressPatterns.make(scores: calmBefore + threeAday(), restingHR: [], now: date(20, 18), dayCount: 10, calendar: calendar))
        XCTAssertEqual(patterns.previousCalmDays, 7)
        XCTAssertEqual(patterns.previousTenseDays, 0)

        let tooFew = (2...7).map { score($0, 10, 60) }
        let short = try XCTUnwrap(StressPatterns.make(scores: tooFew + threeAday(), restingHR: [], now: date(20, 18), dayCount: 10, calendar: calendar))
        XCTAssertNil(short.previousCalmDays)
        XCTAssertNil(short.previousTenseDays)
    }

    func testWorkdayAverages() throws {
        // Nov 14 and 15, 2026 are a Saturday and a Sunday.
        let scores = (13...16).map { day in score(day, 10, [14, 15].contains(day) ? 60 : 40) }
        let resting = (13...16).map { day in RestingHRSample(date: date(day, 8), bpm: [14, 15].contains(day) ? 50 : 60) }
        let patterns = try XCTUnwrap(StressPatterns.make(scores: scores, restingHR: resting, now: date(16, 18), dayCount: 4, calendar: calendar))

        XCTAssertEqual(patterns.days.map(\.isWorkday), [true, false, false, true])
        XCTAssertEqual(try XCTUnwrap(patterns.hrv.all), 50, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(patterns.hrv.workdays), 40, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(patterns.restingHR.all), 55, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(patterns.restingHR.workdays), 60, accuracy: 1e-9)
        XCTAssertEqual(patterns.calmDays, 2)
        XCTAssertEqual(patterns.tenseDays, 2)
    }

    func testScoreHistorySkipsSleepWorkoutsAndUsesEachDaysRestingHR() {
        let withResting = Baseline(lnHRVMedian: log(50), lnHRVSpread: 0.2, restingHRMedian: 60, restingHRSpread: 3,
                                   daysOfData: 30, isCalibrated: true)
        let hrv = [
            HRVSample(date: date(18, 3), sdnnMs: 70),   // asleep
            HRVSample(date: date(18, 10), sdnnMs: 50),
            HRVSample(date: date(18, 17), sdnnMs: 50),  // right after a workout
            HRVSample(date: date(19, 10), sdnnMs: 50),
            HRVSample(date: date(10, 10), sdnnMs: 50),  // before the start
        ]
        let sleep = [SleepSegment(start: date(18, 1), end: date(18, 7), stage: .core)]
        let workouts = [DateInterval(start: date(18, 16), end: date(18, 16.75))]
        let resting = [RestingHRSample(date: date(18, 8), bpm: 66)]

        let scores = StressPatterns.scoreHistory(hrv: hrv, restingHR: resting, workouts: workouts, sleep: sleep,
                                                 baseline: withResting, from: date(11), to: date(20), calendar: calendar)
        XCTAssertEqual(scores.map(\.date), [date(18, 10), date(19, 10)])
        XCTAssertEqual(scores[0].restingHRZ, 2, "Nov 18's resting heart rate: (66 - 60) / 3")
        XCTAssertNil(scores[1].restingHRZ, "no resting heart rate on Nov 19")
        XCTAssertGreaterThan(scores[0].value, scores[1].value)
    }

    // MARK: Today against recent days

    func testRecentComparison() throws {
        let earlier = (13...19).map { HRVSample(date: date($0, 10), sdnnMs: 60) }
        let today = [HRVSample(date: date(20, 9), sdnnMs: 40), HRVSample(date: date(20, 11), sdnnMs: 50),
                     HRVSample(date: date(20, 20), sdnnMs: 10)] // later than now
        let resting = [RestingHRSample(date: date(18, 8), bpm: 56), RestingHRSample(date: date(19, 8), bpm: 58),
                       RestingHRSample(date: date(20, 8), bpm: 64)]
        let comparison = RecentComparison.make(awake: earlier + today, restingHR: resting, now: date(20, 12), calendar: calendar)

        XCTAssertEqual(try XCTUnwrap(comparison.todayHRV), 45, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(comparison.recentHRV), 60, accuracy: 1e-9)
        XCTAssertEqual(comparison.todayRestingHR, 64)
        XCTAssertEqual(try XCTUnwrap(comparison.recentRestingHR), 57, accuracy: 1e-9)
        XCTAssertEqual(comparison.dailyHRV.count, 8)
        XCTAssertEqual(comparison.dailyRestingHR.compactMap { $0 }, [56, 58, 64])
    }

    func testRecentComparisonWithoutDataToday() {
        let comparison = RecentComparison.make(awake: [HRVSample(date: date(19, 10), sdnnMs: 55)], restingHR: [],
                                               now: date(20, 12), calendar: calendar)
        XCTAssertNil(comparison.todayHRV)
        XCTAssertEqual(comparison.recentHRV, 55)
        XCTAssertNil(comparison.recentRestingHR)
    }

    // MARK: Reading insight

    private func reading(hrvZ: Double, heartRateZ: Double? = nil, restingHRZ: Double? = nil, value: Int = 50) -> StressScore {
        StressScore(date: date(20, 10), value: value, level: StressLevel(score: value), hrvMs: 40, hrvZ: hrvZ,
                    restingHRZ: restingHRZ, heartRate: heartRateZ == nil ? nil : 80, heartRateZ: heartRateZ,
                    hrvChangeFromBaseline: -0.2)
    }

    func testReadingInsightPicksTheStrongestDriver() {
        XCTAssertEqual(ReadingInsight.explain(reading(hrvZ: -1.5, heartRateZ: 0.5)).driver, .lowHRV)
        XCTAssertEqual(ReadingInsight.explain(reading(hrvZ: -0.5, heartRateZ: 2)).driver, .highHeartRate)
        XCTAssertEqual(ReadingInsight.explain(reading(hrvZ: -1.2, heartRateZ: 0.2, restingHRZ: 1.8)).driver, .highRestingHR)
        XCTAssertEqual(ReadingInsight.explain(reading(hrvZ: 1.2, value: 10)).driver, .highHRV)
        XCTAssertEqual(ReadingInsight.explain(reading(hrvZ: -0.3, heartRateZ: 0.4, value: 36)).driver, .none)
        XCTAssertEqual(ReadingInsight.explain(reading(hrvZ: -1, heartRateZ: 1)).driver, .lowHRV, "ties go to HRV")
        XCTAssertEqual(ReadingInsight.explain(reading(hrvZ: -0.3, value: 36)).level, .low)
    }

    // MARK: Day summary

    private func scores(_ values: [Int]) -> [StressScore] {
        values.enumerated().map { index, value in
            StressScore(date: date(20, Double(8 + index)), value: value, level: StressLevel(score: value), hrvMs: 50,
                        hrvZ: 0, restingHRZ: nil, heartRate: nil, heartRateZ: nil, hrvChangeFromBaseline: 0)
        }
    }

    func testDaySummaryHeadlines() throws {
        XCTAssertNil(DayStressSummary.make(scores: []))
        XCTAssertEqual(DayStressSummary.make(scores: scores([30, 25, 35]))?.headline, .calm)
        XCTAssertEqual(DayStressSummary.make(scores: scores([30, 55, 45]))?.headline, .mixed)
        XCTAssertEqual(DayStressSummary.make(scores: scores([30, 75, 35]))?.headline, .tense, "one in three High")
        XCTAssertEqual(DayStressSummary.make(scores: scores([20, 22, 25, 50, 60, 65]))?.headline, .rising)
        XCTAssertEqual(DayStressSummary.make(scores: scores([20, 27, 40, 55, 80, 73]))?.headline, .peaked, "the line ends going down")
        XCTAssertEqual(DayStressSummary.make(scores: scores([20, 27, 40, 55, 80, 77]))?.headline, .rising, "3 points are noise")
        XCTAssertEqual(DayStressSummary.make(scores: scores([65, 60, 50, 25, 22, 20]))?.headline, .easing)
        XCTAssertEqual(DayStressSummary.make(scores: scores([65, 60, 50, 25, 20, 30]))?.headline, .mixed, "the line ends going up")
        XCTAssertEqual(DayStressSummary.make(scores: scores([30, 32, 30, 34, 38, 40]))?.headline, .calm, "a small rise is no trend")

        let summary = try XCTUnwrap(DayStressSummary.make(scores: scores([30, 45, 75])))
        XCTAssertEqual(summary.levels, StressPatterns.LevelCounts(low: 1, moderate: 1, high: 1))
        XCTAssertEqual(summary.averageScore, 50, accuracy: 1e-9)
    }

    // MARK: Sleep vitals

    private func night(_ day: Int) -> SleepNight {
        SleepNight(start: date(day, -1), end: date(day, 7), asleep: 8 * 3600, deep: 0, rem: 0, core: 0, awake: 0)
    }

    func testSleepVitalsFlagValuesOutsideTheUsualRange() throws {
        let earlier = (12...19).map(night)
        let oxygen = (12...19).map { VitalPoint(start: date($0, 3), value: $0.isMultiple(of: 2) ? 96 : 97) }
            + [VitalPoint(start: date(20, 2), value: 93), VitalPoint(start: date(20, 4), value: 93.8)]
        // Apple Watch writes one wrist temperature per sleep, spanning it.
        let temperature = (12...19).map { VitalPoint(start: date($0, -1), end: date($0, 7), value: 36.0 + ($0.isMultiple(of: 2) ? 0.05 : -0.05)) }
            + [VitalPoint(start: date(20, -1), end: date(20, 7), value: 36.6)]
        let breathing = [VitalPoint(start: date(19, 3), value: 15), VitalPoint(start: date(20, 3), value: 15.2)]
        let heartRate = (12...20).map { VitalPoint(start: date($0, 3), value: 52) }

        let readings = SleepVitalsAnalyzer.analyze(
            current: night(20),
            earlierNights: earlier,
            points: [.oxygenSaturation: oxygen, .wristTemperature: temperature, .respiratoryRate: breathing, .heartRate: heartRate]
        )
        XCTAssertEqual(readings.map(\.kind), [.heartRate, .respiratoryRate, .oxygenSaturation, .wristTemperature], "no HRV points")

        let oxygenReading = try XCTUnwrap(readings.first { $0.kind == .oxygenSaturation })
        XCTAssertEqual(oxygenReading.value, 93.4, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(oxygenReading.usual), 96.5, accuracy: 1e-9)
        XCTAssertEqual(oxygenReading.status, .below)
        XCTAssertTrue(oxygenReading.isUnusual)

        let temperatureReading = try XCTUnwrap(readings.first { $0.kind == .wristTemperature })
        XCTAssertEqual(temperatureReading.status, .above)
        XCTAssertEqual(try XCTUnwrap(temperatureReading.deviation), 0.6, accuracy: 1e-9)

        XCTAssertEqual(readings.first { $0.kind == .heartRate }?.status, .usual)
        XCTAssertEqual(readings.first { $0.kind == .respiratoryRate }?.status, .learning, "one earlier night only")
    }

    func testSleepVitalsUseAMinimumRangeAndOnlyEarlierNights() {
        // Identical earlier nights: spread 0, so the minimum range of ±3 bpm applies.
        let points = (12...20).map { VitalPoint(start: date($0, 3), value: 50) } + [VitalPoint(start: date(21, 3), value: 80)]
        let normal = SleepVitalsAnalyzer.reading(kind: .heartRate, tonight: 52.9, earlier: Array(repeating: 50, count: 6))
        XCTAssertEqual(normal.status, .usual)
        XCTAssertEqual(normal.usualHigh, 53)
        XCTAssertEqual(SleepVitalsAnalyzer.reading(kind: .heartRate, tonight: 53.5, earlier: Array(repeating: 50, count: 6)).status, .above)

        // A later night (21st) is not part of the 20th's history.
        let readings = SleepVitalsAnalyzer.analyze(current: night(20), earlierNights: (12...21).map(night), points: [.heartRate: points])
        XCTAssertEqual(readings.first?.usual, 50)
        XCTAssertEqual(readings.first?.status, .usual)
    }
}
