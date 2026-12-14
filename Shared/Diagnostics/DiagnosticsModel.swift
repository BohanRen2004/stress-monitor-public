import Foundation
import HealthKit
import Observation

/// Drives the hidden diagnostics screens on iPhone and Watch.
@MainActor
@Observable
final class DiagnosticsModel {
    private(set) var log = DiagnosticsLog(recordedOn: DiagnosticsRecorder.deviceLabel)
    /// iPhone only: the last log the Watch sent over.
    private(set) var watchLog: DiagnosticsLog?
    private(set) var latestHeartRate: (date: Date, value: Double)?
    private(set) var latestRestingHR: (date: Date, value: Double)?
    private(set) var permissions: [(name: String, status: String)] = []
    private(set) var isRecording = DiagnosticsRecorder.isRecording
    private(set) var isBusy = false
    private(set) var message: String?
    private(set) var loadedAt: Date?
    /// Demo data's fixed "now"; nil for real data.
    private(set) var demoClock: Date?

    var now: Date { demoClock ?? .now }

    let recorder = DiagnosticsRecorder.shared

    func report(_ metric: DiagnosticsMetric) -> MetricReport { MetricReport(metric: metric, log: log, now: now) }
    var latency: LatencyReport { LatencyReport(log: log) }
    var crossDevice: CrossDeviceReport? { watchLog.map { CrossDeviceReport(phone: log, watch: $0) } }

    /// Newest first, for the raw table.
    var rows: [DiagnosticsSample] {
        let all = Array(log.samples.values) + (watchLog.map { Array($0.samples.values) } ?? [])
        return all.sorted { $0.start > $1.start }
    }

    func load() async {
        guard HKHealthStore.isHealthDataAvailable() else {
            message = tr("Health data is not available on this device.")
            return
        }
        isBusy = true
        defer { isBusy = false }
        isRecording = DiagnosticsRecorder.isRecording
        if isRecording {
            do {
                try await recorder.refreshAll()
                message = nil
            } catch {
                message = DiagnosticsRecorder.describe(error)
            }
        }
        latestHeartRate = try? await recorder.latest(recorder.heartRateType)
        latestRestingHR = try? await recorder.latest(recorder.restingType)
        permissions = await recorder.permissionRequestStatus()
        log = await recorder.data.snapshot()
        watchLog = DiagnosticsData.read(DiagnosticsData.watchLogURL)
        loadedAt = .now
    }

    #if DEBUG
    /// Made-up logs for the Simulator, where there is no Watch and HealthKit
    /// can't be granted without tapping the permission sheet.
    func loadDemo() {
        let now = DemoData.clock()
        log = DiagnosticsDemo.phoneLog(now: now)
        watchLog = DiagnosticsRecorder.deviceLabel == "iPhone" ? DiagnosticsDemo.watchLog(phone: log) : nil
        if DiagnosticsRecorder.deviceLabel == "Watch" { log = DiagnosticsDemo.watchLog(phone: log) }
        demoClock = now
        latestHeartRate = (now.addingTimeInterval(-4 * 60), 72)
        latestRestingHR = (now.addingTimeInterval(-8 * 3600), 58)
        permissions = [("HRV SDNN", tr("Asked. HealthKit hides whether reading is allowed.")),
                       (tr("Heart rate"), tr("Asked. HealthKit hides whether reading is allowed."))]
        isRecording = true
        message = tr("Demo data")
        loadedAt = now
    }
    #endif

    func setRecording(_ on: Bool) async {
        isBusy = true
        do {
            if on {
                try await recorder.startRecording()
            } else {
                await recorder.stopRecording()
            }
            message = nil
        } catch {
            message = DiagnosticsRecorder.describe(error)
        }
        isRecording = DiagnosticsRecorder.isRecording
        isBusy = false
        await load()
    }

    func clear() async {
        await recorder.data.clear()
        try? FileManager.default.removeItem(at: DiagnosticsData.watchLogURL)
        await load()
    }

    /// Writes the CSV files for sharing and returns their locations.
    func exportCSV() -> [URL] {
        let logs = [log] + (watchLog.map { [$0] } ?? [])
        let stamp = DiagnosticsCSV.fileStamp(.now)
        let folder = FileManager.default.temporaryDirectory
        let samples = folder.appendingPathComponent("stressmonitor-hrv-samples-\(stamp).csv")
        let events = folder.appendingPathComponent("stressmonitor-observer-events-\(stamp).csv")
        do {
            try DiagnosticsCSV.samples(logs).write(to: samples, atomically: true, encoding: .utf8)
            try DiagnosticsCSV.events(logs).write(to: events, atomically: true, encoding: .utf8)
            return [samples, events]
        } catch {
            message = DiagnosticsRecorder.describe(error)
            return []
        }
    }

    /// A copy of this device's raw log, for sending from the Watch.
    func exportLog() async -> URL? {
        #if DEBUG
        if demoClock != nil {
            // Simulator test: send the demo log instead of the (empty) real one.
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent("diagnostics-demo-log.json")
            return (try? JSONEncoder().encode(log).write(to: copy, options: .atomic)).map { copy }
        }
        #endif
        return try? await recorder.data.exportCopy()
    }

    func setMessage(_ text: String?) { message = text }
}

/// Short human durations for the diagnostics screens: "42 s", "12 min", "2.5 h".
func diagnosticsDuration(_ seconds: Double?) -> String {
    guard let seconds else { return "–" }
    let sign = seconds < 0 ? "-" : ""
    let value = abs(seconds)
    if value < 60 { return sign + tr("%@ s", "\(Int(value.rounded()))") }
    if value < 3600 { return sign + tr("%@ min", String(format: "%.1f", value / 60)) }
    return sign + tr("%@ h", String(format: "%.1f", value / 3600))
}

func diagnosticsTime(_ date: Date?) -> String {
    guard let date else { return "–" }
    return date.formatted(.dateTime.month().day().hour().minute().second())
}
