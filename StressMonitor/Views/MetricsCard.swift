import StressCore
import SwiftUI

struct MetricsCard: View {
    let score: StressScore?
    let baseline: Baseline
    let latestHeartRate: Double?
    let todayRestingHR: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: tr("What's behind it"), systemImage: "magnifyingglass", tint: Palette.accent)
            MetricRow(
                systemImage: "waveform.path.ecg",
                tint: Palette.calm,
                title: tr("HRV"),
                value: score.map { tr("%@ ms", "\(Int($0.hrvMs.rounded()))") } ?? "--",
                detail: hrvDetail
            )
            Divider()
            if let heartRate = score?.heartRate {
                MetricRow(
                    systemImage: "heart.fill",
                    tint: Palette.heart,
                    title: tr("Heart rate"),
                    value: tr("%@ bpm", "\(Int(heartRate.rounded()))"),
                    detail: baseline.readingHRMedian.map { tr("During this HRV reading · your normal: %@ bpm", "\(Int($0.rounded()))") }
                        ?? tr("During this HRV reading")
                )
            } else {
                MetricRow(
                    systemImage: "heart.fill",
                    tint: Palette.heart,
                    title: tr("Heart rate"),
                    value: latestHeartRate.map { tr("%@ bpm", "\(Int($0.rounded()))") } ?? "--",
                    detail: tr("Latest reading today")
                )
            }
            Divider()
            MetricRow(
                systemImage: "bed.double.fill",
                tint: Palette.sleep,
                title: tr("Resting heart rate"),
                value: todayRestingHR.map { tr("%@ bpm", "\(Int($0.rounded()))") } ?? "--",
                detail: baseline.restingHRMedian.map { tr("Your normal: %@ bpm", "\(Int($0.rounded()))") } ?? tr("No baseline yet")
            )
        }
        .card()
    }

    private var hrvDetail: String {
        let normal = tr("Your normal: %@ ms", "\(Int(baseline.hrvMedianMs.rounded()))")
        guard let change = score?.hrvChangeFromBaseline else { return normal }
        let percent = "\(Int((abs(change) * 100).rounded()))"
        if percent == "0" { return tr("%@ · at baseline", normal) }
        return change < 0
            ? tr("%@ · ↓ %@%% below baseline", normal, percent)
            : tr("%@ · ↑ %@%% above baseline", normal, percent)
    }
}

private struct MetricRow: View {
    let systemImage: String
    let tint: Color
    let title: String
    let value: String
    let detail: String

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            IconBadge(systemImage: systemImage, tint: tint, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Text(value)
                .font(.system(.title3, design: .rounded).weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
        }
    }
}
