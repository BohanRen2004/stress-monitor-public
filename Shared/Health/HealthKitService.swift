import Foundation
import HealthKit
import StressCore

/// One store for the whole app, as Apple recommends, shared by every service.
enum HealthStore {
    static let shared = HKHealthStore()
}

/// Thin async wrapper around HealthKit. Read-only: the app never writes data.
/// ("Measure now" on the Watch runs a workout session, which it discards.)
final class HealthKitService: @unchecked Sendable { // HKHealthStore is thread-safe; `observer` is guarded by `lock`
    enum ServiceError: LocalizedError {
        case unavailable

        var errorDescription: String? {
            tr("This device has no health data.")
        }
    }

    static let shared = HealthKitService()

    private let store = HealthStore.shared

    private let hrvType = HKQuantityType(.heartRateVariabilitySDNN)
    private let heartRateType = HKQuantityType(.heartRate)
    private let restingHRType = HKQuantityType(.restingHeartRate)
    private let sleepType = HKCategoryType(.sleepAnalysis)

    private static let milliseconds = HKUnit.secondUnit(with: .milli)
    private static let bpm = HKUnit.count().unitDivided(by: .minute())
    /// Keeps each OR-predicate small enough for HealthKit to plan efficiently.
    private static let windowsPerQuery = 100

    private let lock = NSLock()
    private var observer: HKObserverQuery?
    /// The last authorization request, so requests from different screens run
    /// one after another instead of racing for the permission sheet.
    private var lastAuthorization: Task<Void, Never>?

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    /// What the stress score needs; the Watch app asks for nothing else.
    /// Sleep is on the list because readings taken asleep are not scored.
    var stressReadTypes: Set<HKObjectType> {
        [hrvType, heartRateType, restingHRType, HKObjectType.workoutType(), sleepType]
    }

    /// Steps and time in daylight for the Watch's Today cards. Asked for only
    /// while the app is on screen, and never needed for the stress score.
    var activityReadTypes: Set<HKObjectType> {
        [HKQuantityType(.stepCount), HKQuantityType(.timeInDaylight)]
    }

    /// Shows the Health permission sheet the first time. HealthKit never tells
    /// an app whether read access was denied; denied types just return no data.
    ///
    /// - Parameter additional: Extra types to ask for in the same sheet, so the
    ///   iPhone asks once instead of once per tab.
    func requestAuthorization(additional: Set<HKObjectType> = []) async throws {
        guard isAvailable else { throw ServiceError.unavailable }
        let types = stressReadTypes.union(additional)
        let task: Task<Void, Error> = lock.withLock {
            let previous = lastAuthorization
            let task = Task { [store] in
                await previous?.value
                try await store.requestAuthorization(toShare: [], read: types)
            }
            lastAuthorization = Task { _ = await task.result }
            return task
        }
        try await task.value
    }

    /// True when asking would show the permission sheet, which only works
    /// while the app is in the foreground.
    func needsAuthorizationRequest() async -> Bool {
        guard isAvailable else { return false }
        let status = try? await store.statusForAuthorizationRequest(toShare: [], read: stressReadTypes)
        return status != .unnecessary
    }

    /// HRV readings, each with the average heart rate recorded while it was taken.
    /// Pass `withHeartRate: false` to skip the heart rate query, e.g. for long
    /// history on the Watch where it costs battery and adds little.
    func hrvSamples(from start: Date, to end: Date, withHeartRate: Bool = true) async throws -> [HRVSample] {
        try await hrvSamples(matching: HKQuery.predicateForSamples(withStart: start, end: end), withHeartRate: withHeartRate)
    }

    /// HRV readings inside any of `windows`, e.g. around ECG recordings.
    func hrvSamples(in windows: [DateInterval]) async throws -> [HRVSample] {
        var readings: [HRVSample] = []
        for predicate in Self.orPredicates(for: windows) {
            readings += try await hrvSamples(matching: predicate)
        }
        return readings.sorted { $0.date < $1.date }
    }

    func restingHRSamples(from start: Date, to end: Date) async throws -> [RestingHRSample] {
        try await quantitySamples(restingHRType, from: start, to: end).map {
            RestingHRSample(date: $0.startDate, bpm: $0.quantity.doubleValue(for: Self.bpm))
        }
    }

