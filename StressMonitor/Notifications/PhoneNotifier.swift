import Foundation
import HealthKit
import Observation
import StressCore
import UserNotifications
import WidgetKit

/// Local notifications on iPhone, like StressWatch's: a note for each new
/// reading, an hourly summary, a summary after waking up, big changes in
/// stress and a review of the day. Everything is computed on the phone; there
/// is no server and no push service.
///
/// HealthKit wakes the app when the Watch's new HRV readings reach the phone.
/// iOS decides how often it really does, so notifications can be late. What is
/// due is decided by `NotificationPlanner` in StressCore; this class fetches
/// the Health data, writes the text and posts.
@MainActor
@Observable
final class PhoneNotifier {
    static let shared = PhoneNotifier()

    /// Also read by the diagnostics mode, which must not switch off the
    /// background delivery that notifications rely on.
    static let enabledKey = "phoneNotifications.enabled"

    enum Kind: String, CaseIterable, Identifiable {
        case readings, hourly, sleep, changes, dailyReview

        var id: String { rawValue }
        var storageKey: String { "phoneNotifications.\(rawValue)" }

        var title: String {
            switch self {
            case .readings: tr("Each new reading")
            case .hourly: tr("Hourly summary")
            case .sleep: tr("Sleep summary after waking")
            case .changes: tr("Stress getting high or easing")
            case .dailyReview: tr("Daily review before bed")
            }
        }
    }

    private(set) var isEnabled: Bool
    /// Turned on in the app but not allowed in iOS Settings.
    private(set) var isBlocked = false

    private let defaults = UserDefaults.standard
    private let health = HealthKitService.shared
    private let ledgerKey = "phoneNotifications.ledger"
    private let baselineKey = "phoneNotifications.baseline"
    private var evaluating: Task<Void, Never>?
    /// A Watch that measures every 5 minutes could wake the app each time.
    /// Looking this often is enough for alerts 30 minutes apart.
    private static let backgroundInterval: TimeInterval = 10 * 60
    private var lastBackgroundRun = Date.distantPast

    private init() {
        isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
    }

    static func preferences(_ defaults: UserDefaults = .standard) -> NotificationPreferences {
        func value(_ kind: Kind) -> Bool { defaults.object(forKey: kind.storageKey) as? Bool ?? true }
        return NotificationPreferences(
            readings: value(.readings),
            hourly: value(.hourly),
            sleep: value(.sleep),
            changes: value(.changes),
            dailyReview: value(.dailyReview),
            watchSendsHighStress: WatchSync.shared.watchSendsHighStress
        )
    }

    // MARK: - Switching on and off

    func setEnabled(_ enabled: Bool) async {
        guard enabled else {
            isEnabled = false
            isBlocked = false
            defaults.set(false, forKey: Self.enabledKey)
            // The widgets still want new readings, only less often.
            health.requestHRVBackgroundDelivery(.hourly)
            return
        }
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        isEnabled = granted
        isBlocked = !granted
        defaults.set(granted, forKey: Self.enabledKey)
        guard granted else { return }
        // Nothing that happened before switching on is announced: no earlier
        // reading or hour, no sleep that already ended, no review already due.
        // Switching off and on again starts afresh the same way.
        saveLedger(NotificationLedger.startingAt(.now))
        startObserving()
    }

    /// Listens for new readings, for notifications and the widgets. Called at
    /// launch, including when HealthKit launches the app in the background:
    /// HealthKit only delivers to an observer query that exists.
    func startObserving() {
        guard health.isAvailable, !DemoLaunch.isEnabled else { return }
        health.observeHRV {
            await PhoneNotifier.shared.evaluateInBackground()
        }
        // Hourly is enough for the widgets, but would make alerts 30 minutes
        // apart impossible.
        health.requestHRVBackgroundDelivery(isEnabled ? .immediate : .hourly)
    }

    private func evaluateInBackground() async {
        let now = Date.now
        guard now.timeIntervalSince(lastBackgroundRun) >= Self.backgroundInterval else { return }
        lastBackgroundRun = now
        await evaluate()
        await updateWidgets(now: now)
    }

