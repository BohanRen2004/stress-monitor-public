import Foundation
import Observation
import StressCore
import WatchKit

@MainActor
@Observable
final class WatchModel {
    static let shared = WatchModel()

    enum Phase: Equatable {
        case idle
        case loading
        case unavailable
        case noData
        case collecting(days: Int, needed: Int)
        case noReadingToday
        case ready
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var analysis: StressAnalysis?
    private(set) var latestHeartRate: (date: Date, bpm: Double)?
    /// Every HRV reading today, asleep ones included, for the HRV trend card.
    private(set) var todayHRV: [HRVSample] = []
    /// The main sleep that ended today, for the sleep card.
    private(set) var lastNight: SleepNight?
    /// Recovery and how hard to go today, worked out on the Watch from last
    /// night's readings and what the iPhone sent about the weeks before.
    private(set) var report: DailyReport?
    /// Background refreshes leave the report out, so it has its own age.
    private var reportedAt: Date?
    private(set) var stepsToday: Double?
    private(set) var daylightMinutesToday: Double?
    /// When the Watch last finished reading Health data.
    private(set) var lastRefreshed: Date?
    private(set) var isRefreshing = false
    private(set) var usesPhoneBaseline = false
    private(set) var isDemo = false
    /// The fixed "now" of demo data, so ages read sensibly in screenshots.
    private(set) var demoClock: Date?

    private let health = HealthKitService.shared
    private let calendar = Calendar.current
    /// Automatic refreshes closer together than this are skipped to save
    /// battery; the refresh button and new HRV readings always run.
    private let minimumAutomaticInterval: TimeInterval = 5 * 60
    private var refreshing: Task<Void, Never>?
    private var refreshAgain = false
    /// The pass now running may show the permission sheet.
    private var refreshIsInteractive = false
    /// An on-screen caller joined a background pass; the next pass is interactive.
    private var pendingInteractive = false

    private init() {}

    func freshness(at now: Date = .now) -> ReadingFreshness {
        ReadingFreshness(readingDate: analysis?.current?.date, now: now, calendar: calendar)
    }

    /// HealthKit updates, background refreshes, a new phone baseline and the
    /// app opening can all ask at once. They share one refresh, and a forced
    /// request that arrives mid-refresh triggers exactly one more, so a new
    /// reading is never missed.
    ///
    /// - Parameters:
    ///   - interactive: The app is on screen, so the permission sheet may be
    ///     shown. Background callers pass `false`.
    ///   - force: Run even if the last refresh was less than 5 minutes ago.
    func refresh(interactive: Bool = true, force: Bool = false) async {
        if let refreshing {
            if force { refreshAgain = true }
            // A background refresh can't show the permission sheet; if the
            // app is on screen now, run once more so it can.
            if interactive && !refreshIsInteractive {
                refreshAgain = true
                pendingInteractive = true
            }
            return await refreshing.value
        }
        let lastDone = interactive ? reportedAt : lastRefreshed
        if !force, let lastDone, Date.now.timeIntervalSince(lastDone) < minimumAutomaticInterval {
            return
        }
        isRefreshing = true
        let task = Task {
            var interactive = interactive
            repeat {
                refreshAgain = false
                pendingInteractive = false
                refreshIsInteractive = interactive
                await performRefresh(interactive: interactive)
                interactive = pendingInteractive
            } while refreshAgain
            refreshIsInteractive = false
        }
        refreshing = task
        await task.value
        refreshing = nil
        isRefreshing = false
    }

    /// Starts listening for new HRV readings once Health access was granted.
    /// HealthKit wakes the app for them (at most hourly), so no polling is needed.
    func startObservingHealth() {
        health.observeHRV {
            await WatchModel.shared.refresh(interactive: false, force: true)
        }
    }

