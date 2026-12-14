import StressCore
import SwiftUI

struct ScoreCard: View {
    let score: StressScore
    let baseline: Baseline
    let calibratedDays: Int

    var body: some View {
        VStack(spacing: 16) {
            ScoreDial(fraction: Double(score.value) / 100, gradient: .stress, lineWidth: 18) {
                VStack(spacing: 0) {
                    Text(tr("Stress now"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("\(score.value)")
                        .font(.system(size: 72, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(tr(score.level.title))
                        .font(.headline)
                        .foregroundStyle(score.level.color)
                }
            }
            .frame(width: 230, height: 230)

            Text(score.level.feeling)
                .font(.title2.weight(.bold))

            LevelScale(current: score.level)

            Text(tr("Estimated physiological stress, from the HRV reading at %@.", score.date.formatted(.dateTime.hour().minute().locale(L10n.locale))))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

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

    private let bands: [(StressLevel, String)] = [(.low, "0–39"), (.moderate, "40–69"), (.high, "70–100")]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(bands, id: \.0) { level, range in
                let isCurrent = level == current
                VStack(spacing: 6) {
                    Capsule()
                        .fill(level.color.opacity(isCurrent ? 1 : 0.3))
                        .frame(height: 6)
                    Text(tr(level.title))
                        .font(.caption.weight(isCurrent ? .bold : .medium))
                        .foregroundStyle(isCurrent ? level.color : .secondary)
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