    /// Gives the widgets the newest reading while the app is closed. Does
    /// nothing for someone who has not put one on a screen.
    private func updateWidgets(now: Date) async {
        let hasWidgets = await withCheckedContinuation { continuation in
            WidgetCenter.shared.getCurrentConfigurations { result in
                continuation.resume(returning: (try? result.get())?.isEmpty == false)
            }
        }
        guard hasWidgets, !(await health.needsAuthorizationRequest()) else { return }
        do {
            guard let baseline = try await currentBaseline(now: now) else { return }
            let calendar = Calendar.current
            // Reaches back past the sleep before today's waking.
            let start = now.addingTimeInterval(-36 * 3600)
            async let hrv = health.hrvSamples(from: start, to: now)
            async let restingHR = health.restingHRSamples(from: calendar.startOfDay(for: start), to: now)
            async let workouts = health.workouts(from: start, to: now)
            async let sleep = health.sleepSegments(from: start, to: now)
            SharedStore.publish(try await StressAnalysis.analyze(
                hrv: hrv, restingHR: restingHR, workouts: workouts, sleep: sleep, now: now,
                preferredBaseline: baseline, calendar: calendar
            ))
        } catch {
            // Health is locked with the iPhone; the next delivery tries again.
        }
    }

    /// Checks again whether iOS still allows notifications, e.g. after the
    /// person changed it in iOS Settings.
    func refreshAuthorization() async {
        guard isEnabled else { return }
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        isBlocked = !(status == .authorized || status == .provisional)
    }

    // MARK: - Baseline

    /// The stress screen saves its 30-day baseline here whenever it loads, so
    /// a background wake does not have to read 30 days of Health data.
    nonisolated static func saveBaseline(_ transfer: BaselineTransfer) {
        UserDefaults.standard.set(try? JSONEncoder().encode(transfer), forKey: "phoneNotifications.baseline")
    }

    private func loadBaseline(now: Date) -> Baseline? {
        guard let data = defaults.data(forKey: baselineKey),
              let transfer = try? JSONDecoder().decode(BaselineTransfer.self, from: data),
              transfer.isCurrentAlgorithm, transfer.isFresh(at: now, maxAge: 2 * 24 * 3600),
              transfer.baseline.isUsable
        else { return nil }
        return transfer.baseline
    }

    private func currentBaseline(now: Date) async throws -> Baseline? {
        if let saved = loadBaseline(now: now) { return saved }
        return try await buildBaseline(now: now)
    }

    private func buildBaseline(now: Date) async throws -> Baseline? {
        let calendar = Calendar.current
        let config = BaselineConfig()
        let start = calendar.date(byAdding: .day, value: -config.windowDays, to: calendar.startOfDay(for: now))!
        async let hrv = health.hrvSamples(from: start, to: now)
        async let restingHR = health.restingHRSamples(from: start, to: now)
        async let workouts = health.workouts(from: start, to: now)
        async let sleep = health.sleepSegments(from: start, to: now)
        let analysis = try await StressAnalysis.analyze(
            hrv: hrv, restingHR: restingHR, workouts: workouts, sleep: sleep,
            now: now, baselineConfig: config, calendar: calendar
        )
        if let baseline = analysis.baseline {
            Self.saveBaseline(BaselineTransfer(baseline: baseline, computedAt: now))
        }
        return analysis.baseline
    }

    // MARK: - Deciding and posting

    /// Looks at the newest Health data and posts whatever is due. Several
    /// callers at once share one run.
    func evaluate() async {
        guard isEnabled, !DemoLaunch.isEnabled else { return }
        if let evaluating { return await evaluating.value }
        let task = Task { await performEvaluate(now: .now) }
        evaluating = task
        await task.value
        evaluating = nil
    }

