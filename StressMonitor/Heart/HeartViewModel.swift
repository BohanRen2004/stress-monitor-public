import Foundation
import Observation
import StressCore

@MainActor
@Observable
final class HeartViewModel {
    enum Phase: Equatable {
        case idle
        case loading
        case loaded
        case unavailable
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var ecgs: [ECGRecording] = []
    /// Stress estimated from the HRV reading closest to each ECG, if any.
    private(set) var stressNearECG: [UUID: StressScore] = [:]
    private(set) var bloodPressure: [BloodPressureReading] = []
    private(set) var isDemo = false

    private let heart = HeartHealthService()
    private let health = HealthKitService.shared
    private let scorer = StressScorer()
    /// How far from an ECG an HRV reading may be to count as "at the time".
    private let matchWindow: TimeInterval = 2 * 3600

    /// The Stress tab's newest baseline. Kept here because it can arrive while
    /// this tab is still loading (for example behind its permission sheet).
    var baseline: Baseline?

    func load(baseline: Baseline?) async {
        if let baseline { self.baseline = baseline }
        guard health.isAvailable else {
            phase = .unavailable
            return
        }
        if phase == .idle { phase = .loading }
        isDemo = false

        do {
            try await heart.requestAuthorization()
            let since = Calendar.current.date(byAdding: .day, value: -90, to: .now)!
            async let ecgs = heart.recentECGs()
            async let bloodPressure = heart.bloodPressure(since: since)
            self.ecgs = try await ecgs
            self.bloodPressure = try await bloodPressure

            try await matchStress(baseline: self.baseline)
            phase = .loaded
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Scores the HRV reading nearest each ECG. Called again once the Stress
    /// tab has a baseline, which may arrive after this tab loaded.
    func matchStress(baseline: Baseline?) async throws {
        guard !isDemo else { return }
        stressNearECG = [:]
        guard let baseline, !ecgs.isEmpty else { return }
        // Only the hours around each recording, not everything since the oldest one.
        let windows = ecgs.map { DateInterval(start: $0.date.addingTimeInterval(-matchWindow), duration: 2 * matchWindow) }
        let hrv = try await health.hrvSamples(in: windows)
        matchStress(hrv: hrv, baseline: baseline)
    }

    func waveform(for recording: ECGRecording) async throws -> [ECGPoint] {
        guard let sample = recording.sample else {
            #if DEBUG
            return HeartDemo.waveform(heartRate: recording.averageHeartRate ?? 70)
            #else
            return []
            #endif
        }
        return try await heart.waveform(for: sample, samplingFrequency: recording.samplingFrequency)
    }

    #if DEBUG
    func loadDemo(baseline: Baseline?) {
        let demo = HeartDemo.make(now: DemoData.clock())
        isDemo = true
        ecgs = demo.ecgs
        bloodPressure = demo.bloodPressure
        stressNearECG = [:]
        if let baseline { matchStress(hrv: demo.hrv, baseline: baseline) }
        phase = .loaded
    }
    #endif

    private func matchStress(hrv: [HRVSample], baseline: Baseline) {
        for ecg in ecgs {
            guard let nearest = HRVSample.nearest(to: ecg.date, in: hrv, within: matchWindow) else { continue }
            stressNearECG[ecg.id] = scorer.score(hrv: nearest, restingHR: nil, baseline: baseline)
        }
    }
}
