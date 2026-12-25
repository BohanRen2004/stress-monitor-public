import Foundation
import Observation
import StressCore

@MainActor
@Observable
final class TodayViewModel {
    enum Phase: Equatable {
        case idle
        case loading
        case loaded
        /// Health returned nothing for any card: no access, or a brand-new Watch.
        case noData
        case unavailable
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var report: DailyReport?
    private(set) var bodyAge: BodyAgeEstimate?
    /// Set when body age cannot be estimated because the birthday is missing.
    private(set) var needsBirthday = false
    private(set) var respiratoryRate: Double?
    /// Last sleep's vitals against earlier nights. Empty without a sleep.
    private(set) var sleepVitals: [VitalReading] = []
    /// Steps, daylight and exercise for each of the last 60 days, today last.
    private(set) var activity: [DailyActivity] = []
    private(set) var isDemo = false

    private let today = TodayHealthService()
    private let health = HealthKitService.shared
    private let scorer = StressScorer()
    private let calendar = Calendar.current
    private var loading: Task<Void, Never>?
    private var loadedAt: Date?

    /// Concurrent requests (first appearance, pull-to-refresh, returning to the
    /// app) share one load.
    func load() async {
        if let loading { return await loading.value }
        let task = Task { await performLoad() }
        loading = task
        await task.value
        loading = nil
    }