    private func performEvaluate(now: Date) async {
        let preferences = Self.preferences(defaults)
        guard preferences.anyEnabled, health.isAvailable else { return }
        await refreshAuthorization()
        guard !isBlocked else { return }
        // The permission sheet cannot appear from the background.
        guard !(await health.needsAuthorizationRequest()) else { return }

        do {
            // Still learning what is normal: nothing to compare with yet.
            guard let baseline = try await currentBaseline(now: now) else { return }

            let calendar = Calendar.current
            let recentStart = now.addingTimeInterval(-36 * 3600)
            let sleepStart = calendar.date(byAdding: .day, value: -15, to: now)!
            async let hrv = health.hrvSamples(from: recentStart, to: now)
            async let restingHR = health.restingHRSamples(from: calendar.startOfDay(for: now), to: now)
            async let workouts = health.workouts(from: recentStart, to: now)
            async let sleep = health.sleepSegments(from: sleepStart, to: now)
            let input = try await NotificationPlanner.Input(
                hrv: hrv, restingHR: restingHR, workouts: workouts, sleep: sleep, baseline: baseline
            )

            var ledger = loadLedger()
            let plan = NotificationPlanner.plan(input, preferences: preferences, ledger: &ledger, now: now, calendar: calendar)
            saveLedger(ledger)
            for item in plan {
                await post(item, baseline: baseline, now: now)
            }
        } catch {
            // Usually Health is locked because the phone is locked; the next
            // delivery or opening the app tries again.
        }
    }

    private func post(_ item: PlannedNotification, baseline: Baseline, now: Date) async {
        let content: UNMutableNotificationContent
        switch item {
        case .reading(let score):
            content = NotificationText.reading(score)
        case let .hourly(hourStart, averageStress, _):
            content = NotificationText.hourly(start: hourStart, averageStress: averageStress)
        case let .highStress(kind, _):
            content = NotificationText.highStress(kind)
        case let .eased(from, to, score):
            content = NotificationText.eased(from: from, to: to, score: score)
        case .sleep(let sleep):
            content = NotificationText.sleep(sleep)
        case let .dailyReview(wake, averageStress, sleep):
            let steps = try? await health.total(.stepCount, unit: .count(), from: wake, to: now)
            let exercise = try? await health.total(.appleExerciseTime, unit: .minute(), from: wake, to: now)
            content = NotificationText.review(averageStress: averageStress, sleep: sleep, steps: steps, exerciseMinutes: exercise)
        }
        let request = UNNotificationRequest(identifier: "\(content.threadIdentifier)-\(Int(now.timeIntervalSince1970))",
                                            content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }

    private func loadLedger() -> NotificationLedger {
        defaults.data(forKey: ledgerKey).flatMap { try? JSONDecoder().decode(NotificationLedger.self, from: $0) } ?? NotificationLedger()
    }

    private func saveLedger(_ ledger: NotificationLedger) {
        defaults.set(try? JSONEncoder().encode(ledger), forKey: ledgerKey)
    }
}

/// The words of each notification. Friendly, short, and never a diagnosis.
enum NotificationText {
    private static func time(_ date: Date) -> String {
        date.formatted(.dateTime.hour().minute().locale(L10n.locale))
    }

    static func duration(_ interval: TimeInterval) -> String {
        let minutes = Int((interval / 60).rounded())
        return tr("%@h %@m", "\(minutes / 60)", "\(minutes % 60)")
    }

    private static func make(title: String, body: String, thread: String, level: UNNotificationInterruptionLevel) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.threadIdentifier = thread
        // No sound: most of these are for glancing at, as on StressWatch.
        content.interruptionLevel = level
        return content
    }

    static func reading(_ score: StressScore) -> UNMutableNotificationContent {
        let title = tr("HRV %@ ms · %@ · %@", "\(Int(score.hrvMs.rounded()))", score.level.headline, time(score.date))
        let body: String
        switch score.level {
        case .low where score.hrvChangeFromBaseline >= 0.1:
            body = tr("Your HRV is above your usual level and stress looks low. Hope you feel as relaxed as it suggests, enjoy the moment!")
        case .low:
            body = tr("Your HRV is in your usual range and stress looks steady. Just keep going at your own pace.")
        case .moderate:
            body = tr("Your HRV is a little below your usual level. If you can, take a short break or a few slow breaths.")
        case .high:
            body = tr("Your HRV is well below your usual level, so your body may be under some load. A minute of slow breathing may help you settle.")
        }
        return make(title: title, body: body, thread: "reading", level: .passive)
    }

