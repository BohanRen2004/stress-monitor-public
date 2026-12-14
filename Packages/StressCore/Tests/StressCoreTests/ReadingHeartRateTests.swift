import Foundation
import XCTest
@testable import StressCore

final class ReadingHeartRateTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private let today = Date(timeIntervalSince1970: 1_790_000_000)

    func testAttachesAverageHeartRateAroundTheReading() {
        let reading = HRVSample(date: today, sdnnMs: 50)
        let far = HRVSample(date: today.addingTimeInterval(3600), sdnnMs: 50)
        let heartRate = [
            HeartRateSample(date: today.addingTimeInterval(-90), bpm: 200), // too early
            HeartRateSample(date: today.addingTimeInterval(-30), bpm: 70),
            HeartRateSample(date: today.addingTimeInterval(60), bpm: 80),
            HeartRateSample(date: today.addingTimeInterval(300), bpm: 200), // too late
        ]
        let result = HRVSample.attachingHeartRate(to: [reading, far], from: heartRate.reversed())
        XCTAssertEqual(result[0].heartRate ?? 0, 75, accuracy: 0.001)
        XCTAssertNil(result[1].heartRate)
    }

    func testBaselineLearnsHeartRateOnlyWithEnoughReadings() {
        let start = calendar.startOfDay(for: today)
        func history(withHeartRate count: Int) -> [HRVSample] {
            (1...14).map { d in
                HRVSample(date: calendar.date(byAdding: .day, value: -d, to: start)!.addingTimeInterval(3 * 3600),
                          sdnnMs: 50, heartRate: d <= count ? 65 : nil)
            }
        }
        let few = BaselineBuilder.build(hrv: history(withHeartRate: 5), restingHR: [], endingBefore: start, calendar: calendar)!
        XCTAssertNil(few.readingHRMedian)

        let enough = BaselineBuilder.build(hrv: history(withHeartRate: 12), restingHR: [], endingBefore: start, calendar: calendar)!
        XCTAssertEqual(enough.readingHRMedian ?? 0, 65, accuracy: 0.001)
        XCTAssertEqual(enough.readingHRSpread ?? 0, 3, accuracy: 0.001) // floor
    }

    func testRaisedHeartRateDuringReadingRaisesTheScore() {
        let baseline = Baseline(lnHRVMedian: log(50), lnHRVSpread: 0.15, restingHRMedian: nil, restingHRSpread: nil,
                                readingHRMedian: 65, readingHRSpread: 4, daysOfData: 20, isCalibrated: true)
        let scorer = StressScorer()

        let calm = scorer.score(hrv: HRVSample(date: today, sdnnMs: 50, heartRate: 65), restingHR: nil, baseline: baseline)
        XCTAssertEqual(calm.value, 30)

        // HRV at baseline, heart rate 2 spreads high: 0.3 * 2 / (0.5 + 0.3) = 0.75 → 30 + 15
        let tense = scorer.score(hrv: HRVSample(date: today, sdnnMs: 50, heartRate: 73), restingHR: nil, baseline: baseline)
        XCTAssertEqual(tense.value, 45)
        XCTAssertEqual(tense.heartRateZ ?? 0, 2, accuracy: 0.001)

        // Without a heart rate the score falls back to HRV alone.
        let unknown = scorer.score(hrv: HRVSample(date: today, sdnnMs: 50), restingHR: nil, baseline: baseline)
        XCTAssertEqual(unknown.value, 30)
        XCTAssertNil(unknown.heartRateZ)
    }

    func testOldSavedBaselineStillDecodes() throws {
        let json = #"{"lnHRVMedian":3.9,"lnHRVSpread":0.2,"restingHRMedian":60,"restingHRSpread":3,"daysOfData":20,"isCalibrated":true}"#
        let baseline = try JSONDecoder().decode(Baseline.self, from: Data(json.utf8))
        XCTAssertNil(baseline.readingHRMedian)
        XCTAssertEqual(baseline.daysOfData, 20)
    }
}
