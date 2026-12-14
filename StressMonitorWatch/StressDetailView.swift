import Charts
import StressCore
import SwiftUI

/// The full reading behind the orb: dial, HRV and heart rate against your
/// normal, today's stress trend and where the baseline comes from.
struct StressDetailView: View {
    @Environment(WatchModel.self) private var model

    var body: some View {
        TimelineView(.everyMinute) { context in
            let now = model.demoClock ?? context.date
            ScrollView {
                VStack(spacing: 10) {
                    if let analysis = model.analysis, let score = analysis.current, let baseline = analysis.baseline {
                        ScoreSection(score: score, baseline: baseline, freshness: model.freshness(at: now), now: now)
                        HeartRateRow(now: now)
                        TrendChart(scores: analysis.todayScores, sleep: analysis.todaySleep)
                        Text(model.usesPhoneBaseline
                             ? tr("Compared with your 30-day baseline from iPhone.")
                             : tr("Compared with the history on this Watch. Open StressMonitor on iPhone for a fuller baseline."))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Text(tr("Estimated physiological stress. Not a medical measurement."))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    } else {
                        Text(tr("No reading yet")).font(.headline)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle(tr("Stress"))
    }
}

// MARK: - Score

private struct ScoreSection: View {
    let score: StressScore
    let baseline: Baseline
    let freshness: ReadingFreshness
    let now: Date

    private var isStale: Bool { freshness != .fresh }

    var body: some View {
        ScoreDial(fraction: Double(score.value) / 100, gradient: .stress, lineWidth: 9, dimmed: isStale) {
            VStack(spacing: -2) {
                Text("\(score.value)")
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(isStale ? Color.secondary : Color.primary)
                Text(tr(score.level.title))
                    .font(.system(.footnote, design: .rounded).weight(.semibold))
                    .foregroundStyle(isStale ? Color.secondary : score.level.color)
            }
        }
        .frame(width: 112, height: 112)

        Text(tr("HRV reading %@ · %@", score.date.formatted(.dateTime.hour().minute()), timeAgo(score.date, now: now)))
            .font(.caption2)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)

        if isStale {
            Label(tr("Over 4 hours old. It may not reflect how you feel now."), systemImage: "clock.badge.exclamationmark")
                .font(.caption2)
                .foregroundStyle(.orange)
                .multilineTextAlignment(.center)
        }

        HStack {
            Metric(title: tr("HRV"), value: tr("%@ ms", "\(Int(score.hrvMs.rounded()))"),
                   detail: tr("Normal %@ ms", "\(Int(baseline.hrvMedianMs.rounded()))"))
            if let heartRate = score.heartRate {
                Metric(title: tr("Heart rate"), value: "\(Int(heartRate.rounded()))",
                       detail: baseline.readingHRMedian.map { tr("Normal %@", "\(Int($0.rounded()))") } ?? " ")
            }
        }
    }
}

private struct Metric: View {
    let title: String
    let value: String
    let detail: String

    var body: some View {
        VStack(spacing: 1) {
            Text(title).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.6)
            Text(value).font(.system(.title3, design: .rounded).weight(.bold)).monospacedDigit()
            Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .background(Palette.inset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - Trend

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
            Text(tr("Today")).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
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
                        .foregroundStyle(Palette.sleep.opacity(0.3))
                    }
                    RuleMark(y: .value("Moderate", 40))
                        .lineStyle(StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        .foregroundStyle(Palette.fair.opacity(0.5))
                    RuleMark(y: .value("High", 70))
                        .lineStyle(StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                        .foregroundStyle(Palette.poor.opacity(0.6))
                    ForEach(scores) { score in
                        LineMark(x: .value("Time", score.date), y: .value("Stress", score.value))
                            .interpolationMethod(.monotone)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                            .foregroundStyle(Color.white.opacity(0.35))
                        PointMark(x: .value("Time", score.date), y: .value("Stress", score.value))
                            .symbolSize(28)
                            .foregroundStyle(score.level.color)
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

