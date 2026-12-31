import StressCore
import SwiftUI

/// How recovery and today's plan are said, the same on iPhone, Watch and in
/// the morning notification.
extension RecoveryZone {
    var headline: String {
        switch self {
        case .green: tr("Well rested")
        case .yellow: tr("Partly rested")
        case .red: tr("Still recovering")
        }
    }

    /// Another face on the blue character; nil is its own smile.
    var face: BuddyMood? {
        switch self {
        case .green: nil
        case .yellow: .uneasy
        case .red: .sad
        }
    }
}

extension DayPlan {
    /// How hard to go today, or that it is done.
    var headline: String {
        switch status {
        case .more: level == .push ? tr("You can push today") : tr("Keep it steady today")
        case .rest: tr("Take it easy today")
        case .enough: tr("You’ve done enough today")
        case .tooMuch: tr("You’ve done plenty today")
        case .late: tr("That’s it for today")
        }
    }

    /// What to do about it, in minutes or in one plain sentence.
    var nextStep: String {
        switch status {
        case .more:
            tr("Walk briskly for about %@ min, or jog for about %@ min", "\(briskWalkMinutes ?? 0)", "\(jogMinutes ?? 0)")
        case .rest: tr("Your body is still catching up. A stroll or some stretching is plenty.")
        case .enough: tr("A good match for how rested you are")
        case .tooMuch: tr("Time to let your body rest")
        case .late: tr("Rest up tonight and move tomorrow")
        }
    }

    /// Why not more, for someone who is well rested and still told to hold back.
    var reservation: String? {
        isHeldBackBySleep && status == .more ? tr("You’re short on sleep this week, so don’t overdo it") : nil
    }

    /// The load so far in a word or two.
    var soFar: String {
        switch status {
        case .tooMuch: tr("more than enough")
        case .enough: tr("just right")
        case .rest: load > target.upperBound / 2 ? tr("getting there, slow down") : tr("still fine")
        case .more, .late: load < target.lowerBound / 2 ? tr("not much yet") : tr("a little short")
        }
    }
}

func sleepAnswer(_ performance: Double) -> String {
    switch performance {
    case 0.9...: tr("Slept enough")
    case 0.75..<0.9: tr("Slept a bit too little")
    default: tr("Slept too little")
    }
}

/// Why there is no recovery: still learning, or only last night is missing.
func missingNight(_ report: DailyReport?) -> String {
    report?.knowsYourNights == true
        ? tr("I didn’t see you sleep last night. Wear your watch to bed tonight.")
        : tr("Wear your watch to bed for a week and I’ll tell you.")
}
