import Foundation
import XCTest
@testable import StressCore

final class WellbeingTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Double) -> Date {
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: day))!
        return start.addingTimeInterval(hour * 3600)
    }

    func testMergeIsIdempotentAndOrderIndependent() {
        let a = MoodEntry(date: date(7, 9), mood: .good, stress: 31)
        let b = MoodEntry(date: date(7, 12), mood: .low, stress: 71)
        let s = BreathingSession(date: date(7, 10), seconds: 60)

        var watch = WellbeingRecord(moods: [b], breathing: [s])
        var phone = WellbeingRecord(moods: [a])
        let fromWatch = watch
        watch.merge(phone)
        phone.merge(fromWatch)
        phone.merge(fromWatch) // delivered twice

        XCTAssertEqual(watch, phone)
        XCTAssertEqual(phone.moods, [a, b])
        XCTAssertEqual(phone.breathing, [s])
    }

    func testShortBreathingIsNotKept() {
        var record = WellbeingRecord()
        XCTAssertFalse(record.add(BreathingSession(date: date(7, 10), seconds: 4)))
        XCTAssertTrue(record.add(BreathingSession(date: date(7, 11), seconds: 180)))
        record.merge(WellbeingRecord(breathing: [BreathingSession(date: date(7, 12), seconds: 2)]))
        XCTAssertEqual(record.breathing.count, 1)
    }

    func testDailyTotalsUseTheCalendarDay() {
        let record = WellbeingRecord(
            moods: [
                MoodEntry(date: date(6, 23.5), mood: .okay, stress: nil),
                MoodEntry(date: date(7, 0.5), mood: .great, stress: 20),
            ],
            breathing: [
                BreathingSession(date: date(6, 23.9), seconds: 60),
                BreathingSession(date: date(7, 8), seconds: 120),
                BreathingSession(date: date(7, 20), seconds: 60),
            ]
        )
        XCTAssertEqual(record.moods(on: date(7, 12), calendar: calendar).map(\.mood), [.great])
        XCTAssertEqual(record.breathingSeconds(on: date(7, 12), calendar: calendar), 180)
        XCTAssertEqual(record.breathingSeconds(on: date(6, 12), calendar: calendar), 60)
    }

    func testPruneDropsOldEntries() {
        var record = WellbeingRecord(
            moods: [MoodEntry(date: date(1, 9), mood: .good, stress: nil), MoodEntry(date: date(7, 9), mood: .good, stress: nil)],
            breathing: [BreathingSession(date: date(1, 9), seconds: 60)]
        )
        record.prune(before: date(5, 0))
        XCTAssertEqual(record.moods.count, 1)
        XCTAssertTrue(record.breathing.isEmpty)
    }

    func testRoundTripsThroughJSON() throws {
        let record = WellbeingRecord(
            moods: [MoodEntry(date: date(7, 9), mood: .rough, stress: 82)],
            breathing: [BreathingSession(date: date(7, 10), seconds: 90)]
        )
        let decoded = try JSONDecoder().decode(WellbeingRecord.self, from: JSONEncoder().encode(record))
        XCTAssertEqual(decoded, record)
    }

    func testInsightNeedsFiveScoredCheckIns() {
        let record = WellbeingRecord(moods: (0..<4).map {
            MoodEntry(date: date(7, Double($0)), mood: .good, stress: 30)
        } + [MoodEntry(date: date(7, 5), mood: .rough, stress: nil)])
        let insight = record.moodStressInsight(since: date(1, 0))
        XCTAssertEqual(insight.scoredCheckIns, 4)
        XCTAssertFalse(insight.isReady)
        XCTAssertNil(insight.tracksFeeling)
    }

    func testInsightAveragesByMoodBestFirst() {
        let record = WellbeingRecord(moods: [
            MoodEntry(date: date(5, 9), mood: .great, stress: 20),
            MoodEntry(date: date(5, 12), mood: .good, stress: 30),
            MoodEntry(date: date(6, 9), mood: .good, stress: 40),
            MoodEntry(date: date(6, 15), mood: .low, stress: 60),
            MoodEntry(date: date(7, 9), mood: .rough, stress: 80),
            MoodEntry(date: date(7, 12), mood: .rough, stress: 70),
            MoodEntry(date: date(1, 9), mood: .great, stress: 90), // before the window
        ])
        let insight = record.moodStressInsight(since: date(4, 0))
        XCTAssertTrue(insight.isReady)
        XCTAssertEqual(insight.scoredCheckIns, 6)
        XCTAssertEqual(insight.rows.map(\.mood), [.great, .good, .low, .rough])
        XCTAssertEqual(insight.rows.map(\.averageStress), [20, 35, 60, 75])
        XCTAssertEqual(insight.rows.map(\.count), [1, 2, 1, 2])
        // Down/rough average 70, good/great 30: a clear gap.
        XCTAssertEqual(insight.tracksFeeling, true)
    }

    func testInsightSaysSoWhenTheEstimateDoesNotFollowTheFeeling() {
        let record = WellbeingRecord(moods: [
            MoodEntry(date: date(7, 1), mood: .great, stress: 55),
            MoodEntry(date: date(7, 2), mood: .good, stress: 50),
            MoodEntry(date: date(7, 3), mood: .low, stress: 52),
            MoodEntry(date: date(7, 4), mood: .rough, stress: 58),
            MoodEntry(date: date(7, 5), mood: .okay, stress: 40),
        ])
        XCTAssertEqual(record.moodStressInsight(since: date(1, 0)).tracksFeeling, false)
    }
}
