import XCTest
@testable import StressCore

final class BreathingPaceTests: XCTestCase {
    private let pace = BreathingPace(duration: 60)

    func testPhaseFollowsTheClock() {
        for cycle in 0..<6 {
            let start = Double(cycle) * 10
            XCTAssertEqual(pace.phase(at: start), .inhale)
            XCTAssertEqual(pace.phase(at: start + 3.9), .inhale)
            XCTAssertEqual(pace.phase(at: start + 4), .exhale)
            XCTAssertEqual(pace.phase(at: start + 9.9), .exhale)
        }
    }

    /// The bug from a real Watch: with the screen dimmed only the clock went
    /// on, and "breathe out" stayed. Looking again at any time must be right.
    func testLookingAgainAfterAPauseIsRight() {
        XCTAssertEqual(pace.phase(at: 5), .exhale)
        XCTAssertEqual(pace.phase(at: 51), .inhale)
        XCTAssertEqual(pace.secondsLeft(at: 51), 9)
    }

    func testFullnessGrowsThenShrinks() {
        XCTAssertEqual(pace.fullness(at: 0), 0, accuracy: 1e-9)
        XCTAssertEqual(pace.fullness(at: 2), 0.5, accuracy: 1e-9)
        XCTAssertEqual(pace.fullness(at: 4), 1, accuracy: 1e-9)
        XCTAssertEqual(pace.fullness(at: 7), 0.5, accuracy: 1e-9)
        XCTAssertEqual(pace.fullness(at: 10), 0, accuracy: 1e-9)
    }

    func testTurnsComeInOrderAndStopAtTheEnd() {
        XCTAssertEqual(pace.nextTurn(from: 0), .init(time: 0, phase: .inhale))
        XCTAssertEqual(pace.nextTurn(from: 0.1), .init(time: 4, phase: .exhale))
        XCTAssertEqual(pace.nextTurn(from: 4.1), .init(time: 10, phase: .inhale))
        XCTAssertEqual(pace.nextTurn(from: 51), .init(time: 54, phase: .exhale))
        XCTAssertNil(pace.nextTurn(from: 54.1))
        XCTAssertNil(pace.nextTurn(from: 200))
    }

    func testTimeLeftStaysInRange() {
        XCTAssertEqual(pace.secondsLeft(at: -1), 60)
        XCTAssertEqual(pace.secondsLeft(at: 70), 0)
    }
}
