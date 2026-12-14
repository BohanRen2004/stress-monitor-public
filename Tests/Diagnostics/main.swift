// Tests for the diagnostics statistics, latency maths, cross-device matching
// and CSV export. These files are plain Foundation, so they compile with the
// tests directly (no Xcode project, no Simulator):
//
//   swiftc -D DEBUG -o diagnostics-tests Shared/Diagnostics/DiagnosticsModels.swift \
//     Shared/Diagnostics/DiagnosticsCSV.swift Shared/Diagnostics/DiagnosticsDemo.swift \
//     Tests/Diagnostics/main.swift && ./diagnostics-tests

import Foundation

var failures = 0
var checks = 0

func expect(_ condition: Bool, _ message: String, file: String = #file, line: Int = #line) {
    checks += 1
    if !condition {
        failures += 1
        print("FAIL line \(line): \(message)")
    }
}

func near(_ a: Double?, _ b: Double, _ tolerance: Double = 1e-9) -> Bool {
    guard let a else { return false }
    return abs(a - b) <= tolerance
}

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
let now = calendar.date(from: DateComponents(year: 2026, month: 10, day: 12, hour: 17, minute: 30))!
let today = calendar.startOfDay(for: now)

func sample(_ metric: DiagnosticsMetric, at start: Date, value: Double = 50, seen: Date? = nil,
            via: FirstSeenVia = .observerBackground, id: UUID = UUID()) -> DiagnosticsSample {
    DiagnosticsDemo.sample(id: id, metric: metric, value: value, unit: "ms", start: start, end: start.addingTimeInterval(60),
                           recordedOn: "iPhone", firstSeen: seen ?? start.addingTimeInterval(600), via: via,
                           callback: (seen ?? start.addingTimeInterval(600)).addingTimeInterval(-1))
}

/// Splits one CSV line, honouring "quoted, fields" and doubled quotes.
func csvFields(_ line: String) -> [String] {
    var fields: [String] = []
    var field = ""
    var quoted = false
    var chars = Array(line)[...]
    while let c = chars.popFirst() {
        if quoted {
            if c == "\"" {
                if chars.first == "\"" { field.append("\""); chars.removeFirst() } else { quoted = false }
            } else {
                field.append(c)
            }
        } else if c == "\"" {
            quoted = true
        } else if c == "," {
            fields.append(field)
            field = ""
        } else {
            field.append(c)
        }
    }
    fields.append(field)
    return fields
}

expect(csvFields("a,\"b,c\",\"d \"\"e\"\"\",") == ["a", "b,c", "d \"e\"", ""], "test CSV parser")

// MARK: Quantiles

do {
    let s = DiagnosticsStats.Summary([10, 20, 30, 40, 50])
    expect(s.count == 5, "count")
    expect(near(s.median, 30), "median of 5 values")
    expect(near(s.p25, 20) && near(s.p75, 40), "p25/p75 of 5 values")
    expect(near(s.min, 10) && near(s.max, 50), "min/max")
    let even = DiagnosticsStats.Summary([1, 2, 3, 4])
    expect(near(even.median, 2.5), "median interpolates between the middle two")
    expect(near(even.p25, 1.75), "p25 interpolates")
    let empty = DiagnosticsStats.Summary([])
    expect(empty.count == 0 && empty.median == nil && empty.min == nil, "empty summary has no numbers")
    expect(near(DiagnosticsStats.Summary([7]).p75, 7), "single value")
    expect(near(DiagnosticsStats.Summary([5, 1, 3]).median, 3), "unsorted input is sorted first")
}

// MARK: Intervals and per-metric reports (SDNN and RMSSD kept apart)

do {
    var log = DiagnosticsLog(recordedOn: "iPhone")
    let sdnnStarts = [-30.0, -20, 1, 1.5, 3.5].map { today.addingTimeInterval($0 * 3600) }
    for start in sdnnStarts { let s = sample(.sdnn, at: start); log.samples[s.id] = s }
    let rmssd = sample(.rmssd, at: today.addingTimeInterval(2 * 3600), value: 35)
    log.samples[rmssd.id] = rmssd

    let sdnn = MetricReport(metric: .sdnn, log: log, now: now, calendar: calendar)
    expect(sdnn.samples.count == 5, "SDNN report holds only SDNN samples")
    expect(sdnn.today.count == 3, "3 SDNN samples today")
    expect(near(sdnn.todayIntervals.median, 1.25 * 3600), "median of today's intervals (0.5 h and 2 h) = 1.25 h")
    expect(sdnn.perDay.count == 3, "SDNN samples fall on 3 days")
    expect(sdnn.perDay.first?.day == today && sdnn.perDay.first?.count == 3, "per-day counts newest first")
    expect(sdnn.latest?.start == sdnnStarts.last, "latest SDNN sample")
    expect(sdnn.intervals.count == 4, "4 intervals between 5 samples")

    let r = MetricReport(metric: .rmssd, log: log, now: now, calendar: calendar)
    expect(r.samples.count == 1 && r.samples[0].value == 35, "RMSSD report holds only RMSSD")
    expect(r.intervals.count == 0, "one RMSSD sample has no interval")
    expect(!sdnn.samples.contains { $0.metric == .rmssd }, "no RMSSD in SDNN stats")

    let empty = MetricReport(metric: .rmssd, log: DiagnosticsLog(recordedOn: "iPhone"), now: now, calendar: calendar)
    expect(empty.latest == nil && empty.today.isEmpty && empty.todayIntervals.median == nil, "no samples: nothing invented")
}

