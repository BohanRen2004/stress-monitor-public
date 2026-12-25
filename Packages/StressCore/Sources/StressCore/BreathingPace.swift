import Foundation

/// Where a paced breath is at any moment. Everything the breathing exercise
/// shows is worked out from the time since the start, never counted along, so
/// it is still right after the screen was dimmed or the app was paused.
public struct BreathingPace: Equatable, Sendable {
    public enum Phase: Equatable, Sendable { case inhale, exhale }

    public struct Turn: Equatable, Sendable {
        /// Seconds since the start.
        public let time: TimeInterval
        /// The phase that begins there.
        public let phase: Phase
    }

    public let inhale: TimeInterval
    public let exhale: TimeInterval
    public let duration: TimeInterval

    public init(inhale: TimeInterval = 4, exhale: TimeInterval = 6, duration: TimeInterval) {
        self.inhale = inhale
        self.exhale = exhale
        self.duration = duration
    }

    public func phase(at elapsed: TimeInterval) -> Phase {
        position(at: elapsed) < inhale ? .inhale : .exhale
    }

    /// How full the lungs are, 0 to 1, slow at both ends like a real breath.
    public func fullness(at elapsed: TimeInterval) -> Double {
        let position = position(at: elapsed)
        let share = position < inhale ? position / inhale : 1 - (position - inhale) / exhale
        return (1 - cos(share * .pi)) / 2
    }

    public func secondsLeft(at elapsed: TimeInterval) -> TimeInterval {
        min(duration, max(0, duration - elapsed))
    }

    /// The next change of direction at or after `elapsed`, nil once none is
    /// left before the end.
    public func nextTurn(from elapsed: TimeInterval) -> Turn? {
        let cycle = inhale + exhale
        let start = (max(0, elapsed) / cycle).rounded(.down) * cycle
        let turns = [
            Turn(time: start, phase: .inhale),
            Turn(time: start + inhale, phase: .exhale),
            Turn(time: start + cycle, phase: .inhale),
        ]
        return turns.first { $0.time >= elapsed && $0.time < duration }
    }

    private func position(at elapsed: TimeInterval) -> TimeInterval {
        max(0, elapsed).truncatingRemainder(dividingBy: inhale + exhale)
    }
}
