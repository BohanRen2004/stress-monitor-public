import StressCore
import SwiftUI

/// Over the last 30 days: the average stress estimate logged with each mood.
/// It answers "does the number match how I feel?", which is the question a
/// stress estimate has to earn trust on.
struct FeelingInsightCard: View {
    var body: some View {
        let insight = WellbeingLog.shared.insight()

        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: tr("Feeling vs estimate"), systemImage: "arrow.left.arrow.right", tint: Palette.accent,
                          trailing: tr("30 days"))

            if insight.isReady {
                VStack(spacing: 10) {
                    ForEach(insight.rows, id: \.mood) { row in
                        HStack(spacing: 10) {
                            Image(systemName: row.mood.systemImage)
                                .foregroundStyle(row.mood.tint)
                                .frame(width: 24)
                            Text(row.mood.title)
                                .font(.subheadline.weight(.semibold))
                                .frame(width: 64, alignment: .leading)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Meter(fraction: row.averageStress / 100,
                                  tint: StressLevel(score: Int(row.averageStress.rounded())).color)
                            Text("\(Int(row.averageStress.rounded()))")
                                .font(.subheadline.weight(.bold))
                                .monospacedDigit()
                                .frame(width: 28, alignment: .trailing)
                            Text(tr("%@×", "\(row.count)"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(width: 28, alignment: .trailing)
                        }
                    }
                }
                Text(summary(insight))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Text(tr("After %@ check-ins with a stress score, this shows the average estimate for each feeling. So far: %@.",
                        "\(MoodStressInsight.minimumCheckIns)", "\(insight.scoredCheckIns)"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .card()
    }

    private func summary(_ insight: MoodStressInsight) -> String {
        switch insight.tracksFeeling {
        case true?: tr("The estimate is clearly higher when you feel down or rough, so it seems to pick up what you notice.")
        case false?: tr("So far the estimate is about the same however you feel. Keep logging; sleep, caffeine and exercise also move it.")
        case nil: tr("Log a few more good and bad moments to see whether the estimate follows how you feel.")
        }
    }
}
