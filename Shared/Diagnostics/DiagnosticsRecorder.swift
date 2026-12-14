import Foundation
import HealthKit
#if os(iOS)
import UIKit
#elseif os(watchOS)
import WatchKit
#endif

/// Hidden developer mode that logs every HRV sample HealthKit hands this app
/// and every background delivery callback, with timestamps. Read-only, uses
/// its own queries and never touches the stress score.
final class DiagnosticsRecorder: @unchecked Sendable { // HKHealthStore is thread-safe; state is in the actor
    static let shared = DiagnosticsRecorder()

    static let recordingKey = "diagnosticsRecording"
    static let unlockedKey = "diagnosticsUnlocked"
    /// Not in the iOS 18 SDK the CI builds with, so it is looked up by name at
    /// run time. The name follows HealthKit's pattern for every other type.
    static let rmssdIdentifier = "HKQuantityTypeIdentifierHeartRateVariabilityRMSSD"
    /// How far back to read when recording is switched on.
    static let backfillDays = 14
    /// A heart rate sample further than this from the HRV reading is not "nearest".
    static let heartRateWindow: TimeInterval = 15 * 60

    #if os(watchOS)
    static let deviceLabel = "Watch"
    /// Same as the production Watch app; watchOS caps it at hourly anyway.
    static let frequency = HKUpdateFrequency.hourly
    #else
    static let deviceLabel = "iPhone"
    /// Ask for the fastest wake-ups, to measure what iOS really delivers.
    static let frequency = HKUpdateFrequency.immediate
    #endif

    static var isRecording: Bool { UserDefaults.standard.bool(forKey: recordingKey) }

    let store = HKHealthStore()
    let data = DiagnosticsData(recordedOn: DiagnosticsRecorder.deviceLabel)

    let sdnnType = HKQuantityType(.heartRateVariabilitySDNN)
    let heartRateType = HKQuantityType(.heartRate)
    let restingType = HKQuantityType(.restingHeartRate)
    /// nil before iOS / watchOS 27, or if this OS does not know the type.
    let rmssdType: HKQuantityType?

    private static let milliseconds = HKUnit.secondUnit(with: .milli)
    private static let bpm = HKUnit.count().unitDivided(by: .minute())

    private let lock = NSLock()
    private var observersStarted = false
    private var pendingFirstCallback: Set<DiagnosticsMetric> = []

