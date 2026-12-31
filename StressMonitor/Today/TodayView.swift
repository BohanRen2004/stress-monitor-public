import StressCore
import SwiftUI

/// The first screen: how you are right now, in a face, a few words and one
/// thing to do about it.
struct TodayView: View {
    @Environment(StressViewModel.self) private var model
    @Environment(TodayViewModel.self) private var recovery
    @Environment(AppRouter.self) private var router

    var body: some View {
        // Redraws every minute, so the age stays true while the app is open.
        TimelineView(.everyMinute) { context in
            let now = model.demoClock ?? context.date
            RootPage(theme: theme(now: now), showsPlan: true, refresh: {
                await model.load()
                await recovery.load()
            }) { size in
                content(size: size, now: now)
            }
        }
    }

    private func isFresh(_ score: StressScore, now: Date) -> Bool {
        ReadingFreshness(readingDate: score.date, now: now) == .fresh
    }

    private func theme(now: Date) -> Theme {
        guard model.phase == .ready, let score = model.current, isFresh(score, now: now) else { return .unsure }
        return .level(score.level)
    }

    @ViewBuilder
    private func content(size: CGSize, now: Date) -> some View {
        switch model.phase {
        case .idle, .loading:
            WaitingContent(title: tr("One moment…"), detail: tr("Checking your watch’s readings"), size: size)
        case .unavailable(let message):
            WaitingContent(title: tr("I need an iPhone with an Apple Watch"), detail: message, size: size)
        case .failed(let message):
            WaitingContent(title: tr("I couldn’t read your health data"), detail: message,
                           button: tr("Try again"), action: { Task { await model.load() } }, size: size)
        case .noData:
            NoDataContent(size: size) { await model.load() }
        case .collecting(let days, let needed):
            WaitingContent(title: tr("I’m getting to know you"),
                           detail: tr("Day %@ of %@. Just keep wearing your watch. Your stress will show up here.", "\(days)", "\(needed)"),
                           progress: Double(days) / Double(max(needed, 1)), size: size)
        case .noReadingToday:
            WaitingContent(
                title: tr("I haven’t seen you today"),
                detail: model.todayAsleepReadings > 0
                    ? tr("So far I only have readings from while you slept, and those don’t count toward stress.")
                    : tr("Your watch takes readings on its own when you’re awake and sitting still."),
                button: tr("How to get a reading"), action: { router.open(.measure) },
                // Someone ill in bed has no reading taken awake yet.
                link: tr("Feeling off? Tell me"), linkAction: { router.open(.talk) }, size: size
            )
        case .ready:
            if let score = model.current {
                ready(score, isFresh: isFresh(score, now: now), now: now, size: size)
            }
        }
    }

