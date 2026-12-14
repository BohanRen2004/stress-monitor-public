import SwiftUI

/// Hidden developer screen (Settings > tap Version 7 times). Shows what Apple
/// Watch really writes to HealthKit and when this app gets to see it.
struct DiagnosticsView: View {
    @State private var model = DiagnosticsModel()
    @State private var exported: [URL] = []
    @State private var demoPage = DemoLaunch.opensDiagnostics ? DemoLaunch.diagnosticsPage : nil
    @State private var scrolled = false

    var body: some View {
        ScrollViewReader { proxy in
            form
                .task {
                    #if DEBUG
                    if DemoLaunch.usesDemoDiagnostics {
                        model.loadDemo()
                    } else {
                        await model.load()
                    }
                    if DemoLaunch.opensDiagnostics, !scrolled, let target = DemoLaunch.scrollTarget {
                        scrolled = true
                        try? await Task.sleep(for: .milliseconds(500))
                        proxy.scrollTo(target, anchor: .top)
                    }
                    #else
                    await model.load()
                    #endif
                }
        }
        // Screenshot runs open a page inside diagnostics directly.
        .navigationDestination(isPresented: Binding(get: { demoPage == "raw" }, set: { if !$0 { demoPage = nil } })) {
            RawSamplesView(rows: model.rows)
        }
        .navigationDestination(isPresented: Binding(get: { demoPage == "callbacks" }, set: { if !$0 { demoPage = nil } })) {
            ObserverEventsView(events: model.log.events.reversed())
        }
    }

    private var form: some View {
        Form {
            recordingSection
            MetricSection(title: "HRV SDNN", report: model.report(.sdnn), now: model.now).id("sdnn")
            rmssdSection.id("rmssd")
            heartRateSection
            backgroundSection.id("background")
            syncSection.id("sync")
            permissionsSection.id("permissions")
            Section {
                NavigationLink(tr("Raw samples (%@)", "\(model.rows.count)")) {
                    RawSamplesView(rows: model.rows)
                }
                NavigationLink(tr("Observer callbacks (%@)", "\(model.log.events.count)")) {
                    ObserverEventsView(events: model.log.events.reversed())
                }
            }
        }
        .navigationTitle(tr("Diagnostics"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if model.isBusy {
                    ProgressView()
                } else {
                    Button(tr("Refresh"), systemImage: "arrow.clockwise") { Task { await model.load() } }
                        .disabled(DemoLaunch.usesDemoDiagnostics)
                        .accessibilityIdentifier("diagnosticsRefresh")
                }
            }
        }
        .monospacedDigit()
    }

    // MARK: Recording

    private var recordingSection: some View {
        Section {
            Toggle(tr("Record diagnostics"), isOn: Binding(
                get: { model.isRecording },
                set: { on in Task { await model.setRecording(on) } }
            ))
            .disabled(model.isBusy)
            Row(tr("Recording since"), diagnosticsTime(model.log.recordingSince))
            Row(tr("Last manual refresh"), diagnosticsTime(model.log.lastManualRefresh))
            if let message = model.message {
                Text(message).font(.footnote).foregroundStyle(.red)
            }
            Button(tr("Prepare CSV export")) { exported = model.exportCSV() }
            if !exported.isEmpty {
                ShareLink(items: exported) {
                    Label(tr("Share %@ CSV files", "\(exported.count)"), systemImage: "square.and.arrow.up")
                }
            }
            Button(tr("Clear log"), role: .destructive) { Task { await model.clear() } }
        } footer: {
            Text(tr("For real-device validation only. Nothing here changes the stress score. Samples already in Health from the last 14 days are read as backfill and have no latency."))
        }
    }

    // MARK: RMSSD

    /// RMSSD is kept completely apart from SDNN: own section, own numbers.
    private var rmssdSection: some View {
        let report = model.report(.rmssd)
        let available: String
        let note: String?
        switch model.recorder.rmssdSupport {
        case .osTooOld:
            available = tr("No")
            note = tr("Needs iOS 27. This iPhone runs iOS %@.", DiagnosticsRecorder.osVersion)
        case .typeUnknown:
            available = tr("No")
            note = tr("HealthKit on this iOS version does not know the RMSSD type.")
        case .typeExists where report.samples.isEmpty:
            available = tr("Type exists, no samples yet")
            note = tr("No RMSSD sample has reached this app. If this stays empty for days, the Watch is not writing RMSSD to Health, or reading it is not allowed.")
        case .typeExists:
            available = tr("Yes")
            note = nil
        }
        return MetricSection(title: "HRV RMSSD", report: report, now: model.now, available: available, note: note)
    }

