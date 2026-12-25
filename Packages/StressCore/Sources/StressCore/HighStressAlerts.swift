import Foundation

/// When to tap someone on the shoulder because their stress is high. Used by
/// the Watch and the iPhone, so both follow the same rhythm: once when stress
/// becomes high, about every 30 minutes while it stays high, and no more than
/// 3 times in a row. After the third it stays quiet until stress has eased or
/// 2 hours have passed, so a long tense day does not turn into nagging.
///
/// This only decides; the caller saves the value and posts the alert.
public struct HighStressAlerts: Codable, Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// Stress has just become high.
        case first
        /// Still high about half an hour after the previous alert.
        case still
        /// Still high, and the last alert before going quiet.
        case last
    }

    /// Shown to people as "about every 30 minutes". Five minutes shorter
    /// because the Watch wakes the app about every 15 minutes, not exactly:
    /// a wake 29 minutes after an alert must not have to wait for the next one.
    public static let gap: TimeInterval = 25 * 60
    public static let maximumInARow = 3
    /// This long after the latest alert, stress that is still high counts as new.
    public static let restartAfter: TimeInterval = 2 * 3600
    /// An older reading says too little about now to interrupt anyone.
    public static let readingMaxAge: TimeInterval = 3600
    /// Eased means clearly below the high band (70), so a score that hovers
    /// around its edge does not start over again and again.
    public static let easedBelow = 60
    /// A reading is backed up by the one before it when that is this recent.
    static let neighborWindow: TimeInterval = 20 * 60

    public private(set) var lastAlertAt: Date?
    /// Time of the reading the latest alert was about.
    public private(set) var lastReading: Date?
    public private(set) var alertsInARow = 0

    public init() {}

    /// The alert due now, if any, and remembers it as sent.
    /// - Parameter scores: Scores of recent waking readings, oldest first.
    public mutating func next(scores: [StressScore], now: Date) -> Kind? {
        if let lastAlertAt, now.timeIntervalSince(lastAlertAt) >= Self.restartAfter || hasEased(scores) {
            alertsInARow = 0
        }
        guard let newest = scores.last, newest.date > (lastReading ?? .distantPast),
              now.timeIntervalSince(newest.date) <= Self.readingMaxAge,
              Self.isBackedUp(scores.count - 1, in: scores, by: { $0.level == .high }),
              now.timeIntervalSince(lastAlertAt ?? .distantPast) >= Self.gap,
              alertsInARow < Self.maximumInARow
        else { return nil }

        alertsInARow += 1
        lastAlertAt = now
        lastReading = newest.date
        switch alertsInARow {
        case 1: return .first
        case Self.maximumInARow: return .last
        default: return .still
        }
    }

    /// True when stress was clearly lower at some point since the latest alert.
    private func hasEased(_ scores: [StressScore]) -> Bool {
        scores.indices.contains { index in
            scores[index].date > (lastReading ?? .distantPast)
                && Self.isBackedUp(index, in: scores) { $0.value < Self.easedBelow }
        }
    }

    /// True when the reading passes `test`, and so does the one before it if
    /// that is recent: one noisy reading among many decides nothing. Older
    /// watches measure only every few hours, and there one has to be enough.
    private static func isBackedUp(_ index: Int, in scores: [StressScore], by test: (StressScore) -> Bool) -> Bool {
        guard test(scores[index]) else { return false }
        guard index > 0 else { return true }
        let previous = scores[index - 1]
        return scores[index].date.timeIntervalSince(previous.date) > neighborWindow || test(previous)
    }
}
