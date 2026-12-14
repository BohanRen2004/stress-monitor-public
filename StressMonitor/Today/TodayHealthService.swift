import Foundation
import HealthKit
import StressCore

/// Extra read-only Health data for the Today tab (all-day heart rate,
/// breathing, steps, cardio fitness, age). Kept out of the shared service so
/// the Watch app never asks for these permissions. Sleep is read by the
/// shared service, because the stress score needs it on the Watch too.
final class TodayHealthService: @unchecked Sendable { // HKHealthStore is thread-safe
    struct Profile {
        var age: Int?
        var isFemale: Bool?
    }

    private let store = HealthStore.shared
    private let heartRateType = HKQuantityType(.heartRate)
    private let respiratoryType = HKQuantityType(.respiratoryRate)
    private let stepType = HKQuantityType(.stepCount)
    private let vo2MaxType = HKQuantityType(.vo2Max)

    private static let bpm = HKUnit.count().unitDivided(by: .minute())

    /// Asked for together with the stress types in one permission sheet, by
    /// whichever tab loads first.
    static let readTypes: Set<HKObjectType> = [
        HKCategoryType(.sleepAnalysis), HKQuantityType(.respiratoryRate), HKQuantityType(.stepCount),
        HKQuantityType(.vo2Max), HKCharacteristicType(.dateOfBirth), HKCharacteristicType(.biologicalSex),
        // Exercise minutes for the daily review notification.
        HKQuantityType(.appleExerciseTime),
    ]

    func heartRateSamples(from start: Date, to end: Date) async throws -> [HeartRateSample] {
        try await quantitySamples(heartRateType, from: start, to: end).map {
            HeartRateSample(date: $0.startDate, bpm: $0.quantity.doubleValue(for: Self.bpm))
        }
    }

    /// Average breaths per minute between `start` and `end` (Apple Watch records these during sleep).
    func averageRespiratoryRate(from start: Date, to end: Date) async throws -> Double? {
        let values = try await quantitySamples(respiratoryType, from: start, to: end).map {
            $0.quantity.doubleValue(for: Self.bpm)
        }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    /// Mean of daily step totals over days that have any steps.
    func averageDailySteps(from start: Date, to end: Date) async throws -> Double? {
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: stepType, predicate: HKQuery.predicateForSamples(withStart: start, end: end)),
            options: .cumulativeSum,
            anchorDate: start,
            intervalComponents: DateComponents(day: 1)
        )
        let collection = try await descriptor.result(for: store)
        var totals: [Double] = []
        collection.enumerateStatistics(from: start, to: end) { statistics, _ in
            if let sum = statistics.sumQuantity()?.doubleValue(for: .count()), sum > 0 {
                totals.append(sum)
            }
        }
        return totals.isEmpty ? nil : totals.reduce(0, +) / Double(totals.count)
    }

    /// Apple Watch's Cardio Fitness estimate, in ml/kg/min. Only the last 90
    /// days count: an old estimate says little about fitness today.
    func latestVO2Max(now: Date = .now) async throws -> Double? {
        let since = Calendar.current.date(byAdding: .day, value: -90, to: now)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: vo2MaxType, predicate: HKQuery.predicateForSamples(withStart: since, end: nil))],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)],
            limit: 1
        )
        let unit = HKUnit(from: "ml/kg*min")
        return try await descriptor.result(for: store).first?.quantity.doubleValue(for: unit)
    }

    func profile(now: Date = .now) -> Profile {
        var profile = Profile()
        if let birth = try? store.dateOfBirthComponents(),
           let birthDate = Calendar.current.date(from: birth) {
            profile.age = Calendar.current.dateComponents([.year], from: birthDate, to: now).year
        }
        if let sex = try? store.biologicalSex().biologicalSex {
            switch sex {
            case .female: profile.isFemale = true
            case .male: profile.isFemale = false
            default: break
            }
        }
        return profile
    }

    private func quantitySamples(_ type: HKQuantityType, from start: Date, to end: Date) async throws -> [HKQuantitySample] {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: type, predicate: HKQuery.predicateForSamples(withStart: start, end: end))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        return try await descriptor.result(for: store)
    }
}