    /// Reloads when the app comes back after a while or on a new day.
    func refreshIfStale(now: Date = .now) async {
        guard !isDemo else { return }
        guard let loadedAt else {
            // The last load failed (for example Health was locked): try again.
            if case .failed = phase { await load() }
            return
        }
        // Back from turning access on in the Health app.
        if phase == .noData { return await load() }
        if now.timeIntervalSince(loadedAt) > 10 * 60 || !calendar.isDate(loadedAt, inSameDayAs: now) {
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
            // One sheet for the Stress and Today tabs together.
            try await health.requestAuthorization(additional: TodayHealthService.readTypes)

            let now = Date.now
            let startOfToday = calendar.startOfDay(for: now)
            // 14 days of summaries plus 14 earlier nights for sleep need, and
            // 30 days for the HRV baseline.
            let start = calendar.date(byAdding: .day, value: -30, to: startOfToday)!
            let reportStart = calendar.date(byAdding: .day, value: -14, to: startOfToday)!

            async let sleep = health.sleepSegments(from: start, to: now)
            async let heartRate = today.heartRateSamples(from: reportStart, to: now)
            async let hrv = health.hrvSamples(from: start, to: now)
            async let restingHR = health.restingHRSamples(from: start, to: now)
            async let workouts = health.workouts(from: start, to: now)
            // Whole days only: today's partial count would drag the average down.
            async let steps = today.averageDailySteps(from: start, to: startOfToday)
            async let vo2Max = today.latestVO2Max()
            // Optional extras: a failure here must not hide the whole report.
            async let breathing = optionalPoints(.respiratoryRate, from: start, to: now)
            async let oxygen = optionalPoints(.oxygenSaturation, from: start, to: now)
            async let temperature = optionalPoints(.wristTemperature, from: start, to: now)

            let activityStart = calendar.date(byAdding: .day, value: -59, to: startOfToday)!
            async let activity = today.dailyActivity(from: activityStart, to: now, calendar: calendar)

            let profile = today.profile(now: now)
            try await apply(
                now: now,
                sleep: sleep,
                heartRate: heartRate,
                hrv: hrv,
                restingHR: restingHR,
                workouts: workouts,
                steps: steps,
                vo2Max: vo2Max,
                profile: profile,
                activity: activity,
                vitals: [.respiratoryRate: breathing, .oxygenSaturation: oxygen, .wristTemperature: temperature]
            )
            let hasNothing = try await [sleep.isEmpty, heartRate.isEmpty, hrv.isEmpty, restingHR.isEmpty].allSatisfy { $0 }
            phase = hasNothing ? .noData : .loaded
            loadedAt = now
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private func optionalPoints(_ kind: VitalKind, from start: Date, to end: Date) async -> [VitalPoint] {
        (try? await today.vitalPoints(kind, from: start, to: end)) ?? []
    }

    #if DEBUG
    func loadDemo() {
        let now = DemoData.clock(calendar: calendar)
        let demo = TodayDemo.make(now: now, calendar: calendar)
        isDemo = true
        apply(now: now, sleep: demo.sleep, heartRate: demo.heartRate, hrv: demo.hrv, restingHR: demo.restingHR,
              workouts: [], steps: 8_400, vo2Max: 44,
              profile: TodayHealthService.Profile(age: 28, isFemale: false),
              activity: TodayDemo.activity(now: now, calendar: calendar),
              vitals: TodayDemo.vitals(now: now, calendar: calendar))
        // The weekly recap counts check-ins and breathing too.
        WellbeingLog.shared.loadDemo(now: now)
        if let report { WellbeingLog.shared.loadDemoJournal(days: report.days) }
        phase = DemoLaunch.state == "nodata" ? .noData : .loaded
    }
    #endif

    private func apply(
        now: Date,
        sleep: [SleepSegment],
        heartRate: [HeartRateSample],
        hrv: [HRVSample],
        restingHR: [RestingHRSample],
        workouts: [DateInterval],
        steps: Double?,
        vo2Max: Double?,
        profile: TodayHealthService.Profile,
        activity: [DailyActivity],
        vitals: [VitalKind: [VitalPoint]]
    ) {
        self.activity = activity
        let startOfToday = calendar.startOfDay(for: now)
        let usableHRV = hrv.filter { !scorer.isAffectedByWorkout($0, workouts: workouts) }
        // Two baselines, never mixed: readings taken awake for stress, whole
        // nights of readings taken asleep for recovery.
        let readings = SleepAnalyzer.split(usableHRV, sessions: SleepAnalyzer.sleepSessions(sleep))
        let baseline = BaselineBuilder.build(hrv: readings.awake, restingHR: restingHR, endingBefore: startOfToday, calendar: calendar)
        let overnightBaseline = BaselineBuilder.buildOvernight(
            asleep: readings.asleep,
            sleepSegments: sleep,
            restingHR: restingHR,
            endingBefore: startOfToday,
            calendar: calendar
        )

        let report = DailyAnalyzer.report(
            now: now,
            sleepSegments: sleep,
            hrv: usableHRV,
            heartRate: heartRate,
            restingHR: restingHR,
            workouts: workouts,
            baseline: baseline,
            overnightBaseline: overnightBaseline,
            maxHeartRate: StrainCalculator.maxHeartRate(age: profile.age),
            calendar: calendar
        )
        self.report = report

        if let current = report.today?.sleep {
            var points = vitals
            points[.hrv] = readings.asleep.map { VitalPoint(start: $0.date, end: $0.end, value: $0.sdnnMs) }
            points[.heartRate] = (vitals[.heartRate] ?? []) + heartRate.map { VitalPoint(start: $0.date, value: $0.bpm) }
            sleepVitals = SleepVitalsAnalyzer.analyze(current: current, earlierNights: report.days.compactMap(\.sleep), points: points)
        } else {
            sleepVitals = []
        }
        respiratoryRate = sleepVitals.first { $0.kind == .respiratoryRate }?.value

        needsBirthday = profile.age == nil
        if let age = profile.age {
            let nights = report.days.compactMap(\.sleep)
            bodyAge = BodyAgeEstimator.estimate(BodyAgeInputs(
                age: age,
                isFemale: profile.isFemale,
                restingHR: (baseline ?? overnightBaseline)?.restingHRMedian,
                vo2Max: vo2Max,
                averageDailySteps: steps,
                averageSleepHours: nights.isEmpty ? nil : nights.map(\.asleep).reduce(0, +) / Double(nights.count) / 3600
            ))
        } else {
            bodyAge = nil
        }
    }
}