// MARK: Latency

do {
    var log = DiagnosticsLog(recordedOn: "iPhone")
    let t0 = today.addingTimeInterval(3600)
    func event(_ callback: Date, newest: Date?, success: Bool = true, samples: Int = 1, processed: Double = 1) -> ObserverEvent {
        ObserverEvent(metric: .sdnn, recordedOn: "iPhone", callbackTime: callback, firstAfterLaunch: false, appState: "background",
                      protectedDataAvailable: success, processingStart: callback, processingEnd: callback.addingTimeInterval(processed),
                      success: success, error: success ? nil : "locked", newSamples: samples, newestSampleEnd: newest)
    }
    log.events = [
        event(t0.addingTimeInterval(600), newest: t0),                    // 600 s
        event(t0.addingTimeInterval(4200), newest: t0.addingTimeInterval(3600)), // 600 s
        event(t0.addingTimeInterval(9000), newest: t0.addingTimeInterval(7200)), // 1800 s
        event(t0.addingTimeInterval(9500), newest: nil, samples: 0),       // nothing new
        event(t0.addingTimeInterval(9900), newest: nil, success: false, samples: 0),
    ]
    let backfill = sample(.sdnn, at: today, seen: now, via: .backfill)
    let seen = sample(.sdnn, at: t0, seen: t0.addingTimeInterval(900))
    let manual = sample(.sdnn, at: t0, seen: t0.addingTimeInterval(99_999), via: .manual)
    for s in [backfill, seen, manual] { log.samples[s.id] = s }

    let l = LatencyReport(log: log)
    expect(l.callbacks == 5 && l.failures == 1 && l.withNewSamples == 3, "callback counts")
    expect(near(l.sampleToCallback.median, 600), "median sample → callback uses only callbacks with new samples")
    expect(near(l.sampleToCallback.max, 1800), "max sample → callback")
    expect(near(l.sampleToProcessed.median, 601), "sample → processed adds processing time")
    expect(near(l.callbackToProcessed.median, 1), "callback → processed")
    expect(l.lastCallback?.success == false, "last callback is the failed one")
    expect(l.lastSuccess?.callbackTime == t0.addingTimeInterval(9500), "last success")
    expect(l.callbackIntervals.count == 4, "intervals between 5 callbacks")
    // Backfill and manual samples carry no latency; only the observer one (900 s after its 60 s reading ended).
    expect(l.firstSeenDelay.count == 1 && near(l.firstSeenDelay.median, 840), "first-seen delay ignores backfill and manual")
}

// MARK: Watch → iPhone matching

do {
    let id = UUID()
    let start = today.addingTimeInterval(2 * 3600)
    var phone = DiagnosticsLog(recordedOn: "iPhone")
    var watch = DiagnosticsLog(recordedOn: "Watch")
    let p1 = sample(.sdnn, at: start, seen: start.addingTimeInterval(1000), id: id)
    var w1 = sample(.sdnn, at: start, seen: start.addingTimeInterval(400), id: id)
    w1.recordedOn = "Watch"
    // Same reading, different UUID on each side: matched on time and value.
    let p2 = sample(.sdnn, at: start.addingTimeInterval(3600), value: 41.25, seen: start.addingTimeInterval(5000))
    var w2 = sample(.sdnn, at: start.addingTimeInterval(3600), value: 41.25, seen: start.addingTimeInterval(4000))
    w2.recordedOn = "Watch"
    // Backfill on the iPhone: not a latency.
    let p3 = sample(.sdnn, at: start.addingTimeInterval(7200), seen: now, via: .backfill)
    phone.samples = [p1.id: p1, p2.id: p2, p3.id: p3]
    watch.samples = [w1.id: w1, w2.id: w2]
    let c = CrossDeviceReport(phone: phone, watch: watch)
    expect(c.matched == 2, "two samples matched (by UUID and by time+value)")
    expect(near(c.phoneMinusWatch.min, 600) && near(c.phoneMinusWatch.max, 1000), "iPhone first seen minus Watch first seen")
}

