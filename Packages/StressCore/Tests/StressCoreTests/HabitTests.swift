import Foundation
import XCTest
@testable import StressCore

/// What goes together with calmer days, today's movement against usual, and
/// the months.
final class HabitTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }()

    private func date(_ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private func score(_ month: Int, _ day: Int, _ value: Int, hour: Int = 10) -> StressScore {
        StressScore(date: date(month, day, hour), value: value, level: StressLevel(score: value), hrvMs: 50, hrvZ: 0,
                    restingHRZ: nil, heartRate: nil, heartRateZ: nil, hrvChangeFromBaseline: 0)
    }

    // MARK: Habits

    func testEnoughSleepAgainstShortNights() throws {
        // Eight days after 7.5 h at 30 points, seven after 6 h at 45.
        let days = (1...15).map { HabitDay(day: date(11, $0), averageStress: $0 <= 8 ? 30 : 45, sleepHours: $0 <= 8 ? 7.5 : 6) }
        let effects = HabitAnalyzer.effects(days: days, activity: [])
        XCTAssertEqual(effects.map(\.habit), [.enoughSleep], "nothing is known about steps or daylight")
        let effect = try XCTUnwrap(effects.first)
        XCTAssertEqual(effect.with, HabitEffect.Side(days: 8, calmDays: 8, averageStress: 30))
        XCTAssertEqual(effect.without, HabitEffect.Side(days: 7, calmDays: 0, averageStress: 45))
        XCTAssertEqual(effect.relief, 15, accuracy: 1e-9)
        XCTAssertTrue(effect.isClear)
        XCTAssertEqual(effect.without.level, .moderate)
    }

    func testTooFewDaysOrTooSmallADifferenceIsNotClear() throws {
        let few = (1...9).map { HabitDay(day: date(11, $0), averageStress: 30, sleepHours: $0 <= 4 ? 8 : 5) }
        XCTAssertTrue(HabitAnalyzer.effects(days: few, activity: []).isEmpty, "only 4 long nights")

        let six = (1...12).map { HabitDay(day: date(11, $0), averageStress: $0 <= 6 ? 20 : 50, sleepHours: $0 <= 6 ? 8 : 5) }
        XCTAssertFalse(try XCTUnwrap(HabitAnalyzer.effects(days: six, activity: []).first).isClear, "6 days a side")

        let close = (1...20).map { HabitDay(day: date(11, $0), averageStress: $0 <= 10 ? 30 : 33, sleepHours: $0 <= 10 ? 8 : 5) }
        XCTAssertFalse(try XCTUnwrap(HabitAnalyzer.effects(days: close, activity: []).first).isClear)
    }

    func testStepsAndDaylightUseOnlyDaysWithAValue() throws {
        let days = (1...20).map { HabitDay(day: date(11, $0), averageStress: $0.isMultiple(of: 2) ? 50 : 30, sleepHours: nil) }
        let activity = (1...20).map { number -> DailyActivity in
            // Even days: outdoors, but tenser. The last four have no daylight value.
            DailyActivity(day: date(11, number), steps: Double(number) * 100,
                          daylightMinutes: number > 16 ? nil : number.isMultiple(of: 2) ? 20 : 19, exerciseMinutes: nil)
        }
        let effects = HabitAnalyzer.effects(days: days, activity: activity)
        XCTAssertEqual(effects.map(\.habit), [.daylight, .moreSteps])
        XCTAssertEqual(effects[0].with.days, 8)
        XCTAssertEqual(effects[0].without.days, 8)
        XCTAssertEqual(effects[0].relief, -20, accuracy: 1e-9)
        // Days 11...20 have more steps than the median of 1050.
        XCTAssertEqual(effects[1].with.days, 10)
        XCTAssertEqual(effects[1].relief, 0, accuracy: 1e-9)
    }

    // MARK: Today against a usual day

    func testActivityStanding() throws {
        let earlier = (16...19).map { DailyActivity(day: date(11, $0), steps: 5_000, daylightMinutes: $0 == 16 ? nil : 30, exerciseMinutes: 0) }
        let today = DailyActivity(day: date(11, 20), steps: 2_000, daylightMinutes: nil, exerciseMinutes: 12)
        let standing = ActivityStanding.make(days: earlier + [today], today: date(11, 20, 13), calendar: calendar)
        XCTAssertEqual(standing.steps, ActivityStanding.Amount(today: 2_000, usual: 5_000))
        XCTAssertEqual(try XCTUnwrap(standing.steps.fraction), 0.4, accuracy: 1e-9)
        XCTAssertEqual(standing.daylight, ActivityStanding.Amount(today: 0, usual: 30))
        XCTAssertNil(standing.exercise.fraction, "a usual day of nothing is no goal")

        XCTAssertEqual(standing.advice(hour: 13, isStrainAboveTarget: false), .daylight)
        XCTAssertEqual(standing.advice(hour: 18, isStrainAboveTarget: false), .walk, "too dark for sun")
        XCTAssertEqual(standing.advice(hour: 23, isStrainAboveTarget: false), .fine)
        XCTAssertEqual(standing.advice(hour: 13, isStrainAboveTarget: true), .enough)
    }

    func testActivityStandingWithoutDaylightOrHistory() {
        let today = DailyActivity(day: date(11, 20), steps: 900, daylightMinutes: nil, exerciseMinutes: nil)
        let standing = ActivityStanding.make(days: [today], today: date(11, 20, 13), calendar: calendar)
        XCTAssertNil(standing.daylight)
        XCTAssertNil(standing.steps.usual)
        XCTAssertEqual(standing.exercise.today, 0)
        XCTAssertEqual(standing.advice(hour: 13, isStrainAboveTarget: false), .fine)
    }

    // MARK: Months

    func testMonthCountsDaysByTheirAverage() throws {
        let scores = [score(11, 1, 20), score(11, 1, 50, hour: 15), score(11, 2, 60), score(11, 9, 80),
                      score(10, 31, 90), score(11, 20, 90, hour: 20)]
        let month = try XCTUnwrap(MonthSummary.make(scores: scores, monthOf: date(11, 5), now: date(11, 20, 12), calendar: calendar))
        XCTAssertEqual(month.month, date(11, 1))
        XCTAssertEqual(month.days.map(\.averageScore), [35, 60, 80], "October and later today are left out")
        XCTAssertEqual([month.count(.low), month.count(.moderate), month.count(.high)], [1, 1, 1])
        XCTAssertEqual(month.weeks.map(\.firstDay), [1, 8, 15])
        XCTAssertEqual(month.weeks.map(\.lastDay), [7, 14, 20])
        XCTAssertEqual(month.weeks.map(\.level), [.moderate, .high, nil])
        XCTAssertNil(MonthSummary.make(scores: scores, monthOf: date(9, 5), now: date(11, 20), calendar: calendar))
    }

    func testAPastMonthRunsToItsLastDay() throws {
        let month = try XCTUnwrap(MonthSummary.make(scores: [score(10, 31, 20)], monthOf: date(10, 1), now: date(11, 20), calendar: calendar))
        XCTAssertEqual(month.weeks.last?.firstDay, 29)
        XCTAssertEqual(month.weeks.last?.lastDay, 31)
        XCTAssertEqual(month.weeks.last?.calmDays, 1)
    }

    func testMonthsAreComparedOverTheSameDays() throws {
        let now = date(11, 10, 23)
        let current = try XCTUnwrap(MonthSummary.make(scores: (1...10).map { score(11, $0, $0 <= 8 ? 20 : 60) }, monthOf: now, now: now, calendar: calendar))
        // October: 4 relaxed days in the first ten, all relaxed after that.
        let october = (1...31).map { score(10, $0, $0 <= 6 ? 60 : 20) }
        let previous = try XCTUnwrap(MonthSummary.make(scores: october, monthOf: date(10, 1), now: now, calendar: calendar))
        XCTAssertEqual(current.compared(with: previous, now: now, calendar: calendar),
                       MonthSummary.Comparison(throughDay: 10, calmDays: 8, previousCalmDays: 4, change: .calmer))

        let sparse = try XCTUnwrap(MonthSummary.make(scores: (1...6).map { score(10, $0, 20) }, monthOf: date(10, 1), now: now, calendar: calendar))
        XCTAssertNil(current.compared(with: sparse, now: now, calendar: calendar))
    }
}
