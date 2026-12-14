import Foundation
import StressCore

// Scores WESAD's 60-second HRV windows with the app's StressCore code and prints
// a Markdown report.
//
// For each person the baseline is built from their own baseline-condition
// windows (the lab stand-in for "your last 30 days"). Each baseline window is
// scored against a baseline built from the others, so it never scores against
// itself. Stress, amusement and meditation windows are scored against the full
// baseline. There is no daily resting heart rate in a lab session. The report
// scores every window twice: HRV alone, and HRV plus the heart rate during the
// reading (the window's mean heart rate), which is what the app uses.
//
// Usage: swift run StressValidation <windows.csv>

struct Window {
    let subject: String
    let start: Int
    let condition: String
    let sdnn: Double
    let meanHR: Double
}

struct Evaluation {
    var scoresByCondition: [String: [Double]] = [:]
    var rows: [String] = []
    var subjectsStressAboveBaseline = 0
    var subjectCount = 0
}

let conditions = ["baseline", "stress", "amusement", "meditation"]

func readWindows(_ path: String) throws -> [Window] {
    let text = try String(contentsOfFile: path, encoding: .utf8)
    var lines = text.split(whereSeparator: \.isNewline).map(String.init)
    let header = lines.removeFirst().split(separator: ",").map(String.init)
    func column(_ name: String) -> Int { header.firstIndex(of: name)! }
    let (s, t, c, v, h) = (column("subject"), column("start_s"), column("condition"), column("sdnn_ms"), column("mean_hr"))
    return lines.map { line in
        let f = line.split(separator: ",").map(String.init)
        return Window(subject: f[s], start: Int(f[t])!, condition: f[c], sdnn: Double(f[v])!, meanHR: Double(f[h])!)
    }
}

func sample(_ window: Window, date: Date, useHeartRate: Bool) -> HRVSample {
    HRVSample(date: date, sdnnMs: window.sdnn, heartRate: useHeartRate ? window.meanHR : nil)
}

/// Spreads baseline readings over separate days so BaselineBuilder, which
/// expects weeks of history, accepts a 20-minute lab baseline.
func buildBaseline(_ windows: [Window], reference: Date, calendar: Calendar, useHeartRate: Bool) -> Baseline? {
    var config = BaselineConfig()
    config.windowDays = 1000
    let samples = windows.enumerated().map { index, window in
        sample(window, date: calendar.date(byAdding: .day, value: -(index + 1), to: reference)!, useHeartRate: useHeartRate)
    }
    return BaselineBuilder.build(hrv: samples, restingHR: [], endingBefore: reference, config: config, calendar: calendar)
}

/// Probability that a random stress window scores higher than a random other window.
func auc(positive: [Double], negative: [Double]) -> Double {
    var wins = 0.0
    for p in positive {
        for n in negative {
            wins += p > n ? 1 : (p == n ? 0.5 : 0)
        }
    }
    return wins / Double(positive.count * negative.count)
}

func mean(_ values: [Double]) -> Double? {
    values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
}

func fmt(_ value: Double?, _ digits: Int = 0) -> String {
    value.map { String(format: "%.\(digits)f", $0) } ?? "–"
}

func share(_ values: [Double], atLeast threshold: Double) -> String {
    values.isEmpty ? "–" : String(format: "%.0f%%", 100 * Double(values.filter { $0 >= threshold }.count) / Double(values.count))
}

let path = CommandLine.arguments.dropFirst().first ?? "wesad_windows.csv"
let all = try readWindows(path)
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "UTC")!
let reference = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_700_000_000))
let scorer = StressScorer()
let subjects = Dictionary(grouping: all, by: \.subject)
    .sorted { Int($0.key.dropFirst()) ?? 0 < Int($1.key.dropFirst()) ?? 0 }

func evaluate(useHeartRate: Bool) -> Evaluation {
    var result = Evaluation()
    for (subject, windows) in subjects {
        let base = windows.filter { $0.condition == "baseline" }
        guard let fullBaseline = buildBaseline(base, reference: reference, calendar: calendar, useHeartRate: useHeartRate) else {
            result.rows.append("| \(subject) | not enough baseline windows (\(base.count)) | | | | | |")
            continue
        }
        result.subjectCount += 1
        var subjectScores: [String: [Double]] = [:]

        for (index, window) in windows.enumerated() {
            let baseline: Baseline
            if window.condition == "baseline" {
                var others = base
                others.removeAll { $0.start == window.start }
                guard let loo = buildBaseline(others, reference: reference, calendar: calendar, useHeartRate: useHeartRate) else { continue }
                baseline = loo
            } else {
                baseline = fullBaseline
            }
            let reading = sample(window, date: reference.addingTimeInterval(Double(index * 60)), useHeartRate: useHeartRate)
            let score = Double(scorer.score(hrv: reading, restingHR: nil, baseline: baseline).value)
            subjectScores[window.condition, default: []].append(score)
            result.scoresByCondition[window.condition, default: []].append(score)
        }

        if let stress = mean(subjectScores["stress"] ?? []), let calm = mean(subjectScores["baseline"] ?? []), stress > calm {
            result.subjectsStressAboveBaseline += 1
        }
        let cells = conditions.map { fmt(mean(subjectScores[$0] ?? [])) }
        let hr = fullBaseline.readingHRMedian.map { "\(fmt($0)) bpm" } ?? "–"
        result.rows.append("| \(subject) | \(fmt(fullBaseline.hrvMedianMs)) ms | \(hr) | " + cells.joined(separator: " | ") + " |")
    }
    return result
}

let methods: [(name: String, result: Evaluation)] = [
    ("HRV only (before)", evaluate(useHeartRate: false)),
    ("HRV + heart rate during the reading (now)", evaluate(useHeartRate: true)),
]

print("# WESAD check of the stress score")
print()
print("\(all.count) one-minute HRV readings from \(methods[1].result.subjectCount) people, scored with the app's own StressCore code.")
print()
print("## Summary")
print()
print("| Method | AUC, stress vs. all others | People scoring higher under stress than at baseline | Stress readings High (≥70) | Other readings High (≥70) |")
print("| --- | --- | --- | --- | --- |")
for (name, result) in methods {
    let stress = result.scoresByCondition["stress"] ?? []
    let others = conditions.filter { $0 != "stress" }.flatMap { result.scoresByCondition[$0] ?? [] }
    let aucText = stress.isEmpty || others.isEmpty ? "–" : fmt(auc(positive: stress, negative: others), 2)
    print("| \(name) | \(aucText) | \(result.subjectsStressAboveBaseline) of \(result.subjectCount) | \(share(stress, atLeast: 70)) | \(share(others, atLeast: 70)) |")
}
print()
print("AUC is the chance a random stress reading scores higher than a random non-stress reading: 0.5 is guessing, 1.0 is perfect.")
print()
print("## Mean score by condition")
print()
print("| Method | " + conditions.joined(separator: " | ") + " |")
print("| --- | " + conditions.map { _ in "---" }.joined(separator: " | ") + " |")
for (name, result) in methods {
    print("| \(name) | " + conditions.map { fmt(mean(result.scoresByCondition[$0] ?? [])) }.joined(separator: " | ") + " |")
}
print()
print("## Per person, HRV + heart rate (mean score)")
print()
print("| Person | Baseline HRV | Baseline HR | " + conditions.joined(separator: " | ") + " |")
print("| --- | --- | --- | " + conditions.map { _ in "---" }.joined(separator: " | ") + " |")
methods[1].result.rows.forEach { print($0) }
