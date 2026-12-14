import Foundation

// Real-device validation mode: records exactly what Apple Watch writes to
// HealthKit and when this app gets to see it. Engineering use only; nothing
// here feeds the stress score (StressCore is not touched).

enum DiagnosticsMetric: String, Codable, CaseIterable, Sendable {
    case sdnn = "hrv_sdnn"
    case rmssd = "hrv_rmssd"
    case restingHeartRate = "resting_hr"
}

/// How the app first got to see a sample.
enum FirstSeenVia: String, Codable, Sendable {
    /// Already in HealthKit when recording was switched on. No latency.
    case backfill
    /// Found by an HKObserverQuery callback while the app was in the background.
    case observerBackground = "observer_background"
    /// Found by an HKObserverQuery callback while the app was open.
    case observerForeground = "observer_foreground"
    /// Found by "Refresh now" or opening the diagnostics screen. No latency.
    case manual

    var isObserver: Bool { self == .observerBackground || self == .observerForeground }
}

/// One HealthKit sample, stored the first time this device's app saw it.
struct DiagnosticsSample: Codable, Identifiable, Sendable {
    var id: UUID
    var metric: DiagnosticsMetric
    var value: Double?
    var unit: String
    var start: Date
    var end: Date

    var sourceName: String
    var sourceBundleID: String
    var sourceVersion: String?
    var productType: String?
    var osVersion: String
    var deviceName: String?
    var deviceModel: String?
    var deviceHardware: String?
    var deviceSoftware: String?
    var deviceManufacturer: String?

    /// "iPhone" or "Watch": which app recorded this row.
    var recordedOn: String
    var firstSeen: Date
    var firstSeenVia: FirstSeenVia
    var appState: String
    var observerCallbackTime: Date?
    var processingTime: Date?

    // Context, HRV only. Filled in when first seen and retried later while missing.
    var nearestHeartRate: Double?
    /// Heart rate sample time minus HRV sample midpoint, in seconds.
    var heartRateTimeDifference: Double?
    var restingHeartRate: Double?
    var workoutActive: Bool?
    /// Minutes since the most recent workout ended, if one ended in the last 3 hours.
    var minutesSinceWorkoutEnd: Double?
    var contextComputedAt: Date?

    var midpoint: Date { start.addingTimeInterval(end.timeIntervalSince(start) / 2) }

    /// The iPhone and Watch logs hold the same sample under the same UUID, so
    /// a table showing both needs the device in its row identity.
    var rowID: String { "\(recordedOn)-\(id.uuidString)" }

    /// "42.3 ms", or HealthKit's own text if the unit was unexpected.
    var valueText: String {
        value.map { String(format: "%.1f %@", $0, unit) } ?? unit
    }
}

/// One HKObserverQuery callback and what the app did with it.
struct ObserverEvent: Codable, Identifiable, Sendable {
    var id = UUID()
    var metric: DiagnosticsMetric
    var recordedOn: String
    var callbackTime: Date
    /// HealthKit runs every observer query once right after it starts. When
    /// background delivery relaunches the app, that first run is the delivery.
    var firstAfterLaunch: Bool
    var appState: String
    /// iPhone only: false while the phone is locked and HealthKit is encrypted.
    var protectedDataAvailable: Bool?
    var processingStart: Date?
    var processingEnd: Date?
    var success: Bool
    var error: String?
    var newSamples: Int
    /// End date of the newest sample this callback delivered.
    var newestSampleEnd: Date?

    /// Newest sample end → observer callback, in seconds.
    var sampleToCallback: Double? { newestSampleEnd.map { callbackTime.timeIntervalSince($0) } }
    /// Observer callback → processing finished, in seconds.
    var callbackToProcessed: Double? { processingEnd.map { $0.timeIntervalSince(callbackTime) } }
    /// Newest sample end → processing finished, in seconds.
    var sampleToProcessed: Double? {
        guard let processingEnd, let newestSampleEnd else { return nil }
        return processingEnd.timeIntervalSince(newestSampleEnd)
    }
}

/// Result of asking HealthKit to wake the app for a type.
struct BackgroundDeliveryStatus: Codable, Sendable {
    var metric: DiagnosticsMetric
    var frequency: String
    var requestedAt: Date
    var success: Bool
    var error: String?
}

/// Everything the diagnostics mode keeps on disk, per device.
struct DiagnosticsLog: Codable, Sendable {
    var recordedOn: String
    var recordingSince: Date?
    var samples: [UUID: DiagnosticsSample] = [:]
    var events: [ObserverEvent] = []
    var backgroundDelivery: [BackgroundDeliveryStatus] = []
    var lastManualRefresh: Date?
    /// Archived HKQueryAnchor per metric, so each run only returns new samples.
    var anchors: [String: Data] = [:]

    static let maxEvents = 20_000
}

enum DiagnosticsStats {
    /// Linear-interpolated quantile of sorted values, q in 0...1.
    static func quantile(_ sorted: [Double], _ q: Double) -> Double? {
        guard !sorted.isEmpty else { return nil }
        let position = Double(sorted.count - 1) * q
        let lower = Int(position.rounded(.down))
        let upper = min(lower + 1, sorted.count - 1)
        let fraction = position - Double(lower)
        return sorted[lower] + (sorted[upper] - sorted[lower]) * fraction
    }

