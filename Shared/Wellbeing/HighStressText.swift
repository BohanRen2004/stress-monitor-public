import StressCore

/// The words of a high-stress alert, the same on iPhone and Apple Watch.
enum HighStressText {
    static func title(_ kind: HighStressAlerts.Kind) -> String {
        kind == .first ? tr("You are tense") : tr("Still tense")
    }

    static func body(_ kind: HighStressAlerts.Kind) -> String {
        switch kind {
        case .first: tr("Your body is tenser than usual. Breathe slowly with me for a minute?")
        case .still: tr("You have not eased yet. Stand up, drink some water, or take a few slow breaths.")
        case .last: tr("Take a proper break if you can. I will be quiet for a while now.")
        }
    }
}
