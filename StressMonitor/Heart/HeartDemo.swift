#if DEBUG
import Foundation
import StressCore

/// Synthetic ECGs and cuff readings for the Simulator.
enum HeartDemo {
    static func make(now: Date) -> (ecgs: [ECGRecording], bloodPressure: [BloodPressureReading], hrv: [HRVSample]) {
        let ecgs = [
            ECGRecording(date: now.addingTimeInterval(-2 * 3600), classification: .sinusRhythm, averageHeartRate: 78),
            ECGRecording(date: now.addingTimeInterval(-26 * 3600), classification: .sinusRhythm, averageHeartRate: 64),
            ECGRecording(date: now.addingTimeInterval(-5 * 86400), classification: .inconclusive("poor recording"), averageHeartRate: 71),
        ]
        let hrv = [
            HRVSample(date: now.addingTimeInterval(-2.2 * 3600), sdnnMs: 33),
            HRVSample(date: now.addingTimeInterval(-25.5 * 3600), sdnnMs: 55),
        ]
        // Seeded: the same numbers on every launch, as in DemoData.
        var random = DiagnosticsDemo.Generator(seed: 42)
        var bloodPressure: [BloodPressureReading] = []
        // Oldest first, every other day.
        for day in stride(from: 28, through: 0, by: -2) {
            let date = now.addingTimeInterval(-Double(day) * 86400 - 9 * 3600)
            let systolic = 118 + random.next(in: -6...8)
            let diastolic = 77 + random.next(in: -4...5)
            bloodPressure.append(BloodPressureReading(date: date, systolic: systolic, diastolic: diastolic))
        }
        return (ecgs, bloodPressure, hrv)
    }

    /// A textbook-shaped PQRST complex repeated for 30 seconds at 128 Hz.
    static func waveform(heartRate: Double) -> [ECGPoint] {
        let beat = 60 / heartRate
        func bump(_ x: Double, at center: Double, width: Double, height: Double) -> Double {
            height * exp(-pow((x - center) / width, 2))
        }
        return stride(from: 0.0, to: 30.0, by: 1.0 / 128).map { t in
            let phase = t.truncatingRemainder(dividingBy: beat) / beat
            let microvolts = bump(phase, at: 0.15, width: 0.025, height: 100)
                + bump(phase, at: 0.30, width: 0.010, height: -120)
                + bump(phase, at: 0.32, width: 0.008, height: 1000)
                + bump(phase, at: 0.34, width: 0.010, height: -250)
                + bump(phase, at: 0.55, width: 0.040, height: 250)
            return ECGPoint(time: t, microvolts: microvolts)
        }
    }
}
#endif