    struct Summary: Sendable {
        var count: Int
        var median: Double?
        var min: Double?
        var max: Double?
        var p25: Double?
        var p75: Double?

        init(_ values: [Double]) {
            let sorted = values.sorted()
            count = sorted.count
            median = DiagnosticsStats.quantile(sorted, 0.5)
            min = sorted.first
            max = sorted.last
            p25 = DiagnosticsStats.quantile(sorted, 0.25)
            p75 = DiagnosticsStats.quantile(sorted, 0.75)
        }
    }

    /// Seconds between consecutive sample start times.
    static func intervals(_ samples: [DiagnosticsSample]) -> [Double] {
        let starts = samples.map(\.start).sorted()
        return zip(starts.dropFirst(), starts).map { $0.timeIntervalSince($1) }
    }
}

struct DayCount: Hashable, Sendable {
    var day: Date
    var count: Int
}

/// Per-metric frequency numbers for the screen.
struct MetricReport: Sendable {
    var metric: DiagnosticsMetric
    var samples: [DiagnosticsSample]
    var today: [DiagnosticsSample]
    var perDay: [DayCount]
    var intervals: DiagnosticsStats.Summary
    var todayIntervals: DiagnosticsStats.Summary
    var latest: DiagnosticsSample?

    init(metric: DiagnosticsMetric, log: DiagnosticsLog, now: Date = .now, calendar: Calendar = .current) {
        self.metric = metric
        samples = log.samples.values.filter { $0.metric == metric }.sorted { $0.start < $1.start }
        let startOfToday = calendar.startOfDay(for: now)
        today = samples.filter { $0.start >= startOfToday }
        latest = samples.last
        intervals = DiagnosticsStats.Summary(DiagnosticsStats.intervals(samples))
        todayIntervals = DiagnosticsStats.Summary(DiagnosticsStats.intervals(today))
        let grouped = Dictionary(grouping: samples) { calendar.startOfDay(for: $0.start) }
        perDay = grouped.map { DayCount(day: $0.key, count: $0.value.count) }.sorted { $0.day > $1.day }
    }
}

/// Latency numbers from observer callbacks and first-seen times.
struct LatencyReport: Sendable {
    var lastCallback: ObserverEvent?
    var lastSuccess: ObserverEvent?
    var callbacks: Int
    var failures: Int
    /// Callbacks that brought at least one new sample.
    var withNewSamples: Int
    var sampleToCallback: DiagnosticsStats.Summary
    var callbackToProcessed: DiagnosticsStats.Summary
    var sampleToProcessed: DiagnosticsStats.Summary
    /// Seconds between consecutive observer callbacks.
    var callbackIntervals: DiagnosticsStats.Summary
    /// This device's first sight of a sample, found by an observer, minus the
    /// sample's end date. An upper bound for "written on Watch → visible here".
    var firstSeenDelay: DiagnosticsStats.Summary

    init(log: DiagnosticsLog, metrics: Set<DiagnosticsMetric> = [.sdnn, .rmssd]) {
        let events = log.events.filter { metrics.contains($0.metric) }
        lastCallback = events.last
        lastSuccess = events.last { $0.success }
        callbacks = events.count
        failures = events.filter { !$0.success }.count
        let delivering = events.filter { $0.success && $0.newSamples > 0 }
        withNewSamples = delivering.count
        sampleToCallback = DiagnosticsStats.Summary(delivering.compactMap(\.sampleToCallback))
        callbackToProcessed = DiagnosticsStats.Summary(events.compactMap(\.callbackToProcessed))
        sampleToProcessed = DiagnosticsStats.Summary(delivering.compactMap(\.sampleToProcessed))
        let times = events.map(\.callbackTime).sorted()
        callbackIntervals = DiagnosticsStats.Summary(zip(times.dropFirst(), times).map { $0.timeIntervalSince($1) })
        firstSeenDelay = DiagnosticsStats.Summary(log.samples.values
            .filter { metrics.contains($0.metric) && $0.firstSeenVia.isObserver }
            .map { $0.firstSeen.timeIntervalSince($0.end) })
    }
}

/// Watch first sight → iPhone first sight for the same sample, when a Watch
/// log has been sent to the iPhone. Only samples both apps found through an
/// observer count, and each side is still limited by when its app was woken.
struct CrossDeviceReport: Sendable {
    var matched: Int
    var phoneMinusWatch: DiagnosticsStats.Summary

    init(phone: DiagnosticsLog, watch: DiagnosticsLog) {
        var watchByKey: [String: DiagnosticsSample] = [:]
        for sample in watch.samples.values { watchByKey[Self.key(sample)] = sample }
        var differences: [Double] = []
        for sample in phone.samples.values where sample.firstSeenVia.isObserver {
            let other = watch.samples[sample.id] ?? watchByKey[Self.key(sample)]
            guard let other, other.firstSeenVia.isObserver else { continue }
            differences.append(sample.firstSeen.timeIntervalSince(other.firstSeen))
        }
        matched = differences.count
        phoneMinusWatch = DiagnosticsStats.Summary(differences)
    }

    /// Fallback match in case sync gives the copy a new UUID.
    private static func key(_ sample: DiagnosticsSample) -> String {
        "\(sample.metric.rawValue)|\(Int(sample.start.timeIntervalSince1970))|\(sample.value.map { String(format: "%.3f", $0) } ?? "-")"
    }
}
