import StressCore
import SwiftUI

/// The first card on Today: how stressed you are, in words, and what to do
/// about it. Tapping it opens the Stress tab.
struct StressNowCard: View {
    @Environment(StressViewModel.self) private var model
    let open: () -> Void

    var body: some View {
        switch model.phase {
        case .noData:
            NoDataCard { await model.load() }
        case .unavailable, .failed:
            // The Stress tab explains these; Today still has its other cards.
            EmptyView()
        case .idle, .loading, .collecting, .noReadingToday, .ready:
            // Redraws every minute, so the age stays true while the app is open.
            TimelineView(.everyMinute) { context in
                Button(action: open) { row(now: model.demoClock ?? context.date) }
                    .buttonStyle(.plain)
            }
        }
    }

    private func row(now: Date) -> some View {
        let shown = content(now: now)
        return HStack(spacing: 14) {
            IconBadge(systemImage: "waveform.path.ecg", tint: shown.tint, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(shown.caption).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                Text(shown.title)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(shown.isMuted ? Color.secondary : Color.primary)
                Text(shown.detail).font(.subheadline).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .card()
        .contentShape(Rectangle())
    }

    private struct Content {
        let caption: String
        let title: String
        let detail: String
        var tint: Color = Palette.accent
        var isMuted = false
    }

    private func content(now: Date) -> Content {
        switch model.phase {
        case .ready:
            guard let score = model.current else { return waiting }
            let age = timeAgo(score.date, now: now)
            if ReadingFreshness(readingDate: score.date, now: now) == .fresh {
                return Content(caption: tr("%@ · %@", tr("Stress now"), age), title: score.level.feeling,
                               detail: advice(score.level), tint: score.level.color)
            }
            return Content(caption: tr("%@ · %@", tr("Last stress"), age), title: score.level.feeling,
                           detail: tr("Over 4 hours old. It may not reflect how you feel now."), tint: .secondary, isMuted: true)
        case .collecting(let days, let needed):
            return Content(caption: tr("Stress"), title: tr("Getting to know you"),
                           detail: tr("%@ of %@ days done. Keep wearing your Apple Watch; your stress appears here by itself.", "\(days)", "\(needed)"))
        case .noReadingToday:
            return Content(caption: tr("Stress"), title: tr("No stress result yet today"),
                           detail: tr("Sit still for a few minutes while awake and your Apple Watch measures by itself."))
        default:
            return waiting
        }
    }

    private var waiting: Content {
        Content(caption: tr("Stress"), title: tr("Checking…"), detail: tr("Reading your health data"), isMuted: true)
    }

    private func advice(_ level: StressLevel) -> String {
        switch level {
        case .low: tr("You are doing fine. Carry on.")
        case .moderate: tr("A short pause would do you good.")
        case .high: tr("Take a break and breathe slowly a few times.")
        }
    }
}