    /// Sleep as Health recorded it, stages included. This is how the app tells
    /// readings taken asleep from readings taken awake, so it never has to
    /// guess from the time of day.
    func sleepSegments(from start: Date, to end: Date) async throws -> [SleepSegment] {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: sleepType, predicate: HKQuery.predicateForSamples(withStart: start, end: end))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        return try await descriptor.result(for: store).compactMap { sample in
            guard let stage = Self.sleepStage(sample.value) else { return nil }
            return SleepSegment(start: sample.startDate, end: sample.endDate, stage: stage)
        }
    }

    /// The total of a cumulative type such as steps, with readings from
    /// iPhone and Watch counted once. Zero when there is no data or no access.
    func total(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit, from start: Date, to end: Date) async throws -> Double {
        let type = HKQuantityType(identifier)
        let descriptor = HKStatisticsQueryDescriptor(
            predicate: .quantitySample(type: type, predicate: HKQuery.predicateForSamples(withStart: start, end: end)),
            options: .cumulativeSum
        )
        return try await descriptor.result(for: store)?.sumQuantity()?.doubleValue(for: unit) ?? 0
    }

    func latestHeartRate(since start: Date) async throws -> (date: Date, bpm: Double)? {
        let samples = try await quantitySamples(heartRateType, from: start, to: .now, newestFirst: true, limit: 1)
        return samples.first.map { ($0.startDate, $0.quantity.doubleValue(for: Self.bpm)) }
    }

    /// Heart rate averaged per minute. During a workout, and all day on newer
    /// watches, there is a reading every few seconds: two weeks of those are
    /// hundreds of thousands, and the load needs no finer than a minute.
    func heartRatePerMinute(from start: Date, to end: Date) async throws -> [HeartRateSample] {
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: heartRateType, predicate: HKQuery.predicateForSamples(withStart: start, end: end)),
            options: .discreteAverage,
            anchorDate: start,
            intervalComponents: DateComponents(minute: 1)
        )
        do {
            return try await descriptor.result(for: store).statistics().compactMap { minute in
                minute.averageQuantity().map { HeartRateSample(date: minute.startDate, bpm: $0.doubleValue(for: Self.bpm)) }
            }
        } catch let error as HKError where error.code == .errorNoData {
            return []
        }
    }

    func workouts(from start: Date, to end: Date) async throws -> [DateInterval] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(predicate)],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        return try await descriptor.result(for: store).map {
            DateInterval(start: $0.startDate, end: max($0.endDate, $0.startDate))
        }
    }

    /// Calls `onUpdate` whenever HealthKit stores new HRV readings, including
    /// in the background. watchOS decides the real cadence (at most hourly
    /// for HRV); this needs the HealthKit background delivery entitlement.
    /// Call it after authorization; later calls do nothing while the query runs.
    func observeHRV(onUpdate: @escaping @Sendable () async -> Void) {
        let query = HKObserverQuery(sampleType: hrvType, predicate: nil) { [weak self] failed, completion, error in
            guard error == nil else {
                // A query that reports an error (e.g. the Watch was locked when
                // HealthKit woke the app) delivers nothing more. Drop it so the
                // next refresh starts a new one instead of waiting for a relaunch.
                self?.forget(failed)
                completion()
                return
            }
            Task {
                await onUpdate()
                completion()
            }
        }
        let isNew: Bool = lock.withLock {
            guard observer == nil else { return false }
            observer = query
            return true
        }
        guard isNew else { return }
        store.execute(query)
        requestHRVBackgroundDelivery(.hourly)
    }

    /// How often HealthKit may wake the app for new HRV readings. An upper
    /// limit, not a promise: watchOS caps HRV at hourly whatever is asked, and
    /// iOS wakes the app less often when it has used up its background time.
    func requestHRVBackgroundDelivery(_ frequency: HKUpdateFrequency) {
        store.enableBackgroundDelivery(for: hrvType, frequency: frequency) { _, _ in }
    }

    private func forget(_ query: HKObserverQuery) {
        let wasCurrent: Bool = lock.withLock {
            guard observer === query else { return false }
            observer = nil
            return true
        }
        if wasCurrent { store.stop(query) }
    }

    private func hrvSamples(matching predicate: NSPredicate, withHeartRate: Bool = true) async throws -> [HRVSample] {
        let readings = try await quantitySamples(hrvType, predicate: predicate).map {
            // Keep the real length: one minute on older watches, five on watchOS 27.
            HRVSample(date: $0.startDate, sdnnMs: $0.quantity.doubleValue(for: Self.milliseconds),
                      duration: $0.endDate.timeIntervalSince($0.startDate))
        }
        guard withHeartRate, !readings.isEmpty else { return readings }
        // Only fetch heart rate from a minute before each reading to a minute after it.
        var beats: [HeartRateSample] = []
        for windowPredicate in Self.orPredicates(for: HRVSample.heartRateWindows(for: readings)) {
            beats += try await quantitySamples(heartRateType, predicate: windowPredicate).map {
                HeartRateSample(date: $0.startDate, bpm: $0.quantity.doubleValue(for: Self.bpm))
            }
        }
        return HRVSample.attachingHeartRate(to: readings, from: beats)
    }

    private static func orPredicates(for windows: [DateInterval]) -> [NSPredicate] {
        stride(from: 0, to: windows.count, by: windowsPerQuery).map { offset in
            NSCompoundPredicate(orPredicateWithSubpredicates: windows[offset..<min(offset + windowsPerQuery, windows.count)].map {
                HKQuery.predicateForSamples(withStart: $0.start, end: $0.end)
            })
        }
    }

    private static func sleepStage(_ value: Int) -> SleepStage? {
        switch HKCategoryValueSleepAnalysis(rawValue: value) {
        case .inBed: .inBed
        case .awake: .awake
        case .asleepCore: .core
        case .asleepDeep: .deep
        case .asleepREM: .rem
        case .asleepUnspecified: .asleepUnspecified
        default: nil
        }
    }

    private func quantitySamples(
        _ type: HKQuantityType,
        from start: Date,
        to end: Date,
        newestFirst: Bool = false,
        limit: Int? = nil
    ) async throws -> [HKQuantitySample] {
        try await quantitySamples(
            type,
            predicate: HKQuery.predicateForSamples(withStart: start, end: end),
            newestFirst: newestFirst,
            limit: limit
        )
    }

    private func quantitySamples(
        _ type: HKQuantityType,
        predicate: NSPredicate,
        newestFirst: Bool = false,
        limit: Int? = nil
    ) async throws -> [HKQuantitySample] {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: type, predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.startDate, order: newestFirst ? .reverse : .forward)],
            limit: limit
        )
        return try await descriptor.result(for: store)
    }
}

extension Error {
    /// HealthKit refuses queries while the device is locked (e.g. a background
    /// wake with the Watch off the wrist). That is not worth showing as an error.
    var isHealthDataLocked: Bool {
        (self as? HKError)?.code == .errorDatabaseInaccessible
    }
}
