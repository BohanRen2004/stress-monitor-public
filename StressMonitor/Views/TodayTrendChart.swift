import Charts
import StressCore
import SwiftUI

struct TodayTrendChart: View {
    let scores: [StressScore]
    /// Sleep so far today. Readings taken then are not scored, so the chart
    /// shades these hours instead of leaving an unexplained gap.
    var sleep: [DateInterval] = []
    /// Check-ins from the "How you feel" card, marked where they were logged.
    var moods: [MoodEntry] = []

    private var day: ClosedRange<Date> {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: .now)
        // Not a fixed 24 h: DST days are 23 or 25 hours long.
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(24 * 3600)
        return start...end
    }

    /// Low, moderate and high bands drawn behind the line.
    private static let bands: [(StressLevel, ClosedRange<Int>)] = [(.low, 0...40), (.moderate, 40...70), (.high, 70...100)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: tr("Today"), systemImage: "chart.xyaxis.line", tint: Palette.accent)

            if !scores.isEmpty {
                let values = scores.map(\.value)
                HStack(spacing: 10) {
                    SummaryTile(title: tr("Average"), value: "\(values.reduce(0, +) / values.count)")
                    SummaryTile(title: tr("Peak"), value: "\(values.max() ?? 0)")
                    SummaryTile(title: tr("Readings"), value: "\(values.count)")
                }
            }

            Chart {
                ForEach(Self.bands, id: \.0) { level, range in
                    RectangleMark(
                        xStart: .value("Start", day.lowerBound),
                        xEnd: .value("End", day.upperBound),
                        yStart: .value("Low", range.lowerBound),
                        yEnd: .value("High", range.upperBound)
                    )
                    .foregroundStyle(level.color.opacity(0.08))
                }

                ForEach(sleep, id: \.start) { interval in
                    RectangleMark(
                        xStart: .value("Asleep", interval.start),
                        xEnd: .value("Awake", interval.end),
                        yStart: .value("Low", 0),
                        yEnd: .value("High", 100)
                    )
                    .foregroundStyle(Palette.sleep.opacity(0.18))
                }

                ForEach(moods) { entry in
                    RuleMark(x: .value("Feeling", entry.date))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                        .foregroundStyle(entry.mood.tint.opacity(0.7))
                        .annotation(position: .top, spacing: 2) {
                            Image(systemName: entry.mood.systemImage)
                                .font(.caption)
                                .foregroundStyle(entry.mood.tint)
                        }
                }

                ForEach(scores) { score in
                    LineMark(x: .value("Time", score.date), y: .value("Stress", score.value))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .foregroundStyle(Color.primary.opacity(0.35))
                    PointMark(x: .value("Time", score.date), y: .value("Stress", score.value))
                        .symbolSize(90)
                        .foregroundStyle(score.level.color)
                }
            }
            .chartYScale(domain: 0...100)
            .chartXScale(domain: day)
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 40, 70, 100]) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                    AxisValueLabel()
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .hour, count: 6)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                    AxisValueLabel(format: .dateTime.hour().locale(L10n.locale))
                }
            }
            .frame(height: 200)

            Text(sleep.isEmpty
                 ? tr("One point per HRV reading taken while you are awake. Readings during sleep, and during or shortly after workouts, are left out.")
                 : tr("One point per HRV reading taken while you are awake. The shaded hours are sleep: those readings count toward recovery instead. Readings during or shortly after workouts are left out."))
                .font(.caption)
                .foregroundStyle(.secondary)
            if !moods.isEmpty {
                Text(tr("The weather icons mark when you logged how you felt."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .card()
    }
}

private struct SummaryTile: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(value).font(.system(.title3, design: .rounded).weight(.bold)).monospacedDigit()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.inset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
