import Foundation
import Observation
import StressCore
import UserNotifications

/// Optional nudge on the wrist when a new reading lands in the high band, as
/// StressWatch does. Off until the wearer turns it on. At most one alert every
/// 2 hours, only for a reading from the last hour, and never for a reading
/// taken asleep (those are not scored at all).
@MainActor
@Observable
final class StressAlerts {
    static let shared = StressAlerts()

    private(set) var isEnabled: Bool
    /// The wearer turned alerts on but notifications are not allowed for the app.
    private(set) var isBlocked = false

    private let defaults = UserDefaults.standard
    private let enabledKey = "stressAlerts.enabled"
    private let lastAlertKey = "stressAlerts.lastAlert"
    private let lastReadingKey = "stressAlerts.lastReading"

    static let minimumGap: TimeInterval = 2 * 3600
    static let maximumReadingAge: TimeInterval = 3600

    private init() {
        isEnabled = defaults.bool(forKey: enabledKey)
    }

    func setEnabled(_ enabled: Bool) async {
        guard enabled else {
            isEnabled = false
            isBlocked = false
            defaults.set(false, forKey: enabledKey)
            return
        }
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        isEnabled = granted
        isBlocked = !granted
        defaults.set(granted, forKey: enabledKey)
    }

    /// Called whenever the Watch app has a new analysis, in the foreground or background.
    func consider(_ score: StressScore?, now: Date = .now) {
        guard isEnabled, let score, score.level == .high,
              now.timeIntervalSince(score.date) <= Self.maximumReadingAge else { return }
        let lastReading = defaults.object(forKey: lastReadingKey) as? Date ?? .distantPast
        let lastAlert = defaults.object(forKey: lastAlertKey) as? Date ?? .distantPast
        guard score.date > lastReading, now.timeIntervalSince(lastAlert) >= Self.minimumGap else { return }

        defaults.set(score.date, forKey: lastReadingKey)
        defaults.set(now, forKey: lastAlertKey)

        let content = UNMutableNotificationContent()
        content.title = tr("Stress is high (%@)", "\(score.value)")
        content.body = tr("Your latest reading is high compared with your usual level. A minute of slow breathing may help you settle.")
        content.sound = .default
        let request = UNNotificationRequest(identifier: "stress-high", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
