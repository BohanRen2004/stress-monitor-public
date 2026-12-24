import Charts
import StressCore
import SwiftUI

/// Today behind the character: the last reading next to what is usual for
/// you, the day's line and the heartbeat gaps it comes from.
struct StressDetailView: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        TimelineView(.everyMinute) { context in
            let now = model.demoClock ?? context.date
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 10) {
                        if let analysis = model.analysis, let score = analysis.current, let baseline = analysis.baseline {
                            reading(score, baseline: baseline, now: now)
                            TrendChart(scores: analysis.todayScores, sleep: analysis.todaySleep).id("trend")
                            HRVTrend(now: now)
                            Text(model.usesPhoneBaseline
                                 ? tr("Compared with your last 30 days.")
                                 : tr("Compared with what this watch knows. Open the app on your iPhone for a better comparison."))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            Text(tr("An estimate, not a medical check."))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        } else {
                            Buddy(mood: .unsure).frame(width: 90, height: 90)
                            Text(tr("Nothing measured yet")).font(.headline)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 6)
                }
                .task {
                    #if DEBUG
                    if DemoLaunch.isEnabled, let target = DemoLaunch.scrollTarget {
                        try? await Task.sleep(for: .milliseconds(500))
                        proxy.scrollTo(target, anchor: .top)
                    }
                    #endif
                }
            }
        }
        .navigationTitle(tr("Today"))
    }

    private func reading(_ score: StressScore, baseline: Baseline, now: Date) -> some View {
        let isFresh = model.freshness(at: now) == .fresh
        return VStack(spacing: 0) {
            Buddy(mood: isFresh ? BuddyMood(score.level) : .unsure).frame(width: 80, height: 80)
            Text(score.level.headline).font(.system(size: 22, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.6)
            Text(tr("%@ of 100, %@", "\(score.value)", timeAgo(score.date, now: now))).font(.footnote).foregroundStyle(.secondary)
                .padding(.bottom, 4)
            if let heartRate = score.heartRate {
                WatchRow(title: tr("Heartbeats a minute"), value: pair(heartRate, baseline.readingHRMedian))
            }
            if let latest = model.latestHeartRate {
                WatchRow(title: tr("Latest heartbeat"), value: tr("%@ a minute, %@", "\(Int(latest.bpm.rounded()))", timeAgo(latest.date, now: now)))
            }
        }
    }

    private func pair(_ value: Double, _ usual: Double?) -> String {
        let now = "\(Int(value.rounded()))"
        guard let usual else { return now }
        return tr("Now %@, usually %@", now, "\(Int(usual.rounded()))")
    }
}

// MARK: - Charts

private struct TrendChart: View {
    let scores: [StressScore]
    /// Sleep so far today, shaded as on iPhone: readings taken then are not
    /// scored, and the shade says why those hours have no points.
    var sleep: [DateInterval] = []

    /// The whole day, as on iPhone, so a few readings sit at their real time
    /// of day instead of being stretched across the chart.
    private var day: ClosedRange<Date> {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: scores.first?.date ?? .now)
        // Not a fixed 24 h: DST days are 23 or 25 hours long.
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(24 * 3600)
        return start...end
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tr("Higher means tenser")).font(.caption2).foregroundStyle(.secondary)
            if scores.count < 2 {
                Text(tr("The trend appears after two readings today."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Chart {
                    ForEach(sleep, id: \.start) { interval in
                        RectangleMark(
                            xStart: .value("Asleep", interval.start),
                            xEnd: .value("Awake", interval.end),
                            yStart: .value("Low", 0),
                            yEnd: .value("High", 100)
                        )
                        .foregroundStyle(Palette.fixed(0x807CE6).opacity(0.3))
                    }
                    RuleMark(y: .value("Moderate", 40))
                        .lineStyle(StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        .foregroundStyle(StressLevel.moderate.solid.opacity(0.5))
                    RuleMark(y: .value("High", 70))
                        .lineStyle(StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        .foregroundStyle(StressLevel.high.solid.opacity(0.6))
                    ForEach(scores) { score in
                        LineMark(x: .value("Time", score.date), y: .value("Stress", score.value))
                            .interpolationMethod(.monotone)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                            .foregroundStyle(Color.white.opacity(0.35))
                        PointMark(x: .value("Time", score.date), y: .value("Stress", score.value))
                            .symbolSize(28)
                            .foregroundStyle(score.level.solid)
                    }
                }
                .chartYScale(domain: 0...100)
                .chartXScale(domain: day)
                .chartYAxis(.hidden)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .hour, count: 6)) { value in
                        // Bare 24-hour numbers: "上午12时" or "12 AM" crowd a Watch chart.
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text("\(Calendar.current.component(.hour, from: date))")
                            }
                        }
                    }
                }
                .frame(height: 70)
            }
        }
        .padding(.top, 4)
    }
}

/// Every HRV reading today, asleep ones included.
private struct HRVTrend: View {
    @Environment(WatchModel.self) private var model
    let now: Date

    private var readings: [HRVSample] { model.todayHRV }

    /// Room above and below the readings so the line never touches the edge.
    private var range: ClosedRange<Double> {
        let values = readings.map(\.sdnnMs) + [model.analysis?.baseline?.hrvMedianMs].compactMap { $0 }
        let low = (values.min() ?? 20) * 0.85
        let high = (values.max() ?? 80) * 1.1
        return low...max(high, low + 10)
    }

    private var day: ClosedRange<Date> {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(24 * 3600)
        return start...end
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tr("Gaps between heartbeats (HRV)")).font(.body.weight(.bold))
            if readings.count < 2 {
                Text(tr("The trend appears after two readings today."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                if let latest = readings.last {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text("\(Int(latest.sdnnMs.rounded()))")
                            .font(.system(.title3, design: .rounded).weight(.bold))
                            .monospacedDigit()
                        Text("ms").font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        if let normal = model.analysis?.baseline?.hrvMedianMs {
                            Text(tr("Usually %@ ms", "\(Int(normal.rounded()))"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Chart {
                    // Sleep is shaded: those readings count toward recovery, not stress.
                    ForEach(model.analysis?.todaySleep ?? [], id: \.start) { interval in
                        RectangleMark(
                            xStart: .value("Asleep", interval.start),
                            xEnd: .value("Awake", interval.end),
                            yStart: .value("Low", range.lowerBound),
                            yEnd: .value("High", range.upperBound)
                        )
                            .foregroundStyle(Palette.fixed(0x807CE6).opacity(0.25))
                    }
                    if let normal = model.analysis?.baseline?.hrvMedianMs {
                        RuleMark(y: .value("Normal", normal))
                            .lineStyle(StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                            .foregroundStyle(.white.opacity(0.4))
                    }
                    ForEach(readings, id: \.date) { reading in
                        LineMark(x: .value("Time", reading.date), y: .value("HRV", reading.sdnnMs))
                            .interpolationMethod(.monotone)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                            .foregroundStyle(StressLevel.low.solid.opacity(0.6))
                        PointMark(x: .value("Time", reading.date), y: .value("HRV", reading.sdnnMs))
                            .symbolSize(18)
                            .foregroundStyle(StressLevel.low.solid)
                    }
                }
                .chartXScale(domain: day)
                .chartYScale(domain: range)
                .chartYAxis(.hidden)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .hour, count: 6)) { value in
                        // Bare 24-hour numbers: "上午12时" or "12 AM" crowd a Watch chart.
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text("\(Calendar.current.component(.hour, from: date))")
                            }
                        }
                    }
                }
                .frame(height: 64)
            }
        }
    }
}
