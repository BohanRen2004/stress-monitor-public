import Charts
import StressCore
import SwiftUI

/// Today's average HRV and resting heart rate next to the days before, with a
/// one-line summary of the day so far.
struct TodaySummaryCard: View {
    let comparison: RecentComparison
    let summary: DayStressSummary?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: tr("Today so far"), systemImage: "text.alignleft", tint: Palette.accent)
            HStack(alignment: .top, spacing: 12) {
                ComparisonColumn(
                    title: tr("Average HRV"),
                    value: comparison.todayHRV,
                    recent: comparison.recentHRV,
                    series: comparison.dailyHRV,
                    higherIsBetter: true,
                    tint: Palette.calm,
                    format: { tr("%@ ms", "\(Int($0.rounded()))") }
                )
                ComparisonColumn(
                    title: tr("Resting heart rate"),
                    value: comparison.todayRestingHR,
                    recent: comparison.recentRestingHR,
                    series: comparison.dailyRestingHR,
                    higherIsBetter: false,
                    tint: Palette.heart,
                    format: { tr("%@ bpm", "\(Int($0.rounded()))") }
                )
            }
            if let summary {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text(headline(summary.headline))
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(tr("%@ readings awake: %@ low, %@ moderate, %@ high",
                            "\(summary.levels.total)", "\(summary.levels.low)", "\(summary.levels.moderate)", "\(summary.levels.high)"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .card()
    }

    private func headline(_ headline: DayStressSummary.Headline) -> String {
        switch headline {
        case .calm: tr("A calm day so far: your readings are in line with your usual.")
        case .mixed: tr("A mixed day so far, with some readings above your usual level.")
        case .tense: tr("A tense day so far: many readings are well above your usual level. Plan a few short breaks.")
        case .rising: tr("Stress has been building up over the day. A short walk or a few slow breaths can help.")
        case .easing: tr("Stress has been easing off since earlier today.")
        }
    }
}

private struct ComparisonColumn: View {
    let title: String
    let value: Double?
    let recent: Double?
    let series: [Double?]
    let higherIsBetter: Bool
    let tint: Color
    let format: (Double) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(value.map(format) ?? "--")
                .font(.system(.title2, design: .rounded).weight(.bold))
                .monospacedDigit()
            if let recent {
                HStack(spacing: 3) {
                    if let arrow {
                        Image(systemName: arrow).font(.caption2.weight(.bold))
                    }
                    Text(tr("Recent average %@", format(recent)))
                }
                .font(.caption)
                .foregroundStyle(changeColor)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            Sparkline(values: series, tint: tint)
                .frame(height: 30)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Up or down when today differs from recent days by more than 3 %.
    private var direction: Int {
        guard let value, let recent, recent > 0 else { return 0 }
        let change = value / recent - 1
        return abs(change) < 0.03 ? 0 : (change > 0 ? 1 : -1)
    }

    private var arrow: String? {
        switch direction {
        case 1: "arrowtriangle.up.fill"
        case -1: "arrowtriangle.down.fill"
        default: nil
        }
    }

    private var changeColor: Color {
        guard direction != 0 else { return .secondary }
        return (direction > 0) == higherIsBetter ? Palette.good : Palette.fair
    }
}

/// A small line through the days that have a value, the last point marked.
struct Sparkline: View {
    let values: [Double?]
    var tint: Color = Palette.accent

    var body: some View {
        let points = values.enumerated().compactMap { index, value in value.map { SparkPoint(index: index, value: $0) } }
        if points.count >= 2 {
            let low = points.map(\.value).min()!
            let high = points.map(\.value).max()!
            let pad = max((high - low) * 0.2, 1)
            Chart {
                ForEach(points) { point in
                    LineMark(x: .value("Day", point.index), y: .value("Value", point.value))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(tint.opacity(0.8))
                }
                if let last = points.last {
                    PointMark(x: .value("Day", last.index), y: .value("Value", last.value))
                        .foregroundStyle(tint)
                        .symbolSize(30)
                }
            }
            .chartXScale(domain: 0...max(values.count - 1, 1))
            .chartYScale(domain: (low - pad)...(high + pad))
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
        } else {
            Color.clear
        }
    }
}

private struct SparkPoint: Identifiable {
    let index: Int
    let value: Double
    var id: Int { index }
}

/// The latest reading with a short explanation of what moved it.
struct LatestReadingCard: View {
    let score: StressScore
    let baseline: Baseline

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: tr("Latest reading"), systemImage: "clock.fill", tint: score.level.color,
                          trailing: score.date.formatted(.dateTime.hour().minute().locale(L10n.locale)))
            HStack(spacing: 10) {
                Circle()
                    .strokeBorder(score.level.color, lineWidth: 4)
                    .frame(width: 20, height: 20)
                Text(tr("%@ ms", "\(Int(score.hrvMs.rounded()))"))
                    .font(.system(.title2, design: .rounded).weight(.bold))
                    .monospacedDigit()
                Text("·").foregroundStyle(.secondary)
                Text(score.level.feeling)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(score.level.color)
            }
            Text(explanation)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }

    private var explanation: String {
        let insight = ReadingInsight.explain(score)
        let percent = "\(Int((abs(score.hrvChangeFromBaseline) * 100).rounded()))"
        var text: String
        switch insight.driver {
        case .lowHRV:
            text = tr("HRV was %@%% below your usual waking level. Mental strain, short sleep, caffeine, alcohol or a recent workout can all lower it.", percent)
        case .highHeartRate:
            let heartRate = "\(Int((score.heartRate ?? 0).rounded()))"
            if let usual = baseline.readingHRMedian {
                text = tr("Your heart rate during the reading, %@ bpm, was above your usual %@ bpm. If you were not just moving or talking, this often means tension.",
                          heartRate, "\(Int(usual.rounded()))")
            } else {
                text = tr("Your heart rate during the reading, %@ bpm, was above your usual. If you were not just moving or talking, this often means tension.", heartRate)
            }
        case .highRestingHR:
            text = tr("Today's resting heart rate is above your usual. That often follows short sleep, a late meal, alcohol or the start of a cold.")
        case .highHRV:
            text = tr("HRV was %@%% above your usual waking level: a relaxed reading.", percent)
        case .none:
            text = insight.level == .low
                ? tr("This reading is in line with your usual waking level.")
                : tr("No single part stands out; HRV and heart rate are each a little off your usual.")
        }
        if insight.level == .high {
            text += " " + tr("One high reading is common. Several in a row are a good reason for a break.")
        }
        return text
    }
}
