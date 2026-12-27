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
    /// Earlier days with their average stress and sleep, to find what goes
    /// together with a calmer day. Today is not over yet and left out.
    private(set) var habitDays: [HabitDay] = []
    private(set) var isDemo = false

    /// Calendar months, the newest first, filled in one at a time by
    /// `loadMonths`.
    private(set) var months: [MonthSummary] = []
    private(set) var isLoadingMonths = false
    /// How far back the list of months goes at most.
    static let monthCount = 12

    private var scoresByDay: [Date: [StressScore]] = [:]
    private var sleepSessions: [DateInterval] = []
    private var nights: [Date: SleepNight] = [:]
    private var baseline: Baseline?
    private var hasLoadedMonths = false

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

    // MARK: One day

    /// Scored readings of one of the last 60 days, oldest first.
    func scores(on day: Date) -> [StressScore] { scoresByDay[calendar.startOfDay(for: day)] ?? [] }

    /// The parts of that day spent asleep.
    func sleep(on day: Date) -> [DateInterval] {
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
        let window = DateInterval(start: start, end: end)
        return sleepSessions.compactMap { $0.intersection(with: window) }.filter { $0.duration > 0 }
    }

    /// The main sleep that ended that day.
    func night(on day: Date) -> SleepNight? { nights[calendar.startOfDay(for: day)] }

    /// Mean length of the main sleeps before today.
    var usualSleep: TimeInterval? {
        let today = scoresToday
        let lengths = nights.filter { $0.key < today }.map(\.value.asleep)
        return lengths.count >= 3 ? lengths.reduce(0, +) / Double(lengths.count) : nil
    }

    private var scoresToday: Date { patterns?.days.last?.day ?? calendar.startOfDay(for: .now) }

    // MARK: Months

    /// Reads one month after the other, so the first ones show at once and a
    /// year of readings is never in memory together. Every month is scored
    /// against today's baseline, which makes them comparable.
    func loadMonths() async {
        guard !isLoadingMonths, !hasLoadedMonths, let baseline else { return }
        isLoadingMonths = true
        defer { isLoadingMonths = false }
        months = []
        #if DEBUG
        if isDemo {
            let now = DemoData.clock(calendar: calendar)
            let demo = TrendsDemo.make(now: now, calendar: calendar, dayCount: 150)
            for back in 0..<5 {
                guard let interval = monthInterval(back: back, now: now) else { break }
                add(month(interval, hrv: demo.hrv, restingHR: demo.restingHR, workouts: [], sleep: demo.sleep, baseline: baseline, now: now))
            }
            hasLoadedMonths = true
            return
        }
        #endif
        let now = Date.now
        var emptyInARow = 0
        for back in 0..<Self.monthCount {
            guard let interval = monthInterval(back: back, now: now) else { break }
            let end = min(interval.end, now)
            // A sleep that began the evening before the 1st counts too.
            let sleepStart = interval.start.addingTimeInterval(-24 * 3600)
            do {
                async let hrv = health.hrvSamples(from: interval.start, to: end)
                async let restingHR = health.restingHRSamples(from: interval.start, to: end)
                async let workouts = health.workouts(from: interval.start, to: end)
                async let sleep = health.sleepSegments(from: sleepStart, to: end)
                let summary = try await month(interval, hrv: hrv, restingHR: restingHR, workouts: workouts, sleep: sleep,
                                              baseline: baseline, now: now)
                guard !Task.isCancelled else { return }
                add(summary)
                emptyInARow = summary == nil ? emptyInARow + 1 : 0
                // Two empty months: this is where the readings begin.
                if emptyInARow == 2 { break }
            } catch {
                // Leaving the screen, or a locked iPhone: start over next time.
                return
            }
        }
        hasLoadedMonths = true
    }

    private func add(_ summary: MonthSummary?) {
        if let summary { months.append(summary) }
    }

    private func monthInterval(back: Int, now: Date) -> DateInterval? {
        guard let start = calendar.dateInterval(of: .month, for: now)?.start,
              let date = calendar.date(byAdding: .month, value: -back, to: start) else { return nil }
        return calendar.dateInterval(of: .month, for: date)
    }

    private func month(_ interval: DateInterval, hrv: [HRVSample], restingHR: [RestingHRSample], workouts: [DateInterval],
                       sleep: [SleepSegment], baseline: Baseline, now: Date) -> MonthSummary? {
        let scores = StressPatterns.scoreHistory(
            hrv: hrv, restingHR: restingHR, workouts: workouts, sleep: sleep, baseline: baseline,
            from: interval.start, to: min(interval.end, now), scorer: scorer, calendar: calendar
        )
        return MonthSummary.make(scores: scores, monthOf: interval.start, now: now, calendar: calendar)
    }

    // MARK: Loading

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
        sleepSessions = SleepAnalyzer.sleepSessions(sleep)
        let awake = SleepAnalyzer.split(
            hrv.filter { !scorer.isAffectedByWorkout($0, workouts: workouts) },
            sessions: sleepSessions
        ).awake
        // The same baseline as the Stress tab: readings taken awake over the
        // 30 days before today.
        guard let baseline = BaselineBuilder.build(hrv: awake, restingHR: restingHR, endingBefore: startOfToday,
                                                   config: config, calendar: calendar) else {
            let days = Set(awake.filter { $0.date < startOfToday }.map { calendar.startOfDay(for: $0.date) }).count
            self.baseline = nil
            scoresByDay = [:]
            habitDays = []
            patterns = nil
            phase = hrv.isEmpty ? .noData : .collecting(days: days, needed: config.minimumDays)
            return
        }
        let historyStart = calendar.date(byAdding: .day, value: -(2 * Self.dayCount - 1), to: startOfToday)!
        let scores = StressPatterns.scoreHistory(
            hrv: hrv, restingHR: restingHR, workouts: workouts, sleep: sleep, baseline: baseline,
            from: historyStart, to: now, scorer: scorer, calendar: calendar
        )
        self.baseline = baseline
        hasLoadedMonths = false
        scoresByDay = Dictionary(grouping: scores) { calendar.startOfDay(for: $0.date) }
        nights = Dictionary(uniqueKeysWithValues: (0..<(2 * Self.dayCount)).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: startOfToday),
                  let night = SleepAnalyzer.night(endingOn: day, segments: sleep, calendar: calendar) else { return nil }
            return (day, night)
        })
        habitDays = scoresByDay.keys.filter { $0 < startOfToday }.sorted().map { day in
            let values = scoresByDay[day]!.map { Double($0.value) }
            return HabitDay(day: day, averageStress: values.reduce(0, +) / Double(values.count),
                            sleepHours: nights[day].map { $0.asleep / 3600 })
        }
        patterns = StressPatterns.make(scores: scores, restingHR: restingHR, now: now, dayCount: Self.dayCount, calendar: calendar)
        phase = patterns == nil ? .empty : .loaded
    }
}
