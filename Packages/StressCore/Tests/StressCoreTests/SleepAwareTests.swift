import Foundation
import XCTest
@testable import StressCore

/// Health's sleep records tell readings taken asleep from readings taken
/// awake, and the two never share a baseline (app version 0.8).
///
/// Expected numbers come from an independent Python implementation of the
/// same rules, so a slip in either one shows up here.
final class SleepAwareTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private lazy var midnight = calendar.date(from: DateComponents(year: 2026, month: 11, day: 28))!

    /// `h` hours after midnight today; negative for earlier days.
    private func hours(_ h: Double) -> Date { midnight.addingTimeInterval(h * 3600) }

    /// Midnight `offset` days ago.
    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: -offset, to: midnight)! }

    private func baseline(hrv: Double, spread: Double = 0.15, restingHR: Double? = 60) -> Baseline {
        Baseline(lnHRVMedian: log(hrv), lnHRVSpread: spread, restingHRMedian: restingHR,
                 restingHRSpread: restingHR == nil ? nil : 3, daysOfData: 20, isCalibrated: true)
    }

    /// Someone who sleeps from 5 AM to 2 PM, like the Watch data this was
    /// designed on. Each day has 18 five-minute readings taken asleep (HRV
    /// 55...77 ms, heart rate 50...60) and 6 taken awake (38...62 ms, 58...74).
    private func daySleeperHistory(days: Int) -> (hrv: [HRVSample], sleep: [SleepSegment]) {
        var hrv: [HRVSample] = []
        var sleep: [SleepSegment] = []
        let wakingHours: [Double] = [1, 3, 15, 18, 21, 23]
        for d in 1...days {
            let start = day(d)
            sleep.append(SleepSegment(start: start.addingTimeInterval(5 * 3600), end: start.addingTimeInterval(14 * 3600),
                                      stage: .core))
            for i in 0..<18 {
                // 05:10, 05:40, ... 13:40
                hrv.append(HRVSample(date: start.addingTimeInterval(5 * 3600 + 600 + Double(i) * 1800),
                                     sdnnMs: Double(55 + (i * 7 + d * 3) % 23),
                                     heartRate: Double(50 + (i * 3 + d) % 11),
                                     duration: 300))
            }
            for (i, hour) in wakingHours.enumerated() {
                hrv.append(HRVSample(date: start.addingTimeInterval(hour * 3600),
                                     sdnnMs: Double(38 + (i * 5 + d * 2) % 25),
                                     heartRate: Double(58 + (i * 3 + d * 5) % 17),
                                     duration: 300))
            }
        }
        return (hrv, sleep)
    }

    /// `count` nights of sleep from 11 PM to 7 AM, each with one reading taken asleep.
    private func nights(_ count: Int, hrv: (Int) -> Double) -> (asleep: [HRVSample], sleep: [SleepSegment]) {
        var asleep: [HRVSample] = []
        var sleep: [SleepSegment] = []
        for d in 1...count {
            let morning = day(d)
            sleep.append(SleepSegment(start: morning.addingTimeInterval(-3600), end: morning.addingTimeInterval(7 * 3600),
                                      stage: .core))
            asleep.append(HRVSample(date: morning.addingTimeInterval(600), sdnnMs: hrv(d), duration: 300))
        }
        return (asleep, sleep)
    }

    // MARK: - The problem this version fixes

    func testWakingReadingIsScoredAgainstWakingReadingsOnly() {
        let history = daySleeperHistory(days: 14)
        // 2 AM today: awake, and exactly at this person's usual waking level.
        let usual = HRVSample(date: hours(2), sdnnMs: 50, heartRate: 66, duration: 300)

        let aware = StressAnalysis.analyze(hrv: history.hrv + [usual], restingHR: [], workouts: [],
                                           sleep: history.sleep, now: hours(2.5), calendar: calendar)
        XCTAssertEqual(aware.baseline?.hrvMedianMs ?? 0, 50, accuracy: 0.01)
        XCTAssertEqual(aware.baseline?.lnHRVSpread ?? 0, 0.189526, accuracy: 0.0001)
        XCTAssertEqual(aware.baseline?.readingHRMedian ?? 0, 66, accuracy: 0.01)
        XCTAssertEqual(aware.baseline?.readingHRSpread ?? 0, 5.9304, accuracy: 0.001)
        XCTAssertEqual(aware.baseline?.daysOfData, 14)
        XCTAssertEqual(aware.current?.value, 30)
        XCTAssertEqual(aware.current?.level, .low)

        // Without sleep records everything is pooled, as before this version:
        // "usual" becomes the sleeping level and the same reading looks tense.
        let pooled = StressAnalysis.analyze(hrv: history.hrv + [usual], restingHR: [], workouts: [],
                                            now: hours(2.5), calendar: calendar)
        XCTAssertEqual(pooled.baseline?.hrvMedianMs ?? 0, 62, accuracy: 0.01)
        XCTAssertEqual(pooled.baseline?.readingHRMedian ?? 0, 57, accuracy: 0.01)
        XCTAssertEqual(pooled.current?.value, 62)
        XCTAssertEqual(pooled.current?.level, .moderate)
    }

    func testTenseWakingReadingStillStandsOut() {
        let history = daySleeperHistory(days: 14)
        let tense = HRVSample(date: hours(2), sdnnMs: 36, heartRate: 78, duration: 300)
        let analysis = StressAnalysis.analyze(hrv: history.hrv + [tense], restingHR: [], workouts: [],
                                              sleep: history.sleep, now: hours(2.5), calendar: calendar)
        XCTAssertEqual(analysis.current?.value, 67)
        XCTAssertEqual(analysis.current?.level, .moderate)
    }

    // MARK: - Today

    func testTodaysSleepingReadingsAreCountedButNotScored() {
        let history = daySleeperHistory(days: 14)
        let todaysSleep = SleepSegment(start: hours(5), end: hours(14), stage: .core)
        let todaysReadings = [
            HRVSample(date: hours(1), sdnnMs: 50, heartRate: 66, duration: 300),      // awake
            HRVSample(date: hours(6), sdnnMs: 70, heartRate: 54, duration: 300),      // asleep
            HRVSample(date: hours(9), sdnnMs: 72, heartRate: 53, duration: 300),      // asleep
            HRVSample(date: hours(12), sdnnMs: 68, heartRate: 55, duration: 300),     // asleep
            HRVSample(date: hours(14.25), sdnnMs: 48, heartRate: 68, duration: 300),  // awake again
        ]
        let analysis = StressAnalysis.analyze(hrv: history.hrv + todaysReadings, restingHR: [], workouts: [],
                                              sleep: history.sleep + [todaysSleep], now: hours(15), calendar: calendar)
        XCTAssertEqual(analysis.status, .ready)
        XCTAssertEqual(analysis.todayScores.map(\.date), [hours(1), hours(14.25)])
        XCTAssertEqual(analysis.todayAsleepReadings, 3)
        XCTAssertEqual(analysis.todaySleep, [DateInterval(start: hours(5), end: hours(14))])
    }

    func testOnlySleepingReadingsTodayMeansNoScoreYet() {
        let history = daySleeperHistory(days: 14)
        let todaysSleep = SleepSegment(start: hours(5), end: hours(6.5), stage: .core)
        let todaysReadings = [
            HRVSample(date: hours(5.5), sdnnMs: 70, heartRate: 54, duration: 300),
            HRVSample(date: hours(6), sdnnMs: 72, heartRate: 53, duration: 300),
        ]
        let analysis = StressAnalysis.analyze(hrv: history.hrv + todaysReadings, restingHR: [], workouts: [],
                                              sleep: history.sleep + [todaysSleep], now: hours(7), calendar: calendar)
        XCTAssertEqual(analysis.status, .noReadingToday)
        XCTAssertNil(analysis.current)
        XCTAssertEqual(analysis.todayAsleepReadings, 2)
        XCTAssertEqual(analysis.todaySleep, [DateInterval(start: hours(5), end: hours(6.5))])
    }

    func testTodaysSleepIsClippedToToday() {
        let phoneBaseline = baseline(hrv: 50)
        // Asleep from 11 PM yesterday to 6 AM.
        let sleep = [SleepSegment(start: hours(-1), end: hours(6), stage: .core)]
        func todaySleep(_ segments: [SleepSegment], now: Date) -> [DateInterval] {
            StressAnalysis.analyze(hrv: [], restingHR: [], workouts: [], sleep: segments, now: now,
                                   preferredBaseline: phoneBaseline, calendar: calendar).todaySleep
        }
        XCTAssertEqual(todaySleep(sleep, now: hours(9)), [DateInterval(start: midnight, end: hours(6))])
        XCTAssertEqual(todaySleep(sleep, now: hours(4)), [DateInterval(start: midnight, end: hours(4))])
        // Yesterday's nap is not today's sleep.
        XCTAssertTrue(todaySleep([SleepSegment(start: hours(-10), end: hours(-9), stage: .core)], now: hours(9)).isEmpty)
    }

    func testPhoneBaselineStillLeavesSleepingReadingsUnscored() {
        // The Watch has the iPhone's baseline and only today's data.
        let sleep = [SleepSegment(start: hours(0), end: hours(6), stage: .core)]
        let readings = [
            HRVSample(date: hours(3), sdnnMs: 70, duration: 300),
            HRVSample(date: hours(8), sdnnMs: 50, duration: 300),
        ]
        let analysis = StressAnalysis.analyze(hrv: readings, restingHR: [], workouts: [], sleep: sleep, now: hours(9),
                                              preferredBaseline: baseline(hrv: 50), calendar: calendar)
        XCTAssertEqual(analysis.todayScores.map(\.hrvMs), [50])
        XCTAssertEqual(analysis.current?.value, 30)
    }

    func testDaysWithOnlySleepingReadingsDoNotCountTowardTheBaseline() {
        var hrv: [HRVSample] = []
        var sleep: [SleepSegment] = []
        for d in 1...10 {
            let start = day(d)
            sleep.append(SleepSegment(start: start.addingTimeInterval(3600), end: start.addingTimeInterval(8 * 3600), stage: .core))
            hrv.append(HRVSample(date: start.addingTimeInterval(3 * 3600), sdnnMs: 65, duration: 300))
            if d <= 3 {
                hrv.append(HRVSample(date: start.addingTimeInterval(15 * 3600), sdnnMs: 48, duration: 300))
            }
        }
        let analysis = StressAnalysis.analyze(hrv: hrv, restingHR: [], workouts: [], sleep: sleep, now: hours(12),
                                              calendar: calendar)
        XCTAssertEqual(analysis.status, .collecting(days: 3, needed: 7))
    }

    // MARK: - Still up after midnight

    func testTodayGoesOnAfterMidnightUntilSleep() {
        func start(_ sleep: [(Double, Double)], now: Double) -> Date {
            StressAnalysis.dayStart(now: hours(now), sessions: sleep.map { DateInterval(start: hours($0.0), end: hours($0.1)) },
                                    calendar: calendar)
        }
        // Woke at 7 AM, still up at half past midnight.
        XCTAssertEqual(start([(-25, -17)], now: 0.5), hours(-17))
        // 20 hours after waking it is a new day, sleep or not.
        XCTAssertEqual(start([(-25, -17)], now: 3.5), midnight)
        // Slept since: a new day.
        XCTAssertEqual(start([(-19, -10), (5, 14)], now: 15), midnight)
        XCTAssertEqual(start([(-25, -17), (-1, 6)], now: 7), midnight)
        // A nap in the evening starts no day.
        XCTAssertEqual(start([(-25, -17), (-5, -4)], now: 0.5), hours(-17))
        XCTAssertEqual(start([], now: 0.5), midnight)
    }

    func testTheEveningIsStillScoredAfterMidnight() {
        let sleep = [SleepSegment(start: hours(-25), end: hours(-17), stage: .core)]
        let readings = [-20, -12, -2].map { HRVSample(date: hours($0), sdnnMs: 50) }
        let analysis = StressAnalysis.analyze(
            hrv: readings, restingHR: [RestingHRSample(date: hours(-24), bpm: 60)], workouts: [], sleep: sleep, now: hours(0.5),
            preferredBaseline: baseline(hrv: 50), calendar: calendar)
        XCTAssertEqual(analysis.todayScores.map(\.date), [hours(-12), hours(-2)])
        XCTAssertEqual(analysis.todayRestingHR, 60)
        XCTAssertEqual(analysis.chartDay(calendar: calendar), hours(-17)...hours(7))
    }

    // MARK: - Sleep sessions

    func testSleepSessionsBridgeShortWakeUpsAndKeepNapsApart() {
        let segments = [
            SleepSegment(start: hours(14), end: hours(14.5), stage: .core),   // a nap, listed first on purpose
            SleepSegment(start: hours(-1), end: hours(2), stage: .core),
            SleepSegment(start: hours(2), end: hours(2.25), stage: .awake),   // 15 minutes awake: the same sleep
            SleepSegment(start: hours(2.25), end: hours(4), stage: .deep),
            SleepSegment(start: hours(4.75), end: hours(6), stage: .rem),     // 45 minutes later: a new stretch
            SleepSegment(start: hours(-2), end: hours(7), stage: .inBed),     // in bed is not asleep
            SleepSegment(start: hours(9), end: hours(9), stage: .core),       // empty
            SleepSegment(start: hours(10), end: hours(9.5), stage: .core),    // backwards
        ]
        XCTAssertEqual(SleepAnalyzer.sleepSessions(segments), [
            DateInterval(start: hours(-1), end: hours(4)),
            DateInterval(start: hours(4.75), end: hours(6)),
            DateInterval(start: hours(14), end: hours(14.5)),
        ])
        XCTAssertTrue(SleepAnalyzer.sleepSessions([]).isEmpty)
    }

    func testStagedSleepWinsOverAnUnstagedEstimateOfTheSameTime() {
        let segments = [
            // The iPhone's estimate covers more time than the Watch says was asleep.
            SleepSegment(start: hours(-3), end: hours(7), stage: .asleepUnspecified),
            SleepSegment(start: hours(-1), end: hours(3), stage: .core),
            // A nap only the unstaged source recorded still counts.
            SleepSegment(start: hours(14), end: hours(15), stage: .asleepUnspecified),
        ]
        XCTAssertEqual(SleepAnalyzer.sleepSessions(segments), [
            DateInterval(start: hours(-1), end: hours(3)),
            DateInterval(start: hours(14), end: hours(15)),
        ])
    }

    // MARK: - Asleep or awake

    func testReadingIsAsleepWhenAtLeastHalfOfItIsInsideSleep() {
        let sessions = [DateInterval(start: hours(0), end: hours(6))]
        func countsAsSleep(startingSecondsFromWaking seconds: Double) -> Bool {
            SleepAnalyzer.isAsleep(HRVSample(date: hours(6).addingTimeInterval(seconds), sdnnMs: 60, duration: 300),
                                   sessions: sessions)
        }
        XCTAssertTrue(countsAsSleep(startingSecondsFromWaking: -300))   // all of it
        XCTAssertTrue(countsAsSleep(startingSecondsFromWaking: -180))   // 3 of 5 minutes
        XCTAssertTrue(countsAsSleep(startingSecondsFromWaking: -150))   // exactly half
        XCTAssertFalse(countsAsSleep(startingSecondsFromWaking: -120))  // 2 of 5 minutes
        XCTAssertFalse(countsAsSleep(startingSecondsFromWaking: 60))    // after waking

        // Falling asleep: readings that start shortly before sleep does.
        func fallsAsleepInside(readingStartingSecondsBeforeSleep seconds: Double) -> Bool {
            SleepAnalyzer.isAsleep(HRVSample(date: hours(0).addingTimeInterval(-seconds), sdnnMs: 60, duration: 300),
                                   sessions: sessions)
        }
        XCTAssertTrue(fallsAsleepInside(readingStartingSecondsBeforeSleep: 120))
        XCTAssertFalse(fallsAsleepInside(readingStartingSecondsBeforeSleep: 180))
    }

    func testReadingWithoutALengthUsesItsInstant() {
        let sessions = [DateInterval(start: hours(0), end: hours(6))]
        func countsAsSleep(at h: Double) -> Bool {
            SleepAnalyzer.isAsleep(HRVSample(date: hours(h), sdnnMs: 60, duration: 0), sessions: sessions)
        }
        XCTAssertTrue(countsAsSleep(at: 0))
        XCTAssertTrue(countsAsSleep(at: 3))
        XCTAssertFalse(countsAsSleep(at: 6))     // the moment of waking counts as awake
        XCTAssertFalse(countsAsSleep(at: -0.5))
        XCTAssertFalse(countsAsSleep(at: 7))
        // A reading that ends before it starts is treated as having no length.
        XCTAssertEqual(HRVSample(date: hours(0), sdnnMs: 60, duration: -30).duration, 0)
    }

    func testOverlapAddsUpAcrossSleepSessions() {
        let sessions = [
            DateInterval(start: hours(0), end: hours(1)),
            DateInterval(start: hours(1).addingTimeInterval(120), end: hours(2)),
        ]
        // 00:58 to 01:03: two minutes in the first stretch, one in the second.
        let reading = HRVSample(date: hours(1).addingTimeInterval(-120), sdnnMs: 60, duration: 300)
        let afternoon = HRVSample(date: hours(15), sdnnMs: 45, duration: 300)
        let split = SleepAnalyzer.split([reading, afternoon], sessions: sessions)
        XCTAssertEqual(split.asleep, [reading])
        XCTAssertEqual(split.awake, [afternoon])
    }

    func testWithoutSleepRecordsEveryReadingCountsAsAwake() {
        let readings = [HRVSample(date: hours(3), sdnnMs: 70), HRVSample(date: hours(15), sdnnMs: 45)]
        let split = SleepAnalyzer.split(readings, sessions: [])
        XCTAssertEqual(split.awake, readings)
        XCTAssertTrue(split.asleep.isEmpty)
    }

    // MARK: - One vote per day

    func testWeightedMedianMatchesMedianForEqualWeights() {
        func equal(_ values: [Double], weight: Double) -> [(value: Double, weight: Double)] {
            values.map { (value: $0, weight: weight) }
        }
        XCTAssertNil(Statistics.weightedMedian([]))
        XCTAssertNil(Statistics.weightedMedian(equal([1, 2], weight: 0)))
        XCTAssertEqual(Statistics.weightedMedian(equal([3, 1, 2], weight: 1)), 2)
        XCTAssertEqual(Statistics.weightedMedian(equal([4, 1, 3, 2], weight: 1)), 2.5)
        // Thirds do not add up exactly in floating point.
        XCTAssertEqual(Statistics.weightedMedian(equal([6, 1, 5, 2, 4, 3], weight: 1.0 / 3)), 3.5)
        XCTAssertEqual(Statistics.weightedRobustSpread(equal([5, 5, 5], weight: 1)), 0)
        XCTAssertEqual(Statistics.weightedRobustSpread(equal([1, 2, 3, 4, 100], weight: 0.2)) ?? 0, 1.4826, accuracy: 0.0001)
    }

    func testWeightedMedianFollowsTheWeights() {
        // Nine readings from one day share one vote; two other days have one reading each.
        var entries: [(value: Double, weight: Double)] = (0..<9).map { _ in (value: 10.0, weight: 1.0 / 9) }
        entries.append((value: 50.0, weight: 1.0))
        entries.append((value: 60.0, weight: 1.0))
        XCTAssertEqual(Statistics.weightedMedian(entries), 50)
        XCTAssertEqual(Statistics.median(entries.map { $0.value }), 10)
    }

    func testOneDayOfManyReadingsDoesNotOutvoteTheOthers() {
        var hrv: [HRVSample] = []
        for d in 1...9 {
            hrv.append(HRVSample(date: day(d).addingTimeInterval(15 * 3600), sdnnMs: 50, heartRate: 60))
        }
        // One day spent sitting still: a hundred readings, all much lower.
        for i in 0..<100 {
            hrv.append(HRVSample(date: day(10).addingTimeInterval(8 * 3600 + Double(i) * 300), sdnnMs: 20,
                                 heartRate: 90, duration: 300))
        }
        let baseline = BaselineBuilder.build(hrv: hrv, restingHR: [], endingBefore: midnight, calendar: calendar)!
        XCTAssertEqual(baseline.hrvMedianMs, 50, accuracy: 0.001)
        XCTAssertEqual(baseline.lnHRVSpread, 0.10, accuracy: 0.0001)        // floor: nine of ten days agree
        XCTAssertEqual(baseline.readingHRMedian ?? 0, 60, accuracy: 0.001)
        XCTAssertEqual(baseline.readingHRSpread ?? 0, 3, accuracy: 0.0001)  // floor
        XCTAssertEqual(baseline.daysOfData, 10)
    }

    // MARK: - Readings have a length

    func testReadingThatRunsIntoAWorkoutIsSkipped() {
        let scorer = StressScorer()
        let workout = DateInterval(start: hours(10), duration: 3600)
        func isAffected(readingAtSeconds seconds: Double) -> Bool {
            scorer.isAffectedByWorkout(HRVSample(date: midnight.addingTimeInterval(seconds), sdnnMs: 50, duration: 300),
                                       workouts: [workout])
        }
        XCTAssertFalse(isAffected(readingAtSeconds: 9 * 3600 + 54 * 60))   // 09:54 to 09:59
        XCTAssertTrue(isAffected(readingAtSeconds: 9 * 3600 + 57 * 60))    // 09:57 to 10:02
        XCTAssertTrue(isAffected(readingAtSeconds: 11.5 * 3600))           // 30 minutes after the end
        XCTAssertFalse(isAffected(readingAtSeconds: 11.5 * 3600 + 60))
    }

    func testHeartRateWindowCoversAFiveMinuteReading() {
        let start = hours(15)
        let reading = HRVSample(date: start, sdnnMs: 50, duration: 300)
        let heartRate = [
            HeartRateSample(date: start.addingTimeInterval(-90), bpm: 200),  // too early
            HeartRateSample(date: start.addingTimeInterval(-30), bpm: 66),
            HeartRateSample(date: start.addingTimeInterval(150), bpm: 70),
            HeartRateSample(date: start.addingTimeInterval(330), bpm: 74),   // within a minute of the end
            HeartRateSample(date: start.addingTimeInterval(400), bpm: 200),  // too late
        ]
        let attached = HRVSample.attachingHeartRate(to: [reading], from: heartRate)
        XCTAssertEqual(attached[0].heartRate ?? 0, 70, accuracy: 0.001)
        XCTAssertEqual(attached[0].duration, 300)
        XCTAssertEqual(HRVSample.heartRateWindows(for: [reading]),
                       [DateInterval(start: start.addingTimeInterval(-60), end: start.addingTimeInterval(360))])
    }

    // MARK: - Overnight baseline

    func testOvernightHRVUsesOnlyReadingsFromThatNight() {
        let night = SleepNight(start: hours(-1), end: hours(6), asleep: 7 * 3600, deep: 0, rem: 0, core: 0, awake: 0)
        let asleep = [
            HRVSample(date: hours(2), sdnnMs: 40, duration: 300),
            HRVSample(date: hours(4), sdnnMs: 90, duration: 300),
            HRVSample(date: hours(14), sdnnMs: 20, duration: 300),   // a nap that afternoon
            HRVSample(date: hours(-20), sdnnMs: 20, duration: 300),  // the night before
        ]
        // Geometric mean of 40 and 90.
        XCTAssertEqual(RecoveryCalculator.overnightHRV(asleep: asleep, night: night) ?? 0, 60, accuracy: 0.001)
        XCTAssertNil(RecoveryCalculator.overnightHRV(asleep: [], night: night))
    }

    func testOvernightBaselineNeedsSevenNights() {
        let six = nights(6) { _ in 60 }
        XCTAssertNil(BaselineBuilder.buildOvernight(asleep: six.asleep, sleepSegments: six.sleep, restingHR: [],
                                                    endingBefore: midnight, calendar: calendar))

        let ten = nights(10) { _ in 60 }
        let restingHR = [RestingHRSample(date: day(1).addingTimeInterval(8 * 3600), bpm: 58)]
        let baseline = BaselineBuilder.buildOvernight(asleep: ten.asleep, sleepSegments: ten.sleep, restingHR: restingHR,
                                                      endingBefore: midnight, calendar: calendar)
        XCTAssertEqual(baseline?.hrvMedianMs ?? 0, 60, accuracy: 0.001)
        XCTAssertEqual(baseline?.lnHRVSpread ?? 0, 0.08, accuracy: 0.0001) // floor
        XCTAssertEqual(baseline?.daysOfData, 10)
        XCTAssertEqual(baseline?.isCalibrated, false)
        XCTAssertEqual(baseline?.restingHRMedian, 58)
        XCTAssertNil(baseline?.readingHRMedian)
        XCTAssertEqual(baseline?.isUsable, true)
    }

    func testEachNightIsOneValueInTheOvernightBaseline() {
        var history = nights(9) { _ in 60 }
        // One restless night with forty more readings must not outvote the other eight.
        for i in 1...40 {
            history.asleep.append(HRVSample(date: day(5).addingTimeInterval(600 + Double(i) * 300), sdnnMs: 30,
                                            duration: 300))
        }
        let baseline = BaselineBuilder.buildOvernight(asleep: history.asleep, sleepSegments: history.sleep, restingHR: [],
                                                      endingBefore: midnight, calendar: calendar)
        XCTAssertEqual(baseline?.hrvMedianMs ?? 0, 60, accuracy: 0.001)
        XCTAssertEqual(baseline?.daysOfData, 9)
    }

    func testOvernightBaselineLeavesOutLastNight() {
        // Last night belongs to today, so it must not be part of its own baseline.
        var history = nights(8) { _ in 60 }
        history.sleep.append(SleepSegment(start: hours(-1), end: hours(7), stage: .core))
        history.asleep.append(HRVSample(date: hours(3), sdnnMs: 20, duration: 300))
        let baseline = BaselineBuilder.buildOvernight(asleep: history.asleep, sleepSegments: history.sleep, restingHR: [],
                                                      endingBefore: midnight, calendar: calendar)
        XCTAssertEqual(baseline?.daysOfData, 8)
        XCTAssertEqual(baseline?.hrvMedianMs ?? 0, 60, accuracy: 0.001)
    }

    // MARK: - Recovery

    func testRecoveryComparesLastNightWithOtherNights() {
        // Asleep 11 PM to 7 AM. Sleeping HRV is 66 ms as usual, waking HRV 50 ms as usual.
        let sleep = [SleepSegment(start: hours(-1), end: hours(7), stage: .core)]
        let hrv = [
            HRVSample(date: hours(2), sdnnMs: 66, duration: 300),
            HRVSample(date: hours(5), sdnnMs: 66, duration: 300),
            HRVSample(date: hours(10), sdnnMs: 50, duration: 300),
        ]
        let report = DailyAnalyzer.report(
            dayCount: 2, now: hours(12), sleepSegments: sleep, hrv: hrv, heartRate: [],
            restingHR: [RestingHRSample(date: hours(8), bpm: 60)], workouts: [],
            baseline: baseline(hrv: 50), overnightBaseline: baseline(hrv: 66, spread: 0.08),
            maxHeartRate: 190, calendar: calendar
        )
        // An ordinary night: 0.55 * 55 + 0.25 * 55 + 0.20 * 100.
        XCTAssertEqual(report.today?.recovery?.value, 64)
        XCTAssertEqual(report.today?.recovery?.nightlyHRVMs ?? 0, 66, accuracy: 0.001)
        // Only the waking reading is scored for stress, and it is at the waking baseline.
        XCTAssertEqual(report.today?.averageStress, 30)
        XCTAssertFalse(report.todaySleepIsFromYesterday)
    }

    func testLowSleepingHRVLowersRecoveryEvenIfItIsAboveWakingLevel() {
        // 58 ms would be a good waking reading (usual 50) but is a poor night (usual 66).
        let sleep = [SleepSegment(start: hours(-1), end: hours(7), stage: .core)]
        let hrv = [HRVSample(date: hours(3), sdnnMs: 58, duration: 300)]
        let report = DailyAnalyzer.report(
            dayCount: 2, now: hours(12), sleepSegments: sleep, hrv: hrv, heartRate: [], restingHR: [], workouts: [],
            baseline: baseline(hrv: 50), overnightBaseline: baseline(hrv: 66, spread: 0.08),
            maxHeartRate: 190, calendar: calendar
        )
        XCTAssertEqual(report.today?.recovery?.hrvPart ?? 0, 22.7, accuracy: 0.1)
        XCTAssertEqual(report.today?.recovery?.value, 43)
        // The sleeping reading is not a stress reading.
        XCTAssertNil(report.today?.averageStress)
    }

    func testNightWithoutSleepingReadingsFallsBackToWakingReadings() {
        // The Watch was on its charger overnight: the iPhone recorded the sleep,
        // HRV only starts after waking.
        let sleep = [SleepSegment(start: hours(-1), end: hours(7), stage: .asleepUnspecified)]
        let hrv = [HRVSample(date: hours(7.5), sdnnMs: 50, duration: 300)]
        let report = DailyAnalyzer.report(
            dayCount: 2, now: hours(12), sleepSegments: sleep, hrv: hrv, heartRate: [], restingHR: [], workouts: [],
            baseline: baseline(hrv: 50), overnightBaseline: baseline(hrv: 66, spread: 0.08),
            maxHeartRate: 190, calendar: calendar
        )
        // Waking reading against the waking baseline: (0.55 * 55 + 0.20 * 100) / 0.75.
        XCTAssertEqual(report.today?.recovery?.nightlyHRVMs ?? 0, 50, accuracy: 0.001)
        XCTAssertEqual(report.today?.recovery?.value, 67)
    }

    func testFirstNightsUseWakingReadingsAfterTheSleep() {
        // Sleep is recorded but there is no overnight baseline yet.
        let sleep = [SleepSegment(start: hours(-1), end: hours(7), stage: .core)]
        let hrv = [
            HRVSample(date: hours(3), sdnnMs: 66, duration: 300),     // asleep: no baseline to compare it with yet
            HRVSample(date: hours(7.25), sdnnMs: 52, duration: 300),  // just after waking
        ]
        let report = DailyAnalyzer.report(
            dayCount: 2, now: hours(12), sleepSegments: sleep, hrv: hrv, heartRate: [], restingHR: [], workouts: [],
            baseline: baseline(hrv: 50), maxHeartRate: 190, calendar: calendar
        )
        XCTAssertEqual(report.today?.recovery?.nightlyHRVMs ?? 0, 52, accuracy: 0.001)
        XCTAssertEqual(report.today?.recovery?.value, 71)
    }

    func testNoRecoveryIsGuessedBeforeTodaysSleep() {
        // 2 AM, still awake. The last recorded sleep was two nights ago, so
        // nothing carries over, and a waking reading after midnight is no
        // "overnight" reading.
        let sleep = [SleepSegment(start: hours(-49), end: hours(-41), stage: .core)]
        let hrv = [HRVSample(date: hours(0.5), sdnnMs: 45, duration: 300)]
        func report(sleep: [SleepSegment], overnightBaseline: Baseline?) -> DailyReport {
            DailyAnalyzer.report(
                dayCount: 2, now: hours(2), sleepSegments: sleep, hrv: hrv, heartRate: [], restingHR: [], workouts: [],
                baseline: baseline(hrv: 50), overnightBaseline: overnightBaseline, maxHeartRate: 190, calendar: calendar
            )
        }
        XCTAssertNil(report(sleep: sleep, overnightBaseline: baseline(hrv: 66, spread: 0.08)).today?.recovery)
        XCTAssertNil(report(sleep: sleep, overnightBaseline: nil).today?.recovery)
        XCTAssertNil(report(sleep: sleep, overnightBaseline: nil).readiness)
        // Someone who never records sleep keeps the old estimate from the first reading of the morning.
        XCTAssertNotNil(report(sleep: [], overnightBaseline: nil).today?.recovery)
    }

    func testWakingEstimateNeverUsesAReadingFromBeforeTheNight() {
        // In bed from 1 AM to 8 AM.
        let night = SleepNight(start: hours(1), end: hours(8), asleep: 7 * 3600, deep: 0, rem: 0, core: 0, awake: 0)
        let beforeBed = HRVSample(date: hours(0.5), sdnnMs: 45)
        let midMorning = HRVSample(date: hours(10), sdnnMs: 52)
        XCTAssertNil(RecoveryCalculator.nightlyHRV(samples: [beforeBed], night: night, day: midnight, calendar: calendar))
        XCTAssertEqual(RecoveryCalculator.nightlyHRV(samples: [beforeBed, midMorning], night: night, day: midnight,
                                                     calendar: calendar), 52)
    }

    func testWithoutSleepRecordsTheMorningReadingStillGivesRecovery() {
        let hrv = [HRVSample(date: hours(8), sdnnMs: 50), HRVSample(date: hours(15), sdnnMs: 30)]
        let report = DailyAnalyzer.report(
            dayCount: 2, now: hours(16), sleepSegments: [], hrv: hrv, heartRate: [], restingHR: [], workouts: [],
            baseline: baseline(hrv: 50), maxHeartRate: 190, calendar: calendar
        )
        XCTAssertEqual(report.today?.recovery?.value, 55)
        XCTAssertFalse(report.todaySleepIsFromYesterday)
    }

    // MARK: - Before today's sleep

    /// Asleep from 5 AM to 2 PM yesterday, with readings asleep and awake.
    private func lateSleeperReport(now: Date) -> DailyReport {
        let sleep = [SleepSegment(start: hours(-19), end: hours(-10), stage: .core)]
        let hrv = [
            HRVSample(date: hours(-16), sdnnMs: 66, duration: 300),  // asleep yesterday morning
            HRVSample(date: hours(-4), sdnnMs: 50, duration: 300),   // awake yesterday evening
            HRVSample(date: hours(1), sdnnMs: 50, duration: 300),    // awake after midnight
        ]
        return DailyAnalyzer.report(
            dayCount: 3, now: now, sleepSegments: sleep, hrv: hrv, heartRate: [], restingHR: [], workouts: [],
            baseline: baseline(hrv: 50), overnightBaseline: baseline(hrv: 66, spread: 0.08),
            maxHeartRate: 190, calendar: calendar
        )
    }

    func testLastSleepCarriesOverUntilTheNextOne() {
        // 2 AM: yesterday's sleep ended 12 hours ago and bedtime is hours away.
        let report = lateSleeperReport(now: hours(2))
        // The trend keeps each day as it is: nothing has been slept today.
        XCTAssertEqual(report.days.count, 3)
        XCTAssertNil(report.days[2].sleep)
        XCTAssertNil(report.days[2].recovery)
        XCTAssertEqual(report.days[1].recovery?.value, 67)
        // The cards show the sleep and recovery you are living on.
        XCTAssertTrue(report.todaySleepIsFromYesterday)
        XCTAssertEqual(report.today?.day, midnight)
        XCTAssertEqual(report.today?.sleep?.end, hours(-10))
        XCTAssertEqual(report.today?.sleepPerformance, 1)
        XCTAssertEqual(report.today?.recovery, report.days[1].recovery)
        XCTAssertNotNil(report.readiness)
        // Stress stays today's own.
        XCTAssertEqual(report.today?.averageStress, 30)
        // Journal tags logged now belong with the sleep still to come, whose
        // recovery is compared with the day before it: yesterday.
        XCTAssertEqual(report.journalDay, report.days[1].day)
    }

    func testSleepFromLongAgoDoesNotCarryOver() {
        // 11 AM: that sleep ended 21 hours ago.
        let report = lateSleeperReport(now: hours(11))
        XCTAssertFalse(report.todaySleepIsFromYesterday)
        XCTAssertEqual(report.journalDay, midnight)
        XCTAssertNil(report.today?.sleep)
        XCTAssertNil(report.today?.recovery)
        XCTAssertNil(report.readiness)
    }

    // MARK: - iPhone to Watch

    func testBaselineFromAnOlderVersionIsNotCurrent() throws {
        // What builds before this version sent: a pooled baseline and no version.
        let json = #"{"baseline":{"lnHRVMedian":4.1,"lnHRVSpread":0.2,"restingHRMedian":60,"restingHRSpread":3,"daysOfData":20,"isCalibrated":true},"computedAt":0}"#
        let old = try JSONDecoder().decode(BaselineTransfer.self, from: Data(json.utf8))
        XCTAssertNil(old.algorithm)
        XCTAssertFalse(old.isCurrentAlgorithm)
        XCTAssertTrue(old.baseline.isUsable)

        let current = BaselineTransfer(baseline: old.baseline, computedAt: midnight)
        XCTAssertEqual(current.algorithm, BaselineTransfer.currentAlgorithm)
        let decoded = try JSONDecoder().decode(BaselineTransfer.self, from: JSONEncoder().encode(current))
        XCTAssertTrue(decoded.isCurrentAlgorithm)
    }
}