    private func performRefresh(interactive: Bool) async {
        guard health.isAvailable else {
            phase = .unavailable
            return
        }
        // The permission sheet cannot appear from the background; wait for
        // the user to open the app.
        if !interactive, await health.needsAuthorizationRequest() { return }

        if phase == .idle { phase = .loading }

        do {
            // Steps and daylight are asked for only on screen, where the
            // permission sheet can appear; the background never waits on them.
            try await health.requestAuthorization(additional: interactive ? health.activityReadTypes : [])
            startObservingHealth()

            let now = Date.now
            let startOfToday = calendar.startOfDay(for: now)
            let historyStart = calendar.date(byAdding: .day, value: -BaselineConfig().windowDays, to: startOfToday)!

            // The Watch keeps only recent Health data, so prefer the 30-day
            // baseline the iPhone sends; then only today's readings are needed.
            // One left over from an older version of the app is on another
            // scale and is not used.
            let phoneBaseline = SharedStore.baselineTransfer.flatMap {
                $0.isFresh(at: now) && $0.isCurrentAlgorithm && $0.baseline.isUsable ? $0.baseline : nil
            }
            // After midnight today can go on from yesterday's waking.
            let readingsStart = min(startOfToday, now.addingTimeInterval(-DailyAnalyzer.lastSleepLimit))
            let queryStart = phoneBaseline == nil ? historyStart : calendar.startOfDay(for: readingsStart)
            // A workout that ended just before midnight still affects early readings.
            let workoutStart = queryStart.addingTimeInterval(-StressScorer.Config().postWorkoutRecovery)

            async let today = health.hrvSamples(from: readingsStart, to: now)
            async let restingHR = health.restingHRSamples(from: queryStart, to: now)
            async let workouts = health.workouts(from: workoutStart, to: now)
            // Readings taken asleep are not scored. HealthKit also returns a
            // sleep that began before `queryStart` and runs into it.
            // Starts at least 30 h before midnight (6 PM the day before
            // yesterday) so the sleep card sees all of yesterday's sleep too:
            // a late sleeper is still living on it until today's.
            // A week of nights, as far as the Watch has them, for the sleep debt.
            let sleepStart = min(queryStart, startOfToday.addingTimeInterval(-8 * 24 * 3600))
            async let sleep = health.sleepSegments(from: sleepStart, to: now)
            async let steps = health.total(.stepCount, unit: .count(), from: startOfToday, to: now)
            async let daylight = health.total(.timeInDaylight, unit: .minute(), from: startOfToday, to: now)
            async let heartRate = health.latestHeartRate(since: startOfToday)

            // Without the phone's baseline the Watch builds its own from older
            // readings, skipping the heart rate query for them to save battery.
            var history: [HRVSample] = []
            if phoneBaseline == nil {
                history = try await health.hrvSamples(from: historyStart, to: readingsStart, withHeartRate: false)
            }

            let todayReadings = try await today
            let sleepSegments = try await sleep
            let result = try await StressAnalysis.analyze(
                hrv: history + todayReadings,
                restingHR: restingHR,
                workouts: workouts,
                sleep: sleepSegments,
                now: now,
                preferredBaseline: phoneBaseline,
                calendar: calendar
            )
            latestHeartRate = try await heartRate
            todayHRV = todayReadings.filter { $0.date >= result.dayStart }
            lastNight = Self.currentSleep(segments: sleepSegments, now: now, calendar: calendar)
            // Extras for the Today cards: a missing permission must not stop the score.
            stepsToday = try? await steps
            daylightMinutesToday = try? await daylight
            usesPhoneBaseline = phoneBaseline != nil
            // Nobody sees it in the background, and it is worked out again as
            // soon as the app is on screen.
            if interactive || WKApplication.shared().applicationState == .active {
                reportedAt = now
                report = try? await dailyReport(sleep: sleepSegments, history: history, stressBaseline: result.baseline, now: now)
            }
            lastRefreshed = now
            isDemo = false
            demoClock = nil
            apply(result)
            await StressAlerts.shared.consider(result.todayScores, now: now)
        } catch let error where error.isHealthDataLocked {
            // Background wake while the Watch is locked: keep what is shown.
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Recovery, sleep and load as on the iPhone. Without the iPhone's history
    /// (its app was never opened) the Watch compares with its own nights.
    private func dailyReport(sleep: [SleepSegment], history own: [HRVSample], stressBaseline: Baseline?, now: Date) async throws -> DailyReport {
        let startOfToday = calendar.startOfDay(for: now)
        // Last night, or before today's sleep the one that ended yesterday.
        let start = startOfToday.addingTimeInterval(-36 * 3600)
        async let recentHRV = health.hrvSamples(from: start, to: now, withHeartRate: false)
        async let restingHR = health.restingHRSamples(from: calendar.date(byAdding: .day, value: -30, to: startOfToday)!, to: now)
        async let workouts = health.workouts(from: start, to: now)
        async let heartRate = health.heartRatePerMinute(from: startOfToday.addingTimeInterval(-24 * 3600), to: now)

        let past = SharedStore.recoveryHistory.flatMap { $0.isUsable(at: now) ? $0 : nil }
        let resting = try await restingHR
        let runs = try await workouts
        let scorer = StressScorer()
        let hrv = try await recentHRV.filter { !scorer.isAffectedByWorkout($0, workouts: runs) }
        var overnight = past?.overnightBaseline
        if past == nil {
            let asleep = SleepAnalyzer.split(own, sessions: SleepAnalyzer.sleepSessions(sleep)).asleep
            overnight = BaselineBuilder.buildOvernight(asleep: asleep, sleepSegments: sleep, restingHR: resting,
                                                       endingBefore: startOfToday, calendar: calendar)
        }
        return DailyAnalyzer.report(
            dayCount: 2, now: now, sleepSegments: sleep, hrv: hrv, heartRate: try await heartRate, restingHR: resting, workouts: runs,
            baseline: stressBaseline, overnightBaseline: overnight,
            maxHeartRate: past?.maxHeartRate ?? StrainCalculator.maxHeartRate(age: nil), history: past, calendar: calendar
        )
    }

    /// The sleep you are living on, as the iPhone's Today tab shows it: the
    /// one that ended today, or until then the one that ended yesterday if it
    /// ended less than 20 hours ago. Someone who sleeps from 5 AM to 2 PM
    /// would otherwise see "No sleep recorded" all morning.
    static func currentSleep(segments: [SleepSegment], now: Date, calendar: Calendar) -> SleepNight? {
        if let tonight = SleepAnalyzer.night(endingOn: now, segments: segments, calendar: calendar) {
            return tonight
        }
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)),
              let last = SleepAnalyzer.night(endingOn: yesterday, segments: segments, calendar: calendar),
              now.timeIntervalSince(last.end) < DailyAnalyzer.lastSleepLimit
        else { return nil }
        return last
    }