// MARK: CSV

do {
    var log = DiagnosticsLog(recordedOn: "iPhone")
    var s = sample(.sdnn, at: today.addingTimeInterval(3600), value: 48.5)
    s.sourceName = "Tester's \"Watch\", Series 12"
    s.nearestHeartRate = 61
    s.heartRateTimeDifference = -30
    s.workoutActive = false
    log.samples[s.id] = s
    let backfill = sample(.rmssd, at: today, via: .backfill)
    log.samples[backfill.id] = backfill

    let csv = DiagnosticsCSV.samples([log])
    let lines = csv.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    expect(lines.first == DiagnosticsCSV.sampleColumns.joined(separator: ","), "header row")
    expect(lines.count == 4 && lines.last == "", "header + 2 rows + trailing newline")
    expect(lines[1].contains(",hrv_rmssd,") && lines[2].contains(",hrv_sdnn,"), "rows sorted by time (RMSSD backfill first)")
    expect(lines[2].contains("\"Tester's \"\"Watch\"\", Series 12\""), "commas and quotes escaped")
    expect(lines[2].contains(",48.500,ms,"), "value and unit")
    expect(lines[2].contains(",61.000,-30.000,"), "nearest HR and time difference")
    expect(lines[2].contains(",observer_background,"), "first-seen route")
    // Backfill rows leave the latency column empty instead of inventing a number.
    // Real product types contain commas ("Watch7,1"), so parse the quoting properly.
    let backfillFields = csvFields(lines[1])
    expect(backfillFields.contains("Watch8,1"), "product type with a comma survives as one field")
    let delayColumn = DiagnosticsCSV.sampleColumns.firstIndex(of: "sample_end_to_first_seen")!
    expect(backfillFields.count == DiagnosticsCSV.sampleColumns.count, "every row has every column")
    expect(backfillFields[delayColumn].isEmpty, "no latency for backfill")

    let events = DiagnosticsCSV.events([DiagnosticsDemo.phoneLog(now: now, calendar: calendar)])
    let eventLines = events.split(separator: "\n").map(String.init)
    expect(eventLines.first == DiagnosticsCSV.eventColumns.joined(separator: ","), "events header")
    expect(eventLines.dropFirst().allSatisfy { csvFields($0).count == DiagnosticsCSV.eventColumns.count }, "events rows complete")
    expect(eventLines.contains { $0.contains(",false,com.apple.healthkit 6") || $0.contains("Protected health data") }, "failed callback exported with its error")
}

// MARK: Demo data used by the Simulator screenshots

do {
    let phone = DiagnosticsDemo.phoneLog(now: now, calendar: calendar)
    let again = DiagnosticsDemo.phoneLog(now: now, calendar: calendar)
    expect(phone.samples.keys.sorted { $0.uuidString < $1.uuidString } == again.samples.keys.sorted { $0.uuidString < $1.uuidString }, "demo is deterministic")
    let sdnn = MetricReport(metric: .sdnn, log: phone, now: now, calendar: calendar)
    expect(sdnn.perDay.count == 7, "7 days of SDNN")
    expect(sdnn.today.count > 10, "a dense night today")
    expect(MetricReport(metric: .rmssd, log: phone, now: now, calendar: calendar).samples.isEmpty, "demo has no RMSSD")
    expect(phone.samples.values.allSatisfy { $0.start <= now }, "no samples in the future")
    expect(phone.samples.values.allSatisfy { $0.firstSeen <= now && $0.firstSeen >= $0.end || $0.firstSeenVia == .backfill || $0.metric == .restingHeartRate }, "first seen between sample end and now")
    expect(phone.events.allSatisfy { $0.callbackTime <= now }, "no callbacks in the future")
    let watch = DiagnosticsDemo.watchLog(phone: phone)
    let cross = CrossDeviceReport(phone: phone, watch: watch)
    expect(cross.matched > 0, "Watch log matches iPhone samples")
    let rows = Array(phone.samples.values) + Array(watch.samples.values)
    expect(Set(rows.map(\.rowID)).count == rows.count, "raw table rows are unique across iPhone and Watch")
    expect((cross.phoneMinusWatch.min ?? -1) >= 0, "Watch never sees a sample after the iPhone in the demo")
    let roundTrip = try! JSONDecoder().decode(DiagnosticsLog.self, from: JSONEncoder().encode(phone))
    expect(roundTrip.samples.count == phone.samples.count && roundTrip.events.count == phone.events.count, "log survives JSON round trip")
}

print("\(checks) checks, \(failures) failed")
exit(failures == 0 ? 0 : 1)
