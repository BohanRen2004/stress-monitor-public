import Foundation
import Observation
import StressCore
import UserNotifications

/// Optional nudge on the wrist when stress is high, as StressWatch does. Off
/// until the wearer turns it on. `HighStressAlerts` in StressCore decides when:
/// about every 30 minutes while stress stays high, at most 3 times in a row.
/// Never during the wearer's usual sleep.
@MainActor
@Observable
final class StressAlerts {
    static let shared = StressAlerts()

    private(set) var isEnabled: Bool
    /// The wearer turned alerts on but notifications are not allowed for the app.
    private(set) var isBlocked = false

    private let defaults = UserDefaults.standard
    private let enabledKey = "stressAlerts.enabled"
    private let stateKey = "stressAlerts.state"

    private init() {
        isEnabled = defaults.bool(forKey: enabledKey)
    }

    func setEnabled(_ enabled: Bool) async {
        guard enabled else {
            isEnabled = false
            isBlocked = false
            defaults.set(false, forKey: enabledKey)
            PhoneSync.shared.sendAlertSetting(false)
            return
        }
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        isEnabled = granted
        isBlocked = !granted
        defaults.set(granted, forKey: enabledKey)
        PhoneSync.shared.sendAlertSetting(granted)
    }

    /// Called whenever the Watch app has a new analysis, in the foreground or
    /// background, with today's scores, oldest first.
    func consider(_ scores: [StressScore], now: Date) async {
        guard isEnabled else { return }
        var state = defaults.data(forKey: stateKey)
            .flatMap { try? JSONDecoder().decode(HighStressAlerts.self, from: $0) } ?? HighStressAlerts()
        let alert = state.next(scores: scores, now: now)
        // Not saved when asleep, so the alert is not used up.
        if alert != nil, await isLikelyAsleep(now: now) { return }
        defaults.set(try? JSONEncoder().encode(state), forKey: stateKey)
        guard let alert else { return }

        let content = UNMutableNotificationContent()
        content.title = HighStressText.title(alert)
        content.body = HighStressText.body(alert)
        content.sound = .default
        // The same identifier: a newer alert replaces the older one in the list.
        let request = UNNotificationRequest(identifier: "stress-high", content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }

    /// Sleep is recorded only after waking, so until then a reading taken
    /// asleep looks like a waking one.
    private func isLikelyAsleep(now: Date) async -> Bool {
        let start = now.addingTimeInterval(-15 * 24 * 3600)
        guard let segments = try? await HealthKitService.shared.sleepSegments(from: start, to: now) else { return false }
        let sessions = SleepAnalyzer.sleepSessions(segments)
        return SleepSchedule.learn(sessions: sessions, now: now)?.isLikelyAsleep(at: now, sessions: sessions) ?? false
    }
}