    #if DEBUG
    /// Synthetic data so the Watch app and complication can be checked in the Simulator.
    func loadDemo() {
        let now = DemoData.clock(calendar: calendar)
        let demo = DemoData.make(now: now, calendar: calendar)
        isDemo = true
        demoClock = now
        usesPhoneBaseline = true
        latestHeartRate = (now.addingTimeInterval(-4 * 60), 78)
        lastRefreshed = now
        let startOfToday = calendar.startOfDay(for: now)
        todayHRV = demo.hrv.filter { $0.date >= startOfToday && $0.date <= now }
        let recovery = RecoveryDemo.make(now: now, calendar: calendar)
        report = DailyAnalysis.make(now: now, sleep: recovery.sleep, heartRate: recovery.heartRate, hrv: recovery.hrv,
                                    restingHR: recovery.restingHR, workouts: [], age: 28, calendar: calendar).report
        lastNight = report?.today?.sleep
        stepsToday = 6_420
        daylightMinutesToday = 26
        WellbeingLog.shared.loadDemo(now: now)
        apply(StressAnalysis.analyze(hrv: demo.hrv, restingHR: demo.restingHR, workouts: [], sleep: demo.sleep,
                                     now: now, calendar: calendar))
    }
    #endif

    private func apply(_ result: StressAnalysis) {
        analysis = result
        switch result.status {
        case .noData: phase = .noData
        case .collecting(let days, let needed): phase = .collecting(days: days, needed: needed)
        case .noReadingToday: phase = .noReadingToday
        case .ready: phase = .ready
        }

        SharedStore.publish(result)
    }
}