    static func hourly(start: Date, averageStress: Int) -> UNMutableNotificationContent {
        let level = StressLevel(score: averageStress)
        let end = start.addingTimeInterval(59 * 60)
        let title = tr("%@ · %@–%@", level.headline, time(start), time(end))
        let body: String
        switch level {
        case .low:
            body = tr("Your stress over the past 60 minutes was low. You're handling things well; remember to balance effort with rest.")
        case .moderate:
            body = tr("Your stress over the past 60 minutes was moderate, which is normal for a busy stretch. A short pause now and then helps.")
        case .high:
            body = tr("Your stress over the past 60 minutes was high. If you can, step away for a few minutes and breathe slowly.")
        }
        return make(title: title, body: body, thread: "hourly", level: .passive)
    }

    static func highStress(_ kind: HighStressAlerts.Kind) -> UNMutableNotificationContent {
        let content = make(title: HighStressText.title(kind), body: HighStressText.body(kind), thread: "change", level: .active)
        // The one kind that asks for something right now, so it may be heard.
        content.sound = .default
        return content
    }

    static func eased(from: StressLevel, to: StressLevel, score: StressScore) -> UNMutableNotificationContent {
        return make(
            title: tr("Stress has eased · %@", time(score.date)),
            body: tr("Your HRV has clearly picked up: from \"%@\" to \"%@\". A reassuring change, enjoy it!", from.headline, to.headline),
            thread: "change", level: .active
        )
    }

    static func sleep(_ sleep: SleepNote) -> UNMutableNotificationContent {
        let percent = "\(Int((sleep.performance * 100).rounded()))"
        let title: String
        let tip: String
        switch sleep.performance {
        case 0.85...:
            title = tr("🌙 You slept well")
            tip = tr("Make the most of the day.")
        case 0.7..<0.85:
            title = tr("🌙 Your sleep was fairly steady")
            tip = tr("Keep a regular schedule and get some activity during the day.")
        default:
            title = tr("🌙 Your sleep was on the short side")
            tip = tr("Take it a little easier today and try to get to bed on time.")
        }
        let body = tr("You slept %@, %@%% of what you usually need. %@", duration(sleep.asleep), percent, tip)
        return make(title: title, body: body, thread: "sleep", level: .active)
    }

    static func review(averageStress: Int?, sleep: SleepNote?, steps: Double?, exerciseMinutes: Double?) -> UNMutableNotificationContent {
        var title = tr("Today's review")
        var lines: [String] = []
        if let averageStress {
            let level = StressLevel(score: averageStress)
            let label: String
            switch averageStress {
            case ..<30: label = tr("a relaxed day")
            case ..<45: label = tr("a steady day")
            case ..<60: label = tr("a busy day")
            default: label = tr("a demanding day")
            }
            title = tr("Today's review: %@", label)
            let emoji: String
            switch level {
            case .low: emoji = "😌"
            case .moderate: emoji = "🙂"
            case .high: emoji = "😮‍💨"
            }
            lines.append(emoji + " " + tr("Overall · %@", level.headline))
        }
        if let sleep {
            lines.append("😴 " + tr("Slept %@", duration(sleep.asleep)))
        }
        if let steps, steps > 0 {
            lines.append("👣 " + tr("Walked %@ steps", Int(steps.rounded()).formatted(.number.locale(L10n.locale))))
        }
        if let exerciseMinutes, exerciseMinutes >= 1 {
            lines.append("🏃 " + tr("Exercised for %@ min", "\(Int(exerciseMinutes.rounded()))"))
        }
        if lines.isEmpty {
            lines.append(tr("Not much data today. Wear your Apple Watch to see more tomorrow."))
        }
        return make(title: title, body: lines.joined(separator: "\n"), thread: "review", level: .active)
    }
}
