import Foundation
import HealthKit
import SwiftUI

/// Classification written by Apple's ECG app. StressMonitor only displays it
/// and never analyzes heart rhythm itself.
enum ECGClassification: Equatable {
    case sinusRhythm
    case atrialFibrillation
    case inconclusive(String)
    case notClassified

    init(_ classification: HKElectrocardiogram.Classification) {
        switch classification {
        case .sinusRhythm: self = .sinusRhythm
        case .atrialFibrillation: self = .atrialFibrillation
        case .inconclusiveLowHeartRate: self = .inconclusive("low heart rate")
        case .inconclusiveHighHeartRate: self = .inconclusive("high heart rate")
        case .inconclusivePoorReading: self = .inconclusive("poor recording")
        case .inconclusiveOther: self = .inconclusive("other")
        default: self = .notClassified
        }
    }

    var title: String {
        switch self {
        case .sinusRhythm: tr("Sinus rhythm")
        case .atrialFibrillation: tr("Atrial fibrillation")
        case .inconclusive(let reason): tr("Inconclusive (%@)", tr(reason))
        case .notClassified: tr("Not classified")
        }
    }

    var color: Color {
        switch self {
        case .sinusRhythm: Palette.good
        case .atrialFibrillation: Palette.poor
        case .inconclusive, .notClassified: .secondary
        }
    }
}

struct ECGRecording: Identifiable {
    let id: UUID
    let date: Date
    let classification: ECGClassification
    let averageHeartRate: Double?
    let samplingFrequency: Double?
    /// `nil` for demo recordings.
    let sample: HKElectrocardiogram?

    init(_ sample: HKElectrocardiogram) {
        id = sample.uuid
        date = sample.startDate
        classification = ECGClassification(sample.classification)
        averageHeartRate = sample.averageHeartRate?.doubleValue(for: .count().unitDivided(by: .minute()))
        samplingFrequency = sample.samplingFrequency?.doubleValue(for: .hertz())
        self.sample = sample
    }

    init(id: UUID = UUID(), date: Date, classification: ECGClassification, averageHeartRate: Double?) {
        self.id = id
        self.date = date
        self.classification = classification
        self.averageHeartRate = averageHeartRate
        samplingFrequency = nil
        sample = nil
    }
}

struct ECGPoint: Identifiable {
    var id: Double { time }
    /// Seconds since the start of the recording.
    let time: Double
    let microvolts: Double
}

struct BloodPressureReading: Identifiable {
    var id: Date { date }
    let date: Date
    let systolic: Double
    let diastolic: Double
}

/// Read-only access to ECG recordings and blood pressure. Kept separate from
/// `HealthKitService` so the Watch app never asks for these permissions and
/// the iPhone only asks when the Heart tab is opened.
final class HeartHealthService: @unchecked Sendable { // HKHealthStore is thread-safe
    private let store = HealthStore.shared
    private let ecgType = HKObjectType.electrocardiogramType()
    private let systolicType = HKQuantityType(.bloodPressureSystolic)
    private let diastolicType = HKQuantityType(.bloodPressureDiastolic)

    func requestAuthorization() async throws {
        try await HealthKitService.shared.requestAuthorization(additional: [ecgType, systolicType, diastolicType])
    }

    /// Recordings taken with the ECG app on Apple Watch, newest first.
    /// Third-party apps can read these but cannot start a recording.
    func recentECGs(limit: Int = 30) async throws -> [ECGRecording] {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.electrocardiogram()],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)],
            limit: limit
        )
        return try await descriptor.result(for: store).map(ECGRecording.init)
    }

    /// The Lead I-like voltage trace, downsampled from ~512 Hz for drawing.
    func waveform(for sample: HKElectrocardiogram, samplingFrequency: Double?, targetHz: Double = 128) async throws -> [ECGPoint] {
        let step = max(1, Int(((samplingFrequency ?? 512) / targetHz).rounded()))
        var points: [ECGPoint] = []
        var index = 0
        for try await measurement in HKElectrocardiogramQueryDescriptor(sample).results(for: store) {
            defer { index += 1 }
            guard index % step == 0,
                  let voltage = measurement.quantity(for: .appleWatchSimilarToLeadI) else { continue }
            points.append(ECGPoint(
                time: measurement.timeSinceSampleStart,
                microvolts: voltage.doubleValue(for: .voltUnit(with: .micro))
            ))
        }
        return points
    }

    /// Readings from a cuff (e.g. Omron) synced to Apple Health. Apple Watch
    /// itself does not measure blood pressure values.
    func bloodPressure(since start: Date) async throws -> [BloodPressureReading] {
        async let systolic = quantitySamples(systolicType, since: start)
        async let diastolic = quantitySamples(diastolicType, since: start)
        let mmHg = HKUnit.millimeterOfMercury()

        // A cuff writes both values as one correlation, so they share a start date.
        let diastolicByDate = try await Dictionary(
            diastolic.map { ($0.startDate, $0.quantity.doubleValue(for: mmHg)) },
            uniquingKeysWith: { first, _ in first }
        )
        return try await systolic.compactMap { sample in
            guard let diastolic = diastolicByDate[sample.startDate] else { return nil }
            return BloodPressureReading(
                date: sample.startDate,
                systolic: sample.quantity.doubleValue(for: mmHg),
                diastolic: diastolic
            )
        }
    }

    private func quantitySamples(_ type: HKQuantityType, since start: Date) async throws -> [HKQuantitySample] {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: type, predicate: HKQuery.predicateForSamples(withStart: start, end: .now))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        return try await descriptor.result(for: store)
    }
}
