import Foundation
import XCTest
@testable import StressCore

/// Weekly recap and journal-tag impacts.
final class InsightTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }()

    private func day(_ number: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: number))!
    }

    private func summary(_ number: Int, recovery: Int?, sleepHours: Double? = nil, stress: Double? = nil, strain: Double = 8) -> DaySummary {
        let start = day(number)
        let sleep = sleepHours.map {
            SleepNight(start: start.addingTimeInterval(-3600), end: start.addingTimeInterval(-3600 + $0 * 3600),
                       asleep: $0 * 3600, deep: 0, rem: 0, core: 0, awake: 0)
        }
        return DaySummary(
            day: start,
            sleep: sleep,
            sleepNeed: 8 * 3600,
            sleepPerformance: nil,
            recovery: recovery.map {
                RecoveryScore(value: $0, zone: RecoveryZone(score: $0), hrvPart: 0, restingHRPart: nil, sleepPart: nil, nightlyHRVMs: 50)
            },
            strain: StrainScore(value: strain, trimp: 0, minutesInZones: []),
            averageStress: stress
        )
    }

    // MARK: Weekly recap

    func testRecapComparesTheLastSevenDaysWithTheSevenBefore() throws {
        let lastWeek = (1...7).map { summary($0, recovery: 50, sleepHours: 7, stress: 40, strain: 10) }
        let thisWeek = (8...14).map { summary($0, recovery: 60 + ($0 - 8) * 2, sleepHours: 8, stress: 30, strain: 12) }
        let recap = try XCTUnwrap(WeeklyRecap.make(days: lastWeek + thisWeek))
        // 60, 62, ... 72: mean 66.
        XCTAssertEqual(recap.recovery.thisWeek, 66)
        XCTAssertEqual(recap.recovery.change, 16)
        XCTAssertEqual(recap.sleepHours.change, 1)
        XCTAssertEqual(recap.stress.change, -10)
        XCTAssertEqual(recap.strain.change, 2)
        XCTAssertEqual(recap.bestRecoveryDay, day(14))
        XCTAssertEqual(recap.daysWithData, 7)
    }

    func testRecapNeedsThreeDaysAndSkipsEmptyDays() throws {
        let sparse = (1...7).map { summary($0, recovery: nil) } + [summary(8, recovery: 70), summary(9, recovery: 40)]
        XCTAssertNil(WeeklyRecap.make(days: sparse))

        // A day with nothing (watch off) adds no zero strain, today's strain
        // (still building up) is left out, and an empty last week gives no change.
        let days = [summary(1, recovery: nil, strain: 0), summary(2, recovery: 70, strain: 9),
                    summary(3, recovery: 60, strain: 11), summary(4, recovery: 50, stress: 55, strain: 3)]
        let recap = try XCTUnwrap(WeeklyRecap.make(days: days))
        XCTAssertEqual(recap.strain.thisWeek, 10)
        XCTAssertNil(recap.recovery.lastWeek)
        XCTAssertNil(recap.recovery.change)
        XCTAssertEqual(recap.mostStressedDay, day(4))
    }

    // MARK: Journal

    func testJournalKeepsTheNewerEditOfADay() {
        var phone = WellbeingRecord()
        phone.setTags([.alcohol], on: day(3).addingTimeInterval(20 * 3600), at: day(3).addingTimeInterval(21 * 3600), calendar: calendar)
        var watch = WellbeingRecord()
        watch.setTags([.alcohol, .lateMeal], on: day(3), at: day(3).addingTimeInterval(22 * 3600), calendar: calendar)

        let fromPhone = phone
        phone.merge(watch)
        watch.merge(fromPhone)
        XCTAssertEqual(phone, watch)
        XCTAssertEqual(phone.tags(on: day(3), calendar: calendar), [.alcohol, .lateMeal])
        XCTAssertEqual(phone.journal.count, 1)
    }

    func testOlderRecordsWithoutAJournalStillDecode() throws {
        let json = #"{"moods":[],"breathing":[{"date":0,"seconds":60}]}"#
        let record = try JSONDecoder().decode(WellbeingRecord.self, from: Data(json.utf8))
        XCTAssertEqual(record.breathing.count, 1)
        XCTAssertTrue(record.journal.isEmpty)
    }

    func testImpactComparesTheMorningAfter() throws {
        // Tags on days 1...8; recovery is read on days 2...9.
        let tagged: [Int: Set<JournalTag>] = [1: [.alcohol], 2: [], 3: [.alcohol], 4: [.lateMeal], 5: [.alcohol], 6: [], 7: [], 8: [.alcohol]]
        let journal = tagged.map { JournalDay(day: day($0.key), tags: $0.value, updatedAt: day($0.key)) }
        let recovery: [Int: Int] = [2: 40, 3: 70, 4: 44, 5: 72, 6: 36, 7: 68, 8: 74, 9: 40]
        let days = (2...9).map { summary($0, recovery: recovery[$0]) } + [summary(10, recovery: 99)] // day 9 has no entry

        let impacts = JournalAnalyzer.impacts(journal: journal, days: days, calendar: calendar)
        let alcohol = try XCTUnwrap(impacts.first { $0.tag == .alcohol })
        // After alcohol (days 1, 3, 5, 8): 40, 44, 36, 40 → 40. Otherwise (2, 4, 6, 7): 70, 72, 68, 74 → 71.
        XCTAssertEqual(alcohol.recoveryWith, 40)
        XCTAssertEqual(alcohol.recoveryWithout, 71)
        XCTAssertEqual(alcohol.difference, -31)
        XCTAssertEqual(alcohol.daysWith, 4)
        // Late meal has one day: not enough to compare.
        XCTAssertNil(impacts.first { $0.tag == .lateMeal })
        XCTAssertEqual(impacts.first?.tag, .alcohol)
    }
}
