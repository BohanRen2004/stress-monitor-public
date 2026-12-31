import Foundation

/// A minute of heart rate measured on request, next to your usual heart rate
/// while sitting still.
public enum HeartCheck: String, Sendable {
    case slower, usual, faster, muchFaster
    /// Nothing to compare with yet.
    case unknown

    /// The first seconds still carry the movement of raising the wrist.
    public static let settling: TimeInterval = 20

    /// The average after settling down, nil without any reading by then.
    public static func average(_ samples: [HeartRateSample], startedAt start: Date) -> Double? {
        let settled = samples.filter { $0.bpm > 0 && $0.date.timeIntervalSince(start) >= settling }.map(\.bpm)
        return settled.isEmpty ? nil : settled.reduce(0, +) / Double(settled.count)
    }

    public init(bpm: Double, baseline: Baseline?) {
        guard let usual = baseline?.readingHRMedian, let spread = baseline?.readingHRSpread, spread > 0 else {
            self = .unknown
            return
        }
        switch (bpm - usual) / spread {
        case ..<(-1.5): self = .slower
        case ..<1.5: self = .usual
        case ..<3: self = .faster
        default: self = .muchFaster
        }
    }
}
