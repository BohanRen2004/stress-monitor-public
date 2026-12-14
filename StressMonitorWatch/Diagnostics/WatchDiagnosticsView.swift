import SwiftUI
import WatchConnectivity

/// Hidden developer screen on the Watch (long-press "Checked Health").
/// Records the Watch's own view of HealthKit; the full table and CSV export
/// are on the iPhone after "Send to iPhone".
struct WatchDiagnosticsView: View {
    @State private var model = DiagnosticsModel()
    @State private var sendResult: String?
    @AppStorage(PhoneSync.lastSendKey) private var lastSend = ""

    var body: some View {
        List {
            Section {
                Toggle(tr("Record diagnostics"), isOn: Binding(
                    get: { model.isRecording },
                    set: { on in Task { await model.setRecording(on) } }
                ))
                .disabled(model.isBusy)
                if let message = model.message {
                    Text(verbatim: message).font(.caption2).foregroundStyle(.red)
                }
            }

            metric("HRV SDNN", model.report(.sdnn), available: nil)
            metric("HRV RMSSD", model.report(.rmssd), available: rmssdAvailable)

            Section(tr("Heart rate")) {
                Line(tr("Latest"), model.latestHeartRate.map { tr("%@ bpm", "\(Int($0.value.rounded()))") + " · " + diagnosticsTime($0.date) } ?? "–")
                Line(tr("Resting heart rate"), model.latestRestingHR.map { tr("%@ bpm", "\(Int($0.value.rounded()))") } ?? "–")
            }

            let latency = model.latency
            Section(tr("Background delivery")) {
                Line(tr("Last callback"), diagnosticsTime(latency.lastCallback?.callbackTime))
                Line(tr("Last successful processing"), diagnosticsTime(latency.lastSuccess?.processingEnd))
                Line(tr("Observed latency"), diagnosticsDuration(latency.sampleToProcessed.median))
                Line(tr("Time between callbacks"), diagnosticsDuration(latency.callbackIntervals.median))
                Line(tr("Callbacks"), "\(latency.callbacks) / \(latency.failures)")
            }

            Section {
                Button(tr("Send to iPhone")) { Task { await send() } }
                if let sendResult {
                    Text(verbatim: sendResult).font(.caption2).foregroundStyle(.secondary)
                }
                if !lastSend.isEmpty {
                    Line(tr("Last transfer"), lastSend)
                }
                Button(tr("Refresh")) { Task { await model.load() } }
            } footer: {
                Text(tr("watchOS %@", DiagnosticsRecorder.osVersion))
            }
        }
        .navigationTitle(tr("Diagnostics"))
        .task {
            #if DEBUG
            if DemoLaunch.usesDemoDiagnostics {
                model.loadDemo()
                if DemoLaunch.sendsLog { await sendWhenActivated() }
                return
            }
            #endif
            await model.load()
        }
    }

    private var rmssdAvailable: String {
        switch model.recorder.rmssdSupport {
        case .osTooOld: tr("No (needs watchOS 27)")
        case .typeUnknown: tr("No (type unknown on this watchOS)")
        case .typeExists: model.report(.rmssd).samples.isEmpty ? tr("Type exists, no samples yet") : tr("Yes")
        }
    }

    private func metric(_ title: String, _ report: MetricReport, available: String?) -> some View {
        Section {
            if let available { Line(tr("Available"), available) }
            Line(tr("Latest"), report.latest.map { $0.valueText + " · " + diagnosticsTime($0.start) } ?? "–")
            Line(tr("Samples today"), "\(report.today.count)")
            Line(tr("Median interval today"), diagnosticsDuration(report.todayIntervals.median))
            Line(tr("Last updated"), diagnosticsTime(report.latest?.firstSeen))
        } header: {
            Text(verbatim: title)
        }
    }

    #if DEBUG
    /// Simulator test: WCSession was activated at launch and needs a moment.
    /// The outcome goes to the top of the screen and to Documents/send-result.txt
    /// for the workflow to read.
    private func sendWhenActivated() async {
        for _ in 0..<40 where WCSession.default.activationState != .activated {
            try? await Task.sleep(for: .milliseconds(250))
        }
        // Paired Simulators take a while to see each other's app.
        for _ in 0..<120 where !WCSession.default.isReachable {
            try? await Task.sleep(for: .milliseconds(500))
        }
        lastSend = ""
        await send()
        // Wait for WatchConnectivity to say how the transfer ended.
        for _ in 0..<240 where lastSend.isEmpty {
            try? await Task.sleep(for: .milliseconds(500))
        }
        let session = WCSession.default
        let result = "\(sendResult ?? "") (activation \(session.activationState.rawValue), companion installed \(session.isCompanionAppInstalled), reachable \(session.isReachable), transfer: \(lastSend.isEmpty ? "no completion within 120 s" : lastSend))"
        model.setMessage(result)
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("send-result.txt")
        try? result.write(to: url, atomically: true, encoding: .utf8)
    }
    #endif

    /// Sends a copy of the Watch log to the iPhone, which merges it into its
    /// raw table and CSV export and compares first-seen times.
    private func send() async {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated else {
            sendResult = tr("iPhone app not reachable.")
            return
        }
        guard let url = await model.exportLog() else {
            sendResult = tr("Could not write the log.")
            return
        }
        session.transferFile(url, metadata: ["kind": DiagnosticsTransfer.kind])
        sendResult = tr("Queued. Open Diagnostics on iPhone in a minute.")
    }
}

private struct Line: View {
    let title: String
    let value: String

    init(_ title: String, _ value: String) {
        self.title = title
        self.value = value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: title).font(.caption2).foregroundStyle(.secondary)
            Text(verbatim: value).font(.footnote).monospacedDigit()
        }
    }
}
