import Foundation
import XCTest
@testable import StressCore

final class HRVStandingTests: XCTestCase {
    private let baseline = Baseline(
        lnHRVMedian: log(50), lnHRVSpread: 0.14, restingHRMedian: nil, restingHRSpread: nil,
        daysOfData: 20, isCalibrated: true
    )

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    func testUsualRangeIsOneSpreadEitherSide() {
        // 50 / e^0.14 = 43.5 and 50 * e^0.14 = 57.5
        XCTAssertEqual(HRVStanding.usualRange(baseline), 43...58)
    }

    func testSideFollowsTheNumbersShown() {
        XCTAssertEqual(HRVStanding(hrvMs: 35, baseline: baseline).side, .lower)
        XCTAssertEqual(HRVStanding(hrvMs: 50, baseline: baseline).side, .usual)
        XCTAssertEqual(HRVStanding(hrvMs: 70, baseline: baseline).side, .higher)
        // Shown as 43 and 58, the ends of the range: still usual.
        XCTAssertEqual(HRVStanding(hrvMs: 42.6, baseline: baseline).side, .usual)
        XCTAssertEqual(HRVStanding(hrvMs: 58.4, baseline: baseline).side, .usual)
        XCTAssertEqual(HRVStanding(hrvMs: 42.4, baseline: baseline).side, .lower)
    }

    func testDaysBeforeTodayKeepEmptyDays() {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let start = calendar.startOfDay(for: now)
        func at(_ day: Int, _ hour: Double) -> Date {
            calendar.date(byAdding: .day, value: day, to: start)!.addingTimeInterval(hour * 3600)
        }
        let awake = [
            HRVSample(date: at(0, 1), sdnnMs: 99), // today: not part of the days before
            HRVSample(date: at(-1, 9), sdnnMs: 40),
            HRVSample(date: at(-1, 12), sdnnMs: 60),
            HRVSample(date: at(-3, 12), sdnnMs: 45),
            HRVSample(date: at(-4, 12), sdnnMs: 99), // too old
        ]
        let days = HRVDay.before(now, count: 3, awake: awake, calendar: calendar)
        XCTAssertEqual(days.map(\.day), [at(-3, 0), at(-2, 0), at(-1, 0)])
        XCTAssertEqual(days.map(\.averageMs), [45, nil, 50])
    }
}