    private func ready(_ score: StressScore, isFresh: Bool, now: Date, size: CGSize) -> some View {
        let theme: Theme = isFresh ? .level(score.level) : .unsure
        let side = min(230, max(130, size.height * 0.27))
        return VStack(spacing: 0) {
            Headline(title: isFresh ? score.level.headline : tr("I’m not sure how you are now"),
                     // "You’re a bit stressed" has to stay on one line.
                     size: isFresh ? (L10n.isChinese ? 48 : 37) : 36, theme: theme)
            if isFresh {
                Text(tr("%@. %@", StressScale.comparison(score.value), advice(score.level)))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(theme.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            StressScale(value: isFresh ? score.value : nil, theme: theme)
                .padding(.horizontal, 6)
                .padding(.top, 16)

            Spacer(minLength: 0)
            Buddy(mood: isFresh ? BuddyMood(score.level) : .unsure, isLively: true)
                .frame(width: side, height: side)
            Spacer(minLength: 0)

            HStack(spacing: 6) {
                Text(isFresh
                     ? tr("Measured %@", timeAgo(score.date, now: now))
                     : tr("Last reading %@: %@", timeAgo(score.date, now: now), score.level.phrase))
                Button { router.open(.why) } label: {
                    Text(tr("Why?")).fontWeight(.bold).underline().foregroundStyle(theme.ink)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(Press())
            }
            .font(.subheadline)
            .foregroundStyle(theme.sub)
            .padding(.bottom, 6)

            if !isFresh {
                MainButton(title: tr("How to get a reading"), theme: theme) { router.open(.measure) }
            } else if score.level == .low {
                MainButton(title: tr("Log how I feel"), theme: theme) { router.open(.feel) }
            } else {
                MainButton(title: tr("Breathe for 1 minute"), theme: theme) { router.open(.breathe) }
            }

            Button { router.openDay(nil) } label: {
                VStack(spacing: 6) {
                    HStack {
                        Text(tr("The whole day")).font(.body.weight(.heavy))
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).opacity(0.6)
                    }
                    .foregroundStyle(theme.ink)
                    DayStrip(now: now, latest: score, isFresh: isFresh, theme: theme)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(Press())
            .accessibilityHint(tr("Shows your whole day"))
            .padding(.top, 16)

            // Side by side, or one under the other with large text.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { choices(score, isFresh: isFresh, theme: theme) }
                VStack(spacing: 8) { choices(score, isFresh: isFresh, theme: theme) }
            }
            .padding(.top, 12)
            .padding(.bottom, 8)
        }
        .frame(minHeight: size.height)
    }

    @ViewBuilder
    private func choices(_ score: StressScore, isFresh: Bool, theme: Theme) -> some View {
        if isFresh, score.level == .low {
            PillButton(title: tr("Breathe"), systemImage: "wind", theme: theme) { router.open(.breathe) }
        } else {
            PillButton(title: tr("Log my mood"), systemImage: "face.smiling", theme: theme) { router.open(.feel) }
        }
        PillButton(title: tr("Feeling off?"), systemImage: "bubble.left", theme: theme) { router.open(.talk) }
    }

    private func advice(_ level: StressLevel) -> String {
        switch level {
        case .low: tr("Keep it up.")
        case .moderate: tr("Take a short walk.")
        case .high: tr("Take a break.")
        }
    }
}

// MARK: - The day in four characters

/// The parts of a day, as people name them.
enum DayPart: CaseIterable {
    case night, morning, noon, afternoon, evening

    var hours: Range<Int> {
        switch self {
        case .night: 0..<5
        case .morning: 5..<11
        case .noon: 11..<14
        case .afternoon: 14..<18
        case .evening: 18..<24
        }
    }

    var title: String {
        switch self {
        case .night: tr("Overnight")
        case .morning: tr("Morning")
        case .noon: tr("Midday")
        case .afternoon: tr("Afternoon")
        case .evening: tr("Evening")
        }
    }
}

/// The last three parts of today, and now.
private struct DayStrip: View {
    @Environment(StressViewModel.self) private var model
    let now: Date
    let latest: StressScore
    let isFresh: Bool
    let theme: Theme

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(started, id: \.window) { item in
                let state = state(item.window)
                SmallBuddy(mood: state.mood, title: item.part.title, word: state.word, theme: theme)
            }
            SmallBuddy(mood: isFresh ? BuddyMood(latest.level) : .unsure, title: tr("Now"),
                       word: isFresh ? latest.level.word : tr("No reading"), theme: theme)
        }
        .contentShape(Rectangle())
    }

    /// After midnight these can be parts of the evening before, for as long
    /// as today goes on (`StressAnalysis.dayStart`).
    private var started: [(part: DayPart, window: DateInterval)] {
        let calendar = Calendar.current
        let days = Set([model.dayStart, now].map { calendar.startOfDay(for: $0) }).sorted()
        let parts = days.flatMap { day in
            DayPart.allCases.compactMap { part -> (part: DayPart, window: DateInterval)? in
                guard let from = calendar.date(byAdding: .hour, value: part.hours.lowerBound, to: day),
                      let to = calendar.date(byAdding: .hour, value: part.hours.upperBound, to: day),
                      from <= now, to > model.dayStart else { return nil }
                return (part, DateInterval(start: from, end: to))
            }
        }
        return Array(parts.suffix(3))
    }

    private func state(_ window: DateInterval) -> (mood: BuddyMood, word: String) {
        let values = model.todayScores.filter { $0.date >= window.start && $0.date < window.end }.map(\.value)
        if !values.isEmpty {
            let level = StressLevel(score: Int((Double(values.reduce(0, +)) / Double(values.count)).rounded()))
            return (BuddyMood(level), level.word)
        }
        let asleep = model.todaySleep.compactMap { $0.intersection(with: window)?.duration }.reduce(0, +)
        if asleep >= window.duration / 2 { return (.sleepy, tr("Asleep")) }
        return (.unsure, tr("No reading"))
    }
}

// MARK: - Nothing in Health

/// iOS never tells an app whether reading was denied, so this names the usual
/// reason first and says what else it can be.
struct NoDataContent: View {
    let size: CGSize
    let retry: () async -> Void
    @Environment(\.openURL) private var openURL
    @State private var isRetrying = false

