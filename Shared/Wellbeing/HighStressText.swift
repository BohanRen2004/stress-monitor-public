import StressCore

/// The words of a high-stress alert, the same on iPhone and Apple Watch.
enum HighStressText {
    static func title(_ kind: HighStressAlerts.Kind) -> String {
        kind == .first ? tr("You’re stressed") : tr("You’re still stressed")
    }

    static func body(_ kind: HighStressAlerts.Kind) -> String {
        switch kind {
        case .first: tr("Your body is more stressed than usual. Want to take a minute to breathe with me?")
        case .still: tr("It hasn’t let up yet. Stand up, drink some water, or take a few slow breaths.")
        case .last: tr("Take a real break if you can. I’ll leave you alone for a while.")
        }
    }
}