    private init() {
        if #available(iOS 27.0, watchOS 27.0, *) {
            rmssdType = HKQuantityType.quantityType(forIdentifier: HKQuantityTypeIdentifier(rawValue: Self.rmssdIdentifier))
        } else {
            rmssdType = nil
        }
    }

    enum RMSSDSupport: Equatable {
        case osTooOld
        case typeUnknown
        case typeExists
    }

    var rmssdSupport: RMSSDSupport {
        if #available(iOS 27.0, watchOS 27.0, *) {
            return rmssdType == nil ? .typeUnknown : .typeExists
        }
        return .osTooOld
    }

    static var osVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    func type(for metric: DiagnosticsMetric) -> HKQuantityType? {
        switch metric {
        case .sdnn: sdnnType
        case .rmssd: rmssdType
        case .restingHeartRate: restingType
        }
    }

    private var readTypes: [(name: String, type: HKObjectType)] {
        var types: [(name: String, type: HKObjectType)] = [(name: "HRV SDNN", type: sdnnType)]
        if let rmssdType { types.append((name: "HRV RMSSD", type: rmssdType)) }
        types.append((name: tr("Heart rate"), type: heartRateType))
        types.append((name: tr("Resting heart rate"), type: restingType))
        types.append((name: tr("Workouts"), type: HKObjectType.workoutType()))
        return types
    }

    // MARK: - Recording on / off

    /// Call at launch: background delivery relaunches the app and expects the
    /// observer queries to be set up again straight away.
    func startIfRecording() {
        guard Self.isRecording, HKHealthStore.isHealthDataAvailable(), !DemoLaunch.isEnabled else { return }
        startObservers()
    }

    func startRecording() async throws {
        try await store.requestAuthorization(toShare: [], read: Set(readTypes.map(\.type)))
        UserDefaults.standard.set(true, forKey: Self.recordingKey)
        await data.markRecordingStarted()
        startObservers()
        try await refreshAll()
    }

    func stopRecording() async {
        UserDefaults.standard.set(false, forKey: Self.recordingKey)
        #if os(iOS)
        // The iPhone app only asks for background delivery for this mode. On
        // the Watch the production app uses SDNN delivery too, so leave it.
        for metric in [DiagnosticsMetric.sdnn, .rmssd] {
            guard let type = type(for: metric) else { continue }
            // Notifications need SDNN delivery (PhoneNotifier.enabledKey).
            if metric == .sdnn, UserDefaults.standard.bool(forKey: "phoneNotifications.enabled") { continue }
            try? await store.disableBackgroundDelivery(for: type)
        }
        #endif
    }

    /// One observer per HRV type. Every callback is logged, even ones that
    /// bring nothing new or fail. Observers run until the app quits, but
    /// background delivery is asked for again on every start, because
    /// switching recording off on the iPhone turns it off.
    private func startObservers() {
        let types = [DiagnosticsMetric.sdnn, .rmssd].compactMap { metric in type(for: metric).map { (metric, $0) } }
        let isFirstStart: Bool = lock.withLock {
            guard !observersStarted else { return false }
            observersStarted = true
            pendingFirstCallback.formUnion(types.map(\.0))
            return true
        }

        for (metric, type) in types {
            if isFirstStart {
                let query = HKObserverQuery(sampleType: type, predicate: nil) { [self] _, completion, error in
                    let callbackTime = Date()
                    Task {
                        await self.handleCallback(metric: metric, callbackTime: callbackTime, error: error)
                        completion()
                    }
                }
                store.execute(query)
            }
            let requestedAt = Date()
            store.enableBackgroundDelivery(for: type, frequency: Self.frequency) { [self] success, error in
                let status = BackgroundDeliveryStatus(
                    metric: metric,
                    frequency: Self.frequency == .immediate ? "immediate" : "hourly",
                    requestedAt: requestedAt,
                    success: success,
                    error: error.map(Self.describe)
                )
                Task { await self.data.setBackgroundDelivery(status) }
            }
        }
    }

    private func consumeFirstCallback(_ metric: DiagnosticsMetric) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return pendingFirstCallback.remove(metric) != nil
    }

    // MARK: - Observer callbacks

    private func handleCallback(metric: DiagnosticsMetric, callbackTime: Date, error: Error?) async {
        // Queries started before recording was switched off keep firing until relaunch.
        guard Self.isRecording else { return }
        let appState = await Self.appState()
        var event = ObserverEvent(
            metric: metric,
            recordedOn: Self.deviceLabel,
            callbackTime: callbackTime,
            firstAfterLaunch: consumeFirstCallback(metric),
            appState: appState,
            protectedDataAvailable: await Self.protectedDataAvailable(),
            success: false,
            newSamples: 0
        )
        if let error {
            event.error = Self.describe(error)
            await data.append(event)
            return
        }
        event.processingStart = Date()
        do {
            let via: FirstSeenVia = appState == "background" ? .observerBackground : .observerForeground
            let added = try await collect(metric, via: via, appState: appState, callbackTime: callbackTime)
            event.success = true
            event.newSamples = added.count
            event.newestSampleEnd = added.map(\.end).max()
        } catch {
            event.error = Self.describe(error)
        }
        event.processingEnd = Date()
        await data.append(event)
    }

    // MARK: - Reading samples

    /// Reads everything new for every metric: the diagnostics screen's
    /// "Refresh now". Samples found this way carry no latency.
    func refreshAll() async throws {
        let appState = await Self.appState()
        for metric in DiagnosticsMetric.allCases where type(for: metric) != nil {
            _ = try await collect(metric, via: .manual, appState: appState, callbackTime: nil)
        }
        try await retryMissingContext()
        await data.markManualRefresh()
    }

    /// Runs an anchored query from the last anchor and stores samples not
    /// seen before. The first run for a metric reads the last 14 days as backfill.
    @discardableResult
    private func collect(_ metric: DiagnosticsMetric, via: FirstSeenVia, appState: String, callbackTime: Date?) async throws -> [DiagnosticsSample] {
        guard let type = type(for: metric) else { return [] }
        let anchor = await data.anchorData(for: metric).flatMap {
            try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: $0)
        }
        let isBackfill = anchor == nil
        let predicate = isBackfill
            ? HKQuery.predicateForSamples(withStart: Calendar.current.date(byAdding: .day, value: -Self.backfillDays, to: .now), end: nil)
            : nil
        let descriptor = HKAnchoredObjectQueryDescriptor(
            predicates: [.quantitySample(type: type, predicate: predicate)],
            anchor: anchor
        )
        let result = try await descriptor.result(for: store)
        let seen = Date()
        var samples = result.addedSamples.map {
            makeSample($0, metric: metric, firstSeen: seen, via: isBackfill ? .backfill : via,
                       appState: appState, callbackTime: callbackTime)
        }
        if metric != .restingHeartRate {
            await addContext(to: &samples)
        }
        let anchorData = try? NSKeyedArchiver.archivedData(withRootObject: result.newAnchor, requiringSecureCoding: true)
        return await data.insert(samples, metric: metric, anchor: anchorData)
    }

    private func makeSample(
        _ sample: HKQuantitySample,
        metric: DiagnosticsMetric,
        firstSeen: Date,
        via: FirstSeenVia,
        appState: String,
        callbackTime: Date?
    ) -> DiagnosticsSample {
        let unit = metric == .restingHeartRate ? Self.bpm : Self.milliseconds
        let compatible = sample.quantity.is(compatibleWith: unit)
        let revision = sample.sourceRevision
        let os = revision.operatingSystemVersion
        return DiagnosticsSample(
            id: sample.uuid,
            metric: metric,
            value: compatible ? sample.quantity.doubleValue(for: unit) : nil,
            unit: compatible ? unit.unitString : "\(sample.quantity)",
            start: sample.startDate,
            end: sample.endDate,
            sourceName: revision.source.name,
            sourceBundleID: revision.source.bundleIdentifier,
            sourceVersion: revision.version,
            productType: revision.productType,
            osVersion: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
            deviceName: sample.device?.name,
            deviceModel: sample.device?.model,
            deviceHardware: sample.device?.hardwareVersion,
            deviceSoftware: sample.device?.softwareVersion,
            deviceManufacturer: sample.device?.manufacturer,
            recordedOn: Self.deviceLabel,
            firstSeen: firstSeen,
            firstSeenVia: via,
            appState: appState,
            observerCallbackTime: callbackTime,
            processingTime: Date()
        )
    }

    // MARK: - Heart rate and workout context

    /// Heart rate may reach the iPhone later than the HRV sample, so readings
    /// from the last 2 days without a heart rate are looked up again.
    private func retryMissingContext() async throws {
        let cutoff = Date.now.addingTimeInterval(-2 * 86_400)
        var missing = await data.samples(where: { $0.metric != .restingHeartRate && $0.nearestHeartRate == nil && $0.start > cutoff })
        guard !missing.isEmpty else { return }
        await addContext(to: &missing)
        await data.update(missing)
    }

    private func addContext(to samples: inout [DiagnosticsSample]) async {
        guard !samples.isEmpty else { return }
        let calendar = Calendar.current
        let days = Dictionary(grouping: samples.indices) { calendar.startOfDay(for: samples[$0].start) }
        for (day, indices) in days {
            let mids = indices.map { samples[$0].midpoint }
            let from = mids.min()!.addingTimeInterval(-Self.heartRateWindow)
            let to = mids.max()!.addingTimeInterval(Self.heartRateWindow)
            let dayEnd = calendar.date(byAdding: .day, value: 1, to: day)!

            let beats = (try? await quantitySamples(heartRateType, from: from, to: to)) ?? []
            let beatTimes = beats.map { $0.startDate.addingTimeInterval($0.endDate.timeIntervalSince($0.startDate) / 2) }
            let resting = (try? await quantitySamples(restingType, from: day, to: dayEnd))?.last
            let workouts = (try? await self.workouts(from: day.addingTimeInterval(-3 * 3600), to: dayEnd)) ?? []

            for index in indices {
                let sample = samples[index]
                let mid = sample.midpoint
                if let nearest = Self.nearestIndex(in: beatTimes, to: mid),
                   abs(beatTimes[nearest].timeIntervalSince(mid)) <= Self.heartRateWindow {
                    samples[index].nearestHeartRate = beats[nearest].quantity.doubleValue(for: Self.bpm)
                    samples[index].heartRateTimeDifference = beatTimes[nearest].timeIntervalSince(mid)
                }
                samples[index].restingHeartRate = resting?.quantity.doubleValue(for: Self.bpm)
                samples[index].workoutActive = workouts.contains { $0.start <= sample.end && $0.end >= sample.start }
                if let lastEnd = workouts.map(\.end).filter({ $0 <= sample.start }).max(),
                   sample.start.timeIntervalSince(lastEnd) <= 3 * 3600 {
                    samples[index].minutesSinceWorkoutEnd = sample.start.timeIntervalSince(lastEnd) / 60
                }
                samples[index].contextComputedAt = Date()
            }
        }
    }

    /// Index of the time closest to `date` in sorted `times`.
    private static func nearestIndex(in times: [Date], to date: Date) -> Int? {
        guard !times.isEmpty else { return nil }
        var low = 0
        var high = times.count - 1
        while low < high {
            let mid = (low + high) / 2
            if times[mid] < date { low = mid + 1 } else { high = mid }
        }
        if low > 0, abs(times[low - 1].timeIntervalSince(date)) <= abs(times[low].timeIntervalSince(date)) {
            return low - 1
        }
        return low
    }

    // MARK: - Screen helpers

    func latest(_ type: HKQuantityType, unit: HKUnit? = nil) async throws -> (date: Date, value: Double)? {
        let samples = try await quantitySamples(type, from: .distantPast, to: .now, newestFirst: true, limit: 1)
        return samples.first.map { ($0.startDate, $0.quantity.doubleValue(for: unit ?? Self.bpm)) }
    }

    /// HealthKit never says whether read access was granted, only whether the
    /// permission sheet still needs to be shown for a type.
    func permissionRequestStatus() async -> [(name: String, status: String)] {
        var rows: [(name: String, status: String)] = []
        for (name, type) in readTypes {
            let status = (try? await store.statusForAuthorizationRequest(toShare: [], read: [type])) ?? .unknown
            let text = switch status {
            case .shouldRequest: tr("Not asked yet")
            case .unnecessary: tr("Asked. HealthKit hides whether reading is allowed.")
            default: tr("Unknown")
            }
            rows.append((name, text))
        }
        return rows
    }

    private func quantitySamples(
        _ type: HKQuantityType,
        from start: Date,
        to end: Date,
        newestFirst: Bool = false,
        limit: Int? = nil
    ) async throws -> [HKQuantitySample] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: type, predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.startDate, order: newestFirst ? .reverse : .forward)],
            limit: limit
        )
        return try await descriptor.result(for: store)
    }

    private func workouts(from start: Date, to end: Date) async throws -> [DateInterval] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let descriptor = HKSampleQueryDescriptor(predicates: [.workout(predicate)], sortDescriptors: [SortDescriptor(\.startDate)])
        return try await descriptor.result(for: store).map {
            DateInterval(start: $0.startDate, end: max($0.endDate, $0.startDate))
        }
    }

    // MARK: - App state

    @MainActor
    static func appState() -> String {
        #if os(iOS)
        switch UIApplication.shared.applicationState {
        case .active: return "active"
        case .inactive: return "inactive"
        case .background: return "background"
        @unknown default: return "unknown"
        }
        #elseif os(watchOS)
        switch WKApplication.shared().applicationState {
        case .active: return "active"
        case .inactive: return "inactive"
        case .background: return "background"
        @unknown default: return "unknown"
        }
        #else
        return "unknown"
        #endif
    }

    /// iPhone only: HealthKit's database is encrypted while the phone is locked.
    @MainActor
    static func protectedDataAvailable() -> Bool? {
        #if os(iOS)
        return UIApplication.shared.isProtectedDataAvailable
        #else
        return nil
        #endif
    }

    static func describe(_ error: Error) -> String {
        let error = error as NSError
        return "\(error.domain) \(error.code): \(error.localizedDescription)"
    }
}