    /// The name iOS lists the app under, which follows the system language.
    private var appName: String {
        Bundle.main.localizedInfoDictionary?["CFBundleDisplayName"] as? String
            ?? Bundle.main.infoDictionary?["CFBundleDisplayName"] as? String
            ?? "Phewy"
    }

    var body: some View {
        let theme = Theme.unsure
        VStack(spacing: 0) {
            Headline(title: tr("I can’t see your data yet"), detail: tr("Access to Health is probably off"), size: 42, theme: theme)
            Spacer(minLength: 8)
            Buddy(mood: .unsure, face: .uneasy, isLively: true)
                .frame(width: min(190, size.height * 0.28), height: min(190, size.height * 0.28))
            Spacer(minLength: 8)
            StepList(steps: [
                tr("Open Settings and go back to the main list"),
                tr("Tap Privacy & Security, then Health"),
                tr("Tap %@, turn everything on, and come back here", appName),
            ], theme: theme)
            Text(tr("Already on? Then wear your watch and sit still for a while. Your first reading can take a few hours."))
                .font(.subheadline)
                .foregroundStyle(theme.sub)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 14)
            Spacer(minLength: 18)
            MainButton(title: tr("Open Settings"), theme: theme) {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            TextLink(title: isRetrying ? tr("Checking…") : tr("I did it, check again"), theme: theme) {
                isRetrying = true
                Task {
                    await retry()
                    isRetrying = false
                }
            }
            .disabled(isRetrying)
            .padding(.vertical, 6)
        }
        .frame(minHeight: size.height)
    }
}

struct StepList: View {
    let steps: [String]
    let theme: Theme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text("\(index + 1)").font(.body.weight(.heavy))
                    Text(step).font(.body).lineSpacing(3)
                }
                .foregroundStyle(theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// How to get a new reading now instead of waiting for one.
struct MeasureView: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        let theme = Theme.unsure
        DetailPage(theme: theme) {
            VStack(spacing: 28) {
                Buddy(mood: .calm, isLively: true).frame(width: 150, height: 150)
                Headline(title: tr("Let me take a look"), detail: tr("It takes about 1 minute on your watch"), theme: theme)
                StepList(steps: [
                    tr("Sit down and make sure your watch fits snugly"),
                    tr("On your watch, open the Mindfulness app and do a 1-minute Breathe session"),
                    tr("Come back here and pull down to refresh"),
                ], theme: theme)
                SmallPrint(text: tr("Or just wait. Your watch takes readings on its own when you sit still, but not while you’re moving."), theme: theme)
                MainButton(title: tr("Got it"), theme: theme) { router.back() }
            }
        }
    }
}
