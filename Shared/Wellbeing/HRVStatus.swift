import Foundation
import StressCore

/// What there is to say about HRV right now, in the same words on iPhone and
/// Watch.
struct HRVStatus {
    enum State: Equatable {
        case fresh(HRVStanding.Side)
        /// Measured today, but over 4 hours ago.
        case stale
        /// Nothing measured awake today.
        case missing
        /// Too few days to know what is usual.
        case learning(daysLeft: Int)
    }

    let state: State
    let milliseconds: Int?
    let usualRange: ClosedRange<Int>?
    let date: Date?
    private let now: Date

    init(score: StressScore?, baseline: Baseline?, daysLeft: Int?, now: Date) {
        self.now = now
        usualRange = baseline.map(HRVStanding.usualRange)
        let freshness = ReadingFreshness(readingDate: score?.date, now: now)
        if let score, let baseline, freshness != .none {
            let standing = HRVStanding(hrvMs: score.hrvMs, baseline: baseline)
            milliseconds = standing.milliseconds
            date = score.date
            state = freshness == .fresh ? .fresh(standing.side) : .stale
        } else {
            milliseconds = nil
            date = nil
            state = daysLeft.map { .learning(daysLeft: max($0, 1)) } ?? .missing
        }
    }

    /// The few words after the number in a row.
    var short: String {
        switch state {
        case .fresh(.lower): tr("lower than usual")
        case .fresh(.usual): tr("as usual")
        case .fresh(.higher): tr("higher than usual")
        case .stale: date.map { timeAgo($0, now: now) } ?? ""
        case .missing: tr("No reading yet today")
        case .learning(let days): tr("Days left: %@", "\(days)")
        }
    }

    var headline: String {
        switch state {
        case .fresh(.lower): tr("HRV is lower than usual")
        case .fresh(.usual): tr("HRV is as usual")
        case .fresh(.higher): tr("HRV is higher than usual")
        case .stale: tr("No new HRV reading for a while")
        case .missing: tr("No HRV yet today")
        case .learning: tr("Still learning your HRV")
        }
    }

    var advice: String {
        switch state {
        case .fresh(.lower): tr("Your latest reading is low. Take a break, then check again.")
        case .fresh(.usual): tr("Nothing you need to do.")
        case .fresh(.higher): tr("Your body is calmer than usual.")
        case .stale, .missing: tr("Wear your watch and sit still for a while. It takes readings on its own.")
        case .learning(let days): tr("Keep wearing your watch and I’ll learn what’s usual for you. Days left: %@.", "\(days)")
        }
    }

    var measured: String? { date.map { timeAgo($0, now: now) } }

    var isFresh: Bool { if case .fresh = state { true } else { false } }
    var isLow: Bool { state == .fresh(.lower) }

    /// Blue like recovery, so it is not mistaken for the stress colours; grey
    /// when there is nothing current to show.
    var mood: BuddyMood { isFresh ? .rested : .unsure }
    var face: BuddyMood? { isLow ? .sad : nil }
}
