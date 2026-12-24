import Foundation
import Observation
import StressCore

/// The Trends tab: 30 days of stress, hour by hour.
@MainActor
@Observable
final class TrendsViewModel {
    enum Phase: Equatable {
        case idle
        case loading
        case loaded
        /// Health returned no HRV at all: no access, or nothing measured yet.
        case noData
        /// Not enough history yet to know what "normal" is for this person.
        case collecting(days: Int, needed: Int)
        /// A baseline, but no reading taken awake in the whole period.
        case empty
        case unavailable
        case failed(String)
    }

    static let dayCount = 30

    private(set) var phase: Phase = .idle
    private(set) var patterns: StressPatterns?
    private(set) var isDemo = false

    private let health = HealthKitService.shared
    private let scorer = StressScorer()
    private let config = BaselineConfig()
    private let calendar = Calendar.current
    private var loading: Task<Void, Never>?
    private var loadedAt: Date?

    func load() async {
        if let loading { return await loading.value }
        let task = Task { await performLoad() }
        loading = task
        await task.value
        loading = nil
    }

    func refreshIfStale(now: Date = .now) async {
        guard !isDemo, phase != .idle else { return }
        guard let loadedAt else {
            if case .failed = phase { await load() }
            return
        }
        // Back from turning access on in the Health app.
        if phase == .noData { return await load() }
        if now.timeIntervalSince(loadedAt) > 30 * 60 || !calendar.isDate(loadedAt, inSameDayAs: now) {
            await load()
        }
    }

    private func performLoad() async {
        guard health.isAvailable else {
            phase = .unavailable
            return
        }
        if phase == .idle { phase = .loading }
        isDemo = false

        do {
            try await health.requestAuthorization(additional: TodayHealthService.readTypes)
            let now = Date.now
            let startOfToday = calendar.startOfDay(for: now)
            // This period and the one before it, which also covers the
            // 30 days the baseline is built from.
            let start = calendar.date(byAdding: .day, value: -2 * Self.dayCount, to: startOfToday)!

            async let hrv = health.hrvSamples(from: start, to: now)
            async let restingHR = health.restingHRSamples(from: start, to: now)
            async let workouts = health.workouts(from: start, to: now)
            async let sleep = health.sleepSegments(from: start, to: now)
            try await apply(hrv: hrv, restingHR: restingHR, workouts: workouts, sleep: sleep, now: now)
            loadedAt = now
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    #if DEBUG
    func loadDemo() {
        let now = DemoData.clock(calendar: calendar)
        let demo = TrendsDemo.make(now: now, calendar: calendar)
        isDemo = true
        apply(hrv: demo.hrv, restingHR: demo.restingHR, workouts: [], sleep: demo.sleep, now: now)
    }
    #endif

    private func apply(hrv: [HRVSample], restingHR: [RestingHRSample], workouts: [DateInterval], sleep: [SleepSegment], now: Date) {
        let startOfToday = calendar.startOfDay(for: now)
        let awake = SleepAnalyzer.split(
            hrv.filter { !scorer.isAffectedByWorkout($0, workouts: workouts) },
            sessions: SleepAnalyzer.sleepSessions(sleep)
        ).awake
        // The same baseline as the Stress tab: readings taken awake over the
        // 30 days before today.
        guard let baseline = BaselineBuilder.build(hrv: awake, restingHR: restingHR, endingBefore: startOfToday,
                                                   config: config, calendar: calendar) else {
            let days = Set(awake.filter { $0.date < startOfToday }.map { calendar.startOfDay(for: $0.date) }).count
            patterns = nil
            phase = hrv.isEmpty ? .noData : .collecting(days: days, needed: config.minimumDays)
            return
        }
        let historyStart = calendar.date(byAdding: .day, value: -(2 * Self.dayCount - 1), to: startOfToday)!
        let scores = StressPatterns.scoreHistory(
            hrv: hrv, restingHR: restingHR, workouts: workouts, sleep: sleep, baseline: baseline,
            from: historyStart, to: now, scorer: scorer, calendar: calendar
        )
        patterns = StressPatterns.make(scores: scores, restingHR: restingHR, now: now, dayCount: Self.dayCount, calendar: calendar)
        phase = patterns == nil ? .empty : .loaded
    }
}
