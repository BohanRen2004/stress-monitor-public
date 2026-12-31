import HealthKit
import StressCore
import SwiftUI
import WatchKit

/// Measures heart rate for a minute on request. Only a workout session makes
/// the Watch measure without a pause, so it runs one and throws the workout
/// away afterwards. No app can ask the Watch for an HRV reading.
@MainActor
@Observable
final class HeartMeasurement: NSObject {
    enum Stage: Equatable {
        case ready
        case running(since: Date)
        case done(bpm: Double)
        /// No access to workouts, or no heart rate in a whole minute.
        case notAllowed, nothing
    }

    static let duration: TimeInterval = 60

    private(set) var stage: Stage = .ready
    private(set) var latest: Double?

    private var samples: [HeartRateSample] = []
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var countdown: Task<Void, Never>?
    private var isStarting = false

    func start() async {
        guard !isStarting, session == nil else { return }
        isStarting = true
        defer { isStarting = false }
        samples = []
        latest = nil
        let store = HealthStore.shared
        let heartRate = HKQuantityType(.heartRate)
        do {
            try await store.requestAuthorization(toShare: [HKObjectType.workoutType()], read: [heartRate])
            guard store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized else {
                stage = .notAllowed
                return
            }
            let configuration = HKWorkoutConfiguration()
            configuration.activityType = .mindAndBody
            configuration.locationType = .indoor
            let session = try HKWorkoutSession(healthStore: store, configuration: configuration)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration)
            builder.delegate = self
            self.session = session
            self.builder = builder
            let now = Date.now
            session.startActivity(with: now)
            try await builder.beginCollection(at: now)
            // Closed while it was starting.
            guard self.session != nil else { return }
            stage = .running(since: now)
            countdown = Task {
                try? await Task.sleep(for: .seconds(Self.duration))
                guard !Task.isCancelled else { return }
                await finish(startedAt: now)
            }
        } catch {
            stop()
            stage = .nothing
        }
    }

    private func finish(startedAt start: Date) async {
        stop()
        if let bpm = HeartCheck.average(samples, startedAt: start) {
            stage = .done(bpm: bpm)
            Haptics.success()
        } else {
            stage = .nothing
        }
        // A new HRV reading may have come in meanwhile.
        await WatchModel.shared.refresh(force: true)
    }

    /// Ends the session and keeps nothing. Also when the screen is closed early.
    func stop() {
        countdown?.cancel()
        countdown = nil
        session?.end()
        builder?.discardWorkout()
        session = nil
        builder = nil
        if case .running = stage { stage = .ready }
    }

    private func add(_ bpm: Double) {
        guard session != nil else { return }
        latest = bpm
        samples.append(HeartRateSample(date: .now, bpm: bpm))
    }

    #if DEBUG
    func showDemo() {
        stage = .done(bpm: 74)
    }
    #endif
}

extension HeartMeasurement: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let heartRate = HKQuantityType(.heartRate)
        guard collectedTypes.contains(heartRate),
              let quantity = workoutBuilder.statistics(for: heartRate)?.mostRecentQuantity() else { return }
        let bpm = quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
        Task { @MainActor in self.add(bpm) }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
}

/// "Measure now": sit still for a minute, then your heart rate next to usual
/// and the newest HRV the Watch has taken by itself.
struct MeasureNowView: View {
    @Environment(WatchModel.self) private var model
    @State private var measurement = HeartMeasurement()

    var body: some View {
        ScrollView {
            VStack(spacing: 4) {
                switch measurement.stage {
                case .ready: ready
                case .running(let start): running(since: start)
                case .done(let bpm): done(bpm)
                case .notAllowed:
                    message(tr("I need your OK first"),
                            detail: tr("On your iPhone, open Settings, then Privacy & Security, then Health. Tap Phewy and turn on Workouts."))
                case .nothing:
                    message(tr("I couldn’t feel your pulse"), detail: tr("Wear your watch snugly and try again."))
                    again
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 6)
        }
        .onDisappear { measurement.stop() }
        #if DEBUG
        .task { if DemoLaunch.isEnabled { measurement.showDemo() } }
        #endif
    }

    @ViewBuilder
    private var ready: some View {
        Buddy(mood: .calm, isLively: true).frame(width: 84, height: 84)
        title(tr("Let me take a look"))
        small(tr("Sit down and keep still for 1 minute"))
        button(tr("Start"))
    }

    private var again: some View { button(tr("Measure again")) }

    private func button(_ name: String) -> some View {
        Button { Task { await measurement.start() } } label: {
            Text(name).font(.body.weight(.bold)).frame(maxWidth: .infinity)
        }
        .padding(.top, 6)
    }

    private func running(since start: Date) -> some View {
        // From the clock, so it is right again after the wrist was down.
        TimelineView(.periodic(from: start, by: 1)) { context in
            let left = max(0, HeartMeasurement.duration - context.date.timeIntervalSince(start))
            VStack(spacing: 4) {
                Buddy(mood: .calm).frame(width: 96, height: 96)
                title(measurement.latest.map { "\(Int($0.rounded()))" } ?? tr("Keep still…"))
                small(tr("%@ seconds left", "\(Int(left.rounded(.up)))"))
            }
        }
    }

    @ViewBuilder
    private func done(_ bpm: Double) -> some View {
        let check = HeartCheck(bpm: bpm, baseline: model.analysis?.baseline)
        Buddy(mood: mood(check)).frame(width: 64, height: 64)
        title(verdict(check))
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("\(Int(bpm.rounded()))").font(.system(size: 38, weight: .heavy)).monospacedDigit()
            Text(tr("beats a minute")).font(.footnote.weight(.bold)).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        if let usual = model.analysis?.baseline?.readingHRMedian {
            small(tr("Usually %@ when you sit still", "\(Int(usual.rounded()))"))
        }
        let hrv = model.hrvStatus(at: model.demoClock ?? .now)
        if let milliseconds = hrv.milliseconds, let measured = hrv.measured {
            small(tr("Latest HRV: %@, %@", "\(milliseconds)", hrv.short)).padding(.top, 6)
            small(tr("Measured %@. Your watch takes HRV on its own; I can’t start it.", measured))
        }
        again
    }

    private func mood(_ check: HeartCheck) -> BuddyMood {
        switch check {
        case .slower, .usual: .calm
        case .faster: .uneasy
        case .muchFaster: .tense
        case .unknown: .rested
        }
    }

    private func verdict(_ check: HeartCheck) -> String {
        switch check {
        case .slower: tr("Slower than usual")
        case .usual: tr("Same as usual")
        case .faster: tr("A bit faster than usual")
        case .muchFaster: tr("Much faster than usual")
        case .unknown: tr("All done")
        }
    }

    @ViewBuilder
    private func message(_ text: String, detail: String) -> some View {
        Buddy(mood: .unsure).frame(width: 74, height: 74)
        title(text)
        small(detail)
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 22, weight: .heavy)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
    }

    private func small(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
