import StressCore
import SwiftUI

struct ScoreCard: View {
    let score: StressScore
    let baseline: Baseline
    let calibratedDays: Int
    let now: Date

    /// As on the Watch: after 4 hours a reading no longer describes "now".
    private var isStale: Bool { ReadingFreshness(readingDate: score.date, now: now) != .fresh }

    var body: some View {
        VStack(spacing: 16) {
            ScoreDial(
                fraction: Double(score.value) / 100,
                gradient: .stress,
                lineWidth: 18,
                dimmed: isStale,
                ends: (low: tr("Relaxed"), high: tr("Tense"))
            ) {
                DialReading(
                    title: isStale ? tr("Last stress") : tr("Stress now"),
                    headline: score.level.feeling,
                    tint: isStale ? .secondary : score.level.color,
                    value: tr("%@ of 100", "\(score.value)")
                )
            }
            .frame(width: 230, height: 230)

            LevelScale(current: score.level, dimmed: isStale)

            Text(tr("Measured %@ (%@)", timeAgo(score.date, now: now),
                    score.date.formatted(.dateTime.hour().minute().locale(L10n.locale))))
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if isStale {
                Label(tr("Over 4 hours old. It may not reflect how you feel now."), systemImage: "clock.badge.exclamationmark")
                    .font(.footnote)
                    .foregroundStyle(Palette.fair)
            }

            if !baseline.isCalibrated {
                Label(tr("Baseline still calibrating: %@ of %@ days", "\(baseline.daysOfData)", "\(calibratedDays)"), systemImage: "hourglass")
                    .font(.footnote)
                    .foregroundStyle(Palette.fair)
            }
        }
        .frame(maxWidth: .infinity)
        .card()
    }
}

/// Low / Moderate / High bands with the current one highlighted.
private struct LevelScale: View {
    let current: StressLevel
    var dimmed = false

    private let bands: [(StressLevel, String)] = [(.low, "0–39"), (.moderate, "40–69"), (.high, "70–100")]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(bands, id: \.0) { level, range in
                let isCurrent = level == current
                let color = dimmed ? Color.secondary : level.color
                VStack(spacing: 6) {
                    Capsule()
                        .fill(color.opacity(isCurrent ? 1 : 0.3))
                        .frame(height: 6)
                    Text(tr(level.title))
                        .font(.caption.weight(isCurrent ? .bold : .medium))
                        .foregroundStyle(isCurrent ? color : .secondary)
                    Text(range)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}