    // MARK: Heart rate

    private var heartRateSection: some View {
        Section(tr("Heart rate")) {
            Row(tr("Latest"), model.latestHeartRate.map {
                tr("%@ bpm", "\(Int($0.value.rounded()))") + " · " + diagnosticsTime($0.date)
            } ?? "–")
            Row(tr("Resting heart rate"), model.latestRestingHR.map {
                tr("%@ bpm", "\(Int($0.value.rounded()))") + " · " + diagnosticsTime($0.date)
            } ?? "–")
        }
    }

    // MARK: Background delivery

    private var backgroundSection: some View {
        let latency = model.latency
        return Section {
            Row(tr("Last callback"), diagnosticsTime(latency.lastCallback?.callbackTime))
            Row(tr("Last successful processing"), diagnosticsTime(latency.lastSuccess?.processingEnd))
            Row(tr("Observed latency"), diagnosticsDuration(latency.sampleToProcessed.median))
            Row(tr("Callbacks"), tr("%@ total · %@ failed · %@ with new samples",
                                   "\(latency.callbacks)", "\(latency.failures)", "\(latency.withNewSamples)"))
            SummaryRows(title: tr("Sample → callback"), summary: latency.sampleToCallback)
            SummaryRows(title: tr("Callback → processed"), summary: latency.callbackToProcessed)
            SummaryRows(title: tr("Sample → processed"), summary: latency.sampleToProcessed)
            SummaryRows(title: tr("Time between callbacks"), summary: latency.callbackIntervals)
            ForEach(model.log.backgroundDelivery, id: \.metric) { status in
                Row(tr("Background delivery %@", status.metric.rawValue),
                    status.success ? tr("On (%@)", status.frequency) : tr("Failed: %@", status.error ?? ""))
            }
            if let error = latency.lastCallback?.error {
                Text(tr("Last error: %@", error)).font(.footnote).foregroundStyle(.red)
            }
        } header: {
            Text(tr("Background delivery"))
        } footer: {
            Text(tr("Sample time is the HRV sample's end date. Latency uses only callbacks that brought new samples. \"Observed latency\" is the median of Sample → processed."))
        }
    }

    // MARK: Watch → iPhone

