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
        // What goes together with calmer days, and the activity screen.
        HKQuantityType(.timeInDaylight),
        // Sleep vitals.
        HKQuantityType(.oxygenSaturation), HKQuantityType(.appleSleepingWristTemperature),
    ]

    /// Breathing rate, blood oxygen (in percent) or sleeping wrist temperature
    /// (°C) between `start` and `end`, for the sleep vitals card. HRV and
    /// heart rate come from the readings the report already has.
    func vitalPoints(_ kind: VitalKind, from start: Date, to end: Date) async throws -> [VitalPoint] {
        let type: HKQuantityType
        let unit: HKUnit
        var scale = 1.0
        switch kind {
        case .respiratoryRate:
            type = respiratoryType
            unit = Self.bpm
        case .oxygenSaturation:
            type = HKQuantityType(.oxygenSaturation)
            unit = .percent()
            scale = 100 // Health stores 0.97 for 97 %.
        case .wristTemperature:
            type = HKQuantityType(.appleSleepingWristTemperature)
            unit = .degreeCelsius()
        case .hrv, .heartRate:
            return []
        }
        return try await quantitySamples(type, from: start, to: end).map {
            VitalPoint(start: $0.startDate, end: $0.endDate, value: $0.quantity.doubleValue(for: unit) * scale)
        }
    }

    /// Steps, minutes in daylight and exercise minutes for every day from
    /// `start` (a start of day) to `end`. A type that cannot be read is left
    /// empty instead of hiding the others.
    func dailyActivity(from start: Date, to end: Date, calendar: Calendar = .current) async -> [DailyActivity] {
        async let steps = dailyTotals(stepType, unit: .count(), from: start, to: end)
        async let daylight = dailyTotals(HKQuantityType(.timeInDaylight), unit: .minute(), from: start, to: end)
        async let exercise = dailyTotals(HKQuantityType(.appleExerciseTime), unit: .minute(), from: start, to: end)
        let totals = await (steps: steps, daylight: daylight, exercise: exercise)
        var days: [DailyActivity] = []
        var day = calendar.startOfDay(for: start)
        while day <= end {
            days.append(DailyActivity(day: day, steps: totals.steps[day], daylightMinutes: totals.daylight[day],
                                      exerciseMinutes: totals.exercise[day]))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return days
    }

    /// The total of each day that has any, by start of day, with readings
    /// from iPhone and Watch counted once.
    private func dailyTotals(_ type: HKQuantityType, unit: HKUnit, from start: Date, to end: Date) async -> [Date: Double] {
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: type, predicate: HKQuery.predicateForSamples(withStart: start, end: end)),
            options: .cumulativeSum,
            anchorDate: start,
            intervalComponents: DateComponents(day: 1)
        )
        guard let collection = try? await descriptor.result(for: store) else { return [:] }
        var totals: [Date: Double] = [:]
        collection.enumerateStatistics(from: start, to: end) { statistics, _ in
            if let sum = statistics.sumQuantity()?.doubleValue(for: unit) {
                totals[statistics.startDate] = sum
            }
        }
        return totals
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

    /// The day's report on its own, for the notification after waking.
    func dailyAnalysis(now: Date, calendar: Calendar = .current) async throws -> DailyAnalysis {
        let health = HealthKitService.shared
        let startOfToday = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -30, to: startOfToday)!
        async let sleep = health.sleepSegments(from: start, to: now)
        async let heartRate = health.heartRatePerMinute(from: calendar.date(byAdding: .day, value: -14, to: startOfToday)!, to: now)
        async let hrv = health.hrvSamples(from: start, to: now, withHeartRate: false)
        async let restingHR = health.restingHRSamples(from: start, to: now)
        async let workouts = health.workouts(from: start, to: now)
        return try await DailyAnalysis.make(
            now: now, sleep: sleep, heartRate: heartRate, hrv: hrv, restingHR: restingHR, workouts: workouts,
            age: profile(now: now).age, calendar: calendar
        )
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
