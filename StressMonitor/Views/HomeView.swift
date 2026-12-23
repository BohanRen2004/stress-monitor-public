import StressCore
import SwiftUI

struct HomeView: View {
    @Environment(StressViewModel.self) private var model

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 14) {
                        content
                        if model.phase != .idle, model.phase != .loading {
                            WellbeingCard().id("feel")
                            FeelingInsightCard().id("insight")
                        }
                        DisclaimerView()
                    }
                    .padding(.horizontal)
                    .padding(.bottom)
                }
                .screenBackground()
                .navigationTitle(tr("Stress"))
                .refreshable { await model.load() }
                .task {
                    #if DEBUG
                    if DemoLaunch.isEnabled {
                        model.loadDemo()
                        if let target = DemoLaunch.scrollTarget {
                            try? await Task.sleep(for: .milliseconds(500))
                            proxy.scrollTo(target, anchor: .top)
                        }
                        return
                    }
                    #endif
                    if model.phase == .idle { await model.load() }
                }
                #if DEBUG
                .toolbar {
                    if !DemoLaunch.isEnabled {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(tr("Demo data")) { model.loadDemo() }
                        }
                    }
                }
                #endif
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle, .loading:
            ProgressView().padding(.top, 80)

        case .unavailable(let message):
            MessageCard(title: tr("Health data unavailable"), message: message)

        case .failed(let message):
            MessageCard(title: tr("Could not read Health data"), message: message)

        case .noData:
            NoDataCard { await model.load() }

        case .collecting(let days, let needed):
            MessageCard(
                title: tr("Learning your baseline"),
                message: tr("Wear your Apple Watch as usual. StressMonitor needs HRV readings from at least %@ days to learn what is normal for you. Days so far: %@.", "\(needed)", "\(days)")
            )

        case .noReadingToday:
            if model.todayAsleepReadings > 0 {
                // There are readings, but all of them from sleep.
                MessageCard(
                    title: tr("No waking HRV reading yet today"),
                    message: tr("Today's readings so far were taken while you were asleep. They count toward recovery, not stress. A stress score appears once Apple Watch measures HRV while you are awake and still.")
                )
            } else {
                MessageCard(
                    title: tr("No HRV reading yet today"),
                    message: tr("Apple Watch measures HRV only while you are still, so it can take a while after you have been moving. If this stays empty, check that StressMonitor can read Heart Rate Variability in Settings > Health > Data Access & Devices.")
                )
            }
            if let baseline = model.baseline {
                MetricsCard(score: nil, baseline: baseline,
                            latestHeartRate: model.latestHeartRate, todayRestingHR: model.todayRestingHR)
            }

        case .ready:
            if let score = model.current, let baseline = model.baseline {
                ScreenSubtitle(isDemo: model.isDemo)
                // Redraws every minute, so the age stays true while the app is open.
                TimelineView(.everyMinute) { context in
                    ScoreCard(score: score, baseline: baseline, calibratedDays: model.baselineConfig.calibratedDays,
                              now: model.demoClock ?? context.date)
                }
                if let comparison = model.comparison {
                    TodaySummaryCard(comparison: comparison, summary: model.daySummary).id("summary")
                }
                TodayTrendChart(scores: model.todayScores, sleep: model.todaySleep,
                                moods: WellbeingLog.shared.moodEntries(on: .now)).id("trend")
                LatestReadingCard(score: score, baseline: baseline).id("reading")
                MetricsCard(score: score, baseline: baseline,
                            latestHeartRate: model.latestHeartRate, todayRestingHR: model.todayRestingHR)
            }
        }
    }
}

struct MessageCard: View {
    let title: String
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            IconBadge(systemImage: "info", tint: Palette.accent, size: 36)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(message).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .card()
    }
}

struct DisclaimerView: View {
    var body: some View {
        Text(tr("StressMonitor estimates physiological stress by comparing your heart rate variability and heart rate with your own recent baseline. Sleep, illness, caffeine, alcohol and exercise also move these numbers. It is not a medical device and does not diagnose any condition."))
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }
}

#Preview {
    HomeView().environment(StressViewModel())
}