    private var syncSection: some View {
        let latency = model.latency
        return Section {
            Row(tr("Direct sync latency"), tr("NOT MEASURABLE"))
            SummaryRows(title: tr("Sample end → first seen on iPhone (upper bound)"), summary: latency.firstSeenDelay)
            if let cross = model.crossDevice {
                Row(tr("Matched with Watch log"), "\(cross.matched)")
                SummaryRows(title: tr("Watch first seen → iPhone first seen"), summary: cross.phoneMinusWatch)
            } else {
                Text(tr("No Watch log yet. On the Watch, long-press \"Checked Health\", open Diagnostics and tap Send to iPhone."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text(tr("Watch → iPhone"))
        } footer: {
            Text(tr("HealthKit does not tell apps when a sample arrived from the Watch. The upper bound also includes the time until iOS woke this app."))
        }
    }

    // MARK: Permissions

    private var permissionsSection: some View {
        Section {
            ForEach(Array(model.permissions.enumerated()), id: \.offset) { _, row in
                Row(row.name, row.status)
            }
            Row(tr("iOS version"), DiagnosticsRecorder.osVersion)
        } header: {
            Text(tr("HealthKit permissions"))
        } footer: {
            Text(tr("Check read access in Settings > Health > Data Access & Devices > StressMonitor. A type with access but no samples above means the Watch did not write any."))
        }
    }
}

// MARK: - Pieces

private struct MetricSection: View {
    let title: String
    let report: MetricReport
    let now: Date
    var available: String?
    var note: String?

    var body: some View {
        Section {
            if let available { Row(tr("Available"), available) }
            if let note { Text(note).font(.footnote).foregroundStyle(.secondary) }
            Row(tr("Latest"), report.latest.map {
                "\($0.valueText) · \(diagnosticsTime($0.start))"
            } ?? "–")
            Row(tr("Samples today"), "\(report.today.count)")
            Row(tr("Median interval today"), diagnosticsDuration(report.todayIntervals.median))
            SummaryRows(title: tr("Interval (all days)"), summary: report.intervals)
            Row(tr("Time since latest"), diagnosticsDuration(report.latest.map { now.timeIntervalSince($0.start) }))
            Row(tr("Last updated"), diagnosticsTime(report.latest?.firstSeen))
            DisclosureGroup(tr("Samples per day")) {
                ForEach(report.perDay, id: \.self) { day in
                    Row(day.day.formatted(.dateTime.month().day().weekday()), "\(day.count)")
                }
            }
            DisclosureGroup(tr("Today's timestamps")) {
                ForEach(report.today.reversed()) { sample in
                    Row(sample.start.formatted(.dateTime.hour().minute().second()), sample.valueText)
                }
            }
        } header: {
            Text(verbatim: title)
        }
    }
}

private struct SummaryRows: View {
    let title: String
    let summary: DiagnosticsStats.Summary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(tr("median %@", diagnosticsDuration(summary.median))).foregroundStyle(.secondary)
            }
            Text(tr("n %@ · min %@ · p25 %@ · p75 %@ · max %@",
                    "\(summary.count)", diagnosticsDuration(summary.min), diagnosticsDuration(summary.p25),
                    diagnosticsDuration(summary.p75), diagnosticsDuration(summary.max)))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct Row: View {
    let title: String
    let value: String

    init(_ title: String, _ value: String) {
        self.title = title
        self.value = value
    }

    var body: some View {
        LabeledContent {
            Text(verbatim: value).multilineTextAlignment(.trailing)
        } label: {
            Text(verbatim: title)
        }
    }
}

/// Newest first; one row per sample, both devices.
private struct RawSamplesView: View {
    let rows: [DiagnosticsSample]

    var body: some View {
        List(rows, id: \.rowID) { sample in
            DiagnosticsSampleRow(sample: sample)
        }
        .listStyle(.plain)
        .navigationTitle(tr("Raw samples"))
        .monospacedDigit()
    }
}

struct DiagnosticsSampleRow: View {
    let sample: DiagnosticsSample

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(verbatim: sample.metric.rawValue).bold()
                Text(verbatim: sample.valueText)
                Spacer()
                Text(verbatim: sample.recordedOn).foregroundStyle(.secondary)
            }
            Text(verbatim: "\(diagnosticsTime(sample.start)) → \(sample.end.formatted(.dateTime.hour().minute().second()))")
            Text(verbatim: [sample.sourceName, sample.productType, sample.deviceModel, sample.deviceSoftware]
                .compactMap { $0 }.joined(separator: " · "))
            if sample.metric != .restingHeartRate {
                Text(tr("HR %@ (Δ %@) · resting %@ · workout %@",
                        sample.nearestHeartRate.map { "\(Int($0.rounded()))" } ?? "–",
                        diagnosticsDuration(sample.heartRateTimeDifference),
                        sample.restingHeartRate.map { "\(Int($0.rounded()))" } ?? "–",
                        workoutText))
            }
            Text(tr("First seen %@ via %@ (%@)", diagnosticsTime(sample.firstSeen), sample.firstSeenVia.rawValue, sample.appState))
        }
        .font(.caption)
    }

    private var workoutText: String {
        if sample.workoutActive == true { return tr("active") }
        if let minutes = sample.minutesSinceWorkoutEnd { return tr("ended %@ ago", diagnosticsDuration(minutes * 60)) }
        return sample.workoutActive == nil ? "–" : tr("none")
    }
}

private struct ObserverEventsView: View {
    let events: [ObserverEvent]

    var body: some View {
        List(events) { event in
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(verbatim: event.metric.rawValue).bold()
                    Text(verbatim: diagnosticsTime(event.callbackTime))
                    Spacer()
                    Text(event.success ? tr("OK") : tr("Failed")).foregroundStyle(event.success ? Color.green : Color.red)
                }
                Text(tr("%@ · new samples %@ · first after launch %@",
                        event.appState, "\(event.newSamples)", event.firstAfterLaunch ? tr("Yes") : tr("No")))
                Text(tr("Sample → callback %@ · callback → processed %@",
                        diagnosticsDuration(event.sampleToCallback), diagnosticsDuration(event.callbackToProcessed)))
                if let error = event.error {
                    Text(verbatim: error).foregroundStyle(.red)
                }
            }
            .font(.caption)
        }
        .listStyle(.plain)
        .navigationTitle(tr("Observer callbacks"))
        .monospacedDigit()
    }
}
