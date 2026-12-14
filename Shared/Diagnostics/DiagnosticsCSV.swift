import Foundation

/// CSV files for engineering analysis. Times are ISO 8601 with the device's
/// UTC offset; durations are in seconds.
enum DiagnosticsCSV {
    static let sampleColumns = [
        "timestamp", "metric", "value", "unit", "start", "end", "sample_uuid",
        "source", "source_bundle_id", "source_version", "product_type", "os_version",
        "device", "device_model", "device_hardware", "device_software", "device_manufacturer",
        "hr_nearest", "hr_time_difference", "resting_hr", "workout_active", "minutes_since_workout_end",
        "recorded_on", "first_seen_via", "app_state", "first_seen_time",
        "observer_callback_time", "processing_time",
        "sample_end_to_first_seen", "sample_end_to_callback", "callback_to_processing",
    ]

    static let eventColumns = [
        "observer_callback_time", "metric", "recorded_on", "first_after_launch", "app_state",
        "protected_data_available", "processing_start", "processing_time", "success", "error",
        "new_samples", "newest_sample_end", "sample_end_to_callback", "callback_to_processing", "sample_end_to_processing",
    ]

    static func samples(_ logs: [DiagnosticsLog]) -> String {
        let samples = logs.flatMap(\.samples.values).sorted { ($0.start, $0.recordedOn) < ($1.start, $1.recordedOn) }
        var lines = [sampleColumns.joined(separator: ",")]
        for s in samples {
            let fields: [String] = [
                time(s.start), s.metric.rawValue, number(s.value), s.unit, time(s.start), time(s.end), s.id.uuidString,
                s.sourceName, s.sourceBundleID, s.sourceVersion ?? "", s.productType ?? "", s.osVersion,
                s.deviceName ?? "", s.deviceModel ?? "", s.deviceHardware ?? "", s.deviceSoftware ?? "", s.deviceManufacturer ?? "",
                number(s.nearestHeartRate), number(s.heartRateTimeDifference), number(s.restingHeartRate),
                s.workoutActive.map { $0 ? "true" : "false" } ?? "", number(s.minutesSinceWorkoutEnd),
                s.recordedOn, s.firstSeenVia.rawValue, s.appState, time(s.firstSeen),
                time(s.observerCallbackTime), time(s.processingTime),
                s.firstSeenVia == .backfill ? "" : number(s.firstSeen.timeIntervalSince(s.end)),
                number(s.observerCallbackTime.map { $0.timeIntervalSince(s.end) }),
                number(interval(from: s.observerCallbackTime, to: s.processingTime)),
            ]
            lines.append(fields.map(escape).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func events(_ logs: [DiagnosticsLog]) -> String {
        let events = logs.flatMap(\.events).sorted { $0.callbackTime < $1.callbackTime }
        var lines = [eventColumns.joined(separator: ",")]
        for e in events {
            let fields: [String] = [
                time(e.callbackTime), e.metric.rawValue, e.recordedOn, e.firstAfterLaunch ? "true" : "false", e.appState,
                e.protectedDataAvailable.map { $0 ? "true" : "false" } ?? "",
                time(e.processingStart), time(e.processingEnd), e.success ? "true" : "false", e.error ?? "",
                "\(e.newSamples)", time(e.newestSampleEnd),
                number(e.sampleToCallback), number(e.callbackToProcessed), number(e.sampleToProcessed),
            ]
            lines.append(fields.map(escape).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func interval(from start: Date?, to end: Date?) -> Double? {
        guard let start, let end else { return nil }
        return end.timeIntervalSince(start)
    }

    static func fileStamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }

    private static let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = .current
        return formatter
    }()

    private static func time(_ date: Date?) -> String {
        date.map { formatter.string(from: $0) } ?? ""
    }

    private static func number(_ value: Double?) -> String {
        value.map { String(format: "%.3f", $0) } ?? ""
    }

    private static func escape(_ field: String) -> String {
        guard field.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