/// On-disk log of samples and callbacks. Written after every change, with
/// protection that still allows writing in the background while locked.
actor DiagnosticsData {
    private var log: DiagnosticsLog
    private let url: URL
    /// False while log.json exists but could not be opened, for example after
    /// a restart before the first unlock. Nothing is saved until it opens, so
    /// a background wake-up never replaces the real log with an empty one.
    private var isLoaded: Bool

    static var directory: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Diagnostics", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Where the iPhone keeps the latest log sent from the Watch.
    static var watchLogURL: URL { directory.appendingPathComponent("watch-log.json") }

    init(recordedOn: String) {
        url = Self.directory.appendingPathComponent("log.json")
        if let saved = Self.read(url) {
            log = saved
            isLoaded = true
        } else {
            log = DiagnosticsLog(recordedOn: recordedOn)
            isLoaded = !FileManager.default.fileExists(atPath: url.path)
        }
    }

    static func read(_ url: URL) -> DiagnosticsLog? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(DiagnosticsLog.self, from: data)
    }

    func snapshot() -> DiagnosticsLog {
        loadIfNeeded()
        return log
    }

    func anchorData(for metric: DiagnosticsMetric) -> Data? {
        loadIfNeeded()
        return log.anchors[metric.rawValue]
    }

    func samples(where include: @Sendable (DiagnosticsSample) -> Bool) -> [DiagnosticsSample] {
        log.samples.values.filter(include)
    }

    /// Stores samples not seen before and returns them.
    func insert(_ samples: [DiagnosticsSample], metric: DiagnosticsMetric, anchor: Data?) -> [DiagnosticsSample] {
        let new = samples.filter { log.samples[$0.id] == nil }
        for sample in new { log.samples[sample.id] = sample }
        if let anchor { log.anchors[metric.rawValue] = anchor }
        save()
        return new
    }

    func update(_ samples: [DiagnosticsSample]) {
        for sample in samples where log.samples[sample.id] != nil { log.samples[sample.id] = sample }
        save()
    }

    func append(_ event: ObserverEvent) {
        log.events.append(event)
        if log.events.count > DiagnosticsLog.maxEvents {
            log.events.removeFirst(log.events.count - DiagnosticsLog.maxEvents)
        }
        save()
    }

    func setBackgroundDelivery(_ status: BackgroundDeliveryStatus) {
        log.backgroundDelivery.removeAll { $0.metric == status.metric }
        log.backgroundDelivery.append(status)
        save()
    }

    func markRecordingStarted() {
        if log.recordingSince == nil { log.recordingSince = .now }
        save()
    }

    func markManualRefresh() {
        log.lastManualRefresh = .now
        save()
    }

    /// Starts over: the next read backfills 14 days again.
    func clear() {
        log = DiagnosticsLog(recordedOn: log.recordedOn, recordingSince: DiagnosticsRecorder.isRecording ? .now : nil)
        isLoaded = true
        save()
    }

    /// A copy of the log for sending or sharing.
    func exportCopy() throws -> URL {
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostics-\(log.recordedOn.lowercased())-log.json")
        try JSONEncoder().encode(log).write(to: copy, options: .atomic)
        return copy
    }

    /// Opens a log.json that could not be read at launch, keeping anything
    /// recorded since. A file that reads but no longer decodes is set aside
    /// rather than kept blocking every save.
    private func loadIfNeeded() {
        guard !isLoaded else { return }
        guard let raw = try? Data(contentsOf: url) else { return }
        if let saved = try? JSONDecoder().decode(DiagnosticsLog.self, from: raw) {
            var merged = saved
            for (id, sample) in log.samples where merged.samples[id] == nil { merged.samples[id] = sample }
            merged.events = Array((merged.events + log.events).suffix(DiagnosticsLog.maxEvents))
            for status in log.backgroundDelivery {
                merged.backgroundDelivery.removeAll { $0.metric == status.metric }
                merged.backgroundDelivery.append(status)
            }
            merged.anchors.merge(log.anchors) { _, new in new }
            merged.recordingSince = merged.recordingSince ?? log.recordingSince
            merged.lastManualRefresh = log.lastManualRefresh ?? merged.lastManualRefresh
            log = merged
        } else {
            let aside = url.deletingLastPathComponent().appendingPathComponent("log-unreadable-\(Int(Date.now.timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: aside)
        }
        isLoaded = true
    }

    private func save() {
        loadIfNeeded()
        guard isLoaded, let data = try? JSONEncoder().encode(log) else { return }
        #if os(macOS)
        try? data.write(to: url, options: .atomic)
        #else
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #endif
    }
}

enum DiagnosticsTransfer {
    /// WatchConnectivity file metadata marking a Watch diagnostics log.
    static let kind = "diagnosticsLog"
}
