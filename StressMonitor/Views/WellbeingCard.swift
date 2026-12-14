import StressCore
import SwiftUI

/// "How do you feel?" in one tap, today's check-ins next to the stress
/// estimate at that moment, and a short breathing exercise. Check-ins and
/// sessions from the Watch show up here too.
struct WellbeingCard: View {
    @Environment(StressViewModel.self) private var model
    @State private var showsBreathing = DemoLaunch.isEnabled && DemoLaunch.sheet == "breathe"

    private var log: WellbeingLog { WellbeingLog.shared }

    /// Only a reading from the last 4 hours describes "right now", as on the Watch.
    private var freshScore: StressScore? {
        guard model.phase == .ready, let score = model.current,
              model.isDemo || ReadingFreshness(readingDate: score.date, now: .now) == .fresh else { return nil }
        return score
    }

    var body: some View {
        let today = Date.now
        let entries = log.moodEntries(on: today)
        let breathingMinutes = Int((log.breathingSeconds(on: today) / 60).rounded())

        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: tr("How you feel"), systemImage: "face.smiling", tint: Palette.good)

            Text(tr("How do you feel right now?"))
                .font(.subheadline)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                ForEach(Array(Mood.allCases.reversed())) { mood in
                    Button {
                        log.log(mood, stress: freshScore?.value)
                        Haptics.success()
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: mood.systemImage)
                                .font(.title2)
                                .frame(height: 30)
                            Text(mood.title)
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .foregroundStyle(mood.tint)
                        .background(mood.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(mood.title)
                }
            }

            if !entries.isEmpty {
                VStack(spacing: 8) {
                    ForEach(entries.reversed()) { entry in
                        HStack(spacing: 10) {
                            Image(systemName: entry.mood.systemImage)
                                .foregroundStyle(entry.mood.tint)
                                .frame(width: 24)
                            Text(entry.mood.title).font(.subheadline.weight(.semibold))
                            Text(entry.date.formatted(.dateTime.hour().minute().locale(L10n.locale)))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let stress = entry.stress {
                                Pill(text: tr("Stress %@", "\(stress)"), tint: StressLevel(score: stress).color)
                            }
                        }
                    }
                }
                Text(tr("Logging how you feel shows, over time, how well the estimate matches what you notice."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            HStack(spacing: 12) {
                IconBadge(systemImage: "wind", tint: Palette.calm, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("Breathe")).font(.headline)
                    Text(tr("%@ min today", "\(breathingMinutes)"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(tr("Start")) { showsBreathing = true }
                    .buttonStyle(.bordered)
                    .tint(Palette.calm)
            }

            if freshScore?.level == .high {
                Label(tr("Stress is high right now. A minute of slow breathing may help you settle."), systemImage: "sparkles")
                    .font(.subheadline)
                    .foregroundStyle(Palette.calm)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.calm.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .card()
        .sheet(isPresented: $showsBreathing) {
            NavigationStack { BreathingView() }
                .presentationDetents([.large])
        }
    }
}
