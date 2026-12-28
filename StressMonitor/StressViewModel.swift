import Foundation
import Observation
import StressCore

@MainActor
@Observable
final class StressViewModel {
    enum Phase: Equatable {
        case idle
        case loading
        case unavailable(String)
        /// Health returned no HRV at all: no access, or nothing measured yet.
        case noData
        /// Not enough history yet to know what "normal" is for this person.
        case collecting(days: Int, needed: Int)
        case noReadingToday
        case ready
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var baseline: Baseline?
    private(set) var todayScores: [StressScore] = []
    /// Sleep so far today, shaded on the trend chart.
    private(set) var todaySleep: [DateInterval] = []
    /// When today began and what its chart spans, see `StressAnalysis.dayStart`.
    private(set) var dayStart = Calendar.current.startOfDay(for: .now)
    private(set) var chartDay: ClosedRange<Date>?
    /// Today's readings taken asleep, which are not scored.
    private(set) var todayAsleepReadings = 0
    private(set) var latestHeartRate: Double?
    private(set) var todayRestingHR: Double?
    private(set) var isDemo = false
    /// The fixed "now" of demo data, so ages read sensibly in screenshots.
    private(set) var demoClock: Date?
    /// Today's average HRV and resting heart rate against the days before.
    private(set) var comparison: RecentComparison?

    /// Average HRV awake on each of the last six days, for the HRV screen.
    private(set) var recentHRV: [HRVDay] = []

    var daySummary: DayStressSummary? { DayStressSummary.make(scores: todayScores) }

    /// Today so far. Every screen that shows today next to earlier days takes
    /// it from here: the Trends tab reads less often and would lag behind.
    var todayLevel: StressLevel? { daySummary.map { StressLevel(score: Int($0.averageScore.rounded())) } }

    var current: StressScore? { todayScores.last }

    let baselineConfig = BaselineConfig()
    private let health = HealthKitService.shared
    private let scorer = StressScorer()
    private let calendar = Calendar.current
    private var loading: Task<Void, Never>?
    private var loadedAt: Date?

    /// Pull-to-refresh, the first appearance and returning to the app can all
    /// ask at once; they share one load instead of racing each other.
    func load() async {
        if let loading { return await loading.value }
        let task = Task { await performLoad() }
        loading = task
        await task.value
        loading = nil
    }

    /// Reloads when the app comes back after a while, so the score is not
    /// stuck on the reading from when the app was first opened.
    func refreshIfStale(now: Date = .now, olderThan age: TimeInterval = 10 * 60) async {
        guard !isDemo else { return }
        guard let loadedAt else {
            // The last load failed (for example Health was locked): try again.
            if case .failed = phase { await load() }
            return
        }
        // Someone sent to the Health app to turn access on expects a result
        // on the way back, not ten minutes later.
        if phase == .noData { return await load() }
        if now.timeIntervalSince(loadedAt) > age || !calendar.isDate(loadedAt, inSameDayAs: now) {
            await load()
        }
    }

    private func performLoad() async {
        guard health.isAvailable else {
            phase = .unavailable(tr("Health data is not available on this device. Use an iPhone paired with an Apple Watch."))
            return
        }
        if phase == .idle { phase = .loading }
        isDemo = false
        demoClock = nil

        do {
            // One sheet for the Stress and Today tabs together.
            try await health.requestAuthorization(additional: TodayHealthService.readTypes)
            // Listening only works once access has been asked for.
            PhoneNotifier.shared.startObserving()

            let now = Date.now
            let startOfToday = calendar.startOfDay(for: now)
            let historyStart = calendar.date(byAdding: .day, value: -baselineConfig.windowDays, to: startOfToday)!

            async let hrv = health.hrvSamples(from: historyStart, to: now)
            async let restingHR = health.restingHRSamples(from: historyStart, to: now)
            async let workouts = health.workouts(from: historyStart, to: now)
            // Tells readings taken asleep from readings taken awake.
            async let sleep = health.sleepSegments(from: historyStart, to: now)
            async let heartRate = health.latestHeartRate(since: startOfToday)

            try await apply(
                hrv: hrv,
                restingHR: restingHR,
                workouts: workouts,
                sleep: sleep,
                latestHeartRate: heartRate?.bpm,
                now: now
            )
            loadedAt = now
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    #if DEBUG
    /// Synthetic data so the UI can be checked in the Simulator, which has no Apple Watch.
    func loadDemo() {
        let now = DemoData.clock(calendar: calendar)
        var demo = DemoData.make(now: now, calendar: calendar)
        switch DemoLaunch.state {
        case "nodata": demo = ([], [], [])
        case "stale":
            // Nothing after noon: the last reading is 6.5 hours old.
            let noon = calendar.startOfDay(for: now).addingTimeInterval(12 * 3600)
            demo.hrv.removeAll { $0.date > noon }
        case "calm", "moderate":
            // The afternoon goes better than in the usual demo.
            let sdnn = DemoLaunch.state == "calm" ? 54.0 : 42.0
            let noon = calendar.startOfDay(for: now).addingTimeInterval(12 * 3600)
            demo.hrv = demo.hrv.map { sample in
                sample.date <= noon ? sample : HRVSample(date: sample.date, sdnnMs: sdnn, heartRate: 66 + (50 - sdnn) * 0.6)
            }
        default: break
        }
        isDemo = true
        demoClock = now
        WellbeingLog.shared.loadDemo(now: now)
        apply(hrv: demo.hrv, restingHR: demo.restingHR, workouts: [], sleep: demo.sleep, latestHeartRate: 78, now: now)
    }
    #endif

    private func apply(
        hrv: [HRVSample],
        restingHR: [RestingHRSample],
        workouts: [DateInterval],
        sleep: [SleepSegment],
        latestHeartRate: Double?,
        now: Date
    ) {
        let analysis = StressAnalysis.analyze(
            hrv: hrv,
            restingHR: restingHR,
            workouts: workouts,
            sleep: sleep,
            now: now,
            baselineConfig: baselineConfig,
            scorer: scorer,
            calendar: calendar
        )

        self.latestHeartRate = latestHeartRate
        let awake = SleepAnalyzer.split(
            hrv.filter { !scorer.isAffectedByWorkout($0, workouts: workouts) },
            sessions: SleepAnalyzer.sleepSessions(sleep)
        ).awake
        comparison = RecentComparison.make(awake: awake, restingHR: restingHR, now: now, calendar: calendar)
        recentHRV = HRVDay.before(now, count: 6, awake: awake, calendar: calendar)
        todayRestingHR = analysis.todayRestingHR
        baseline = analysis.baseline
        todayScores = analysis.todayScores
        todaySleep = analysis.todaySleep
        dayStart = analysis.dayStart
        chartDay = analysis.chartDay(calendar: calendar)
        todayAsleepReadings = analysis.todayAsleepReadings

        switch analysis.status {
        case .noData: phase = .noData
        case .collecting(let days, let needed): phase = .collecting(days: days, needed: needed)
        case .noReadingToday: phase = .noReadingToday
        case .ready: phase = .ready
        }

        // The Watch keeps only recent Health data, so it scores against the
        // phone's 30-day baseline of readings taken awake. Demo data is never sent.
        if !isDemo, let baseline = analysis.baseline {
            WatchSync.shared.send(BaselineTransfer(baseline: baseline, computedAt: now))
            // Notifications score new readings against the same baseline.
            PhoneNotifier.saveBaseline(BaselineTransfer(baseline: baseline, computedAt: now))
        }
        if !isDemo { SharedStore.publish(analysis) }
    }
}
