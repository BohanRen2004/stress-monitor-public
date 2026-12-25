import Charts
import StressCore
import SwiftUI

/// What the character saw: the three things behind a reading, each next to
/// what is usual for you.
struct WhyView: View {
    @Environment(StressViewModel.self) private var model
    @Environment(AppRouter.self) private var router

    private struct Fact: Identifiable {
        let id: Int
        let title: String
        let detail: String
        let stands: Bool
    }

    var body: some View {
        if let score = model.current, let baseline = model.baseline {
            let theme = Theme.level(score.level)
            let facts = facts(score, baseline)
            let count = facts.filter(\.stands).count
            DetailPage(theme: theme) {
                VStack(spacing: 0) {
                    Buddy(mood: BuddyMood(score.level), isLively: true).frame(width: 130, height: 130)
                    Headline(
                        title: tr("How I can tell"),
                        detail: count == 0
                            ? tr("%@: everything was about as usual", time(score.date))
                            : tr("%@: your watch noticed %@ of 3 things", time(score.date), "\(count)"),
                        theme: theme
                    )
                    .padding(.bottom, 12)
                    ForEach(facts) { fact in
                        if fact.id > 0 { RowLine(theme: theme) }
                        Finding(title: fact.title, detail: fact.detail, theme: theme)
                    }
                    SmallPrint(text: tr("Coffee, exercise or a short night can do the same. This is an estimate, not a medical check."), theme: theme)
                        .padding(.top, 12)
                        .padding(.bottom, 24)
                    MainButton(title: tr("Got it"), theme: theme) { router.back() }
                    TextLink(title: tr("See the whole day"), theme: theme) { router.open(.day) }.padding(.top, 6)
                }
            }
        } else {
            DetailPage(theme: .unsure) {
                Headline(title: tr("Nothing measured yet"), theme: .unsure).padding(.top, 40)
            }
        }
    }

    private func time(_ date: Date) -> String {
        date.formatted(.dateTime.hour().minute().locale(L10n.locale))
    }

    private func facts(_ score: StressScore, _ baseline: Baseline) -> [Fact] {
        let threshold = ReadingInsight.threshold
        var facts: [Fact] = []

        if let heartRate = score.heartRate {
            let z = isClear(heartRate, baseline.readingHRMedian) ? score.heartRateZ ?? 0 : 0
            let now = "\(Int(heartRate.rounded()))"
            facts.append(Fact(
                id: 0,
                title: z >= threshold ? tr("Your heart beats faster") : z <= -threshold ? tr("Your heart beats slower") : tr("Your heartbeat is as usual"),
                detail: baseline.readingHRMedian.map { tr("%@ beats a minute, usually %@", now, "\(Int($0.rounded()))") }
                    ?? tr("%@ beats a minute", now),
                stands: z >= threshold
            ))
        }

        let numbers = tr("The gaps vary by %@ ms now, usually %@ ms", "\(Int(score.hrvMs.rounded()))", "\(Int(baseline.hrvMedianMs.rounded()))")
        facts.append(Fact(
            id: facts.count,
            title: score.hrvZ <= -threshold ? tr("Your heartbeat is too even")
                : score.hrvZ >= threshold ? tr("Your heartbeat is nicely varied") : tr("Your rhythm is as usual"),
            detail: tr("Under stress, the gaps between heartbeats become more alike.") + "\n" + numbers,
            stands: score.hrvZ <= -threshold
        ))

        if let resting = model.todayRestingHR {
            let z = isClear(resting, baseline.restingHRMedian) ? score.restingHRZ ?? 0 : 0
            let now = "\(Int(resting.rounded()))"
            facts.append(Fact(
                id: facts.count,
                title: z >= threshold ? tr("Fast even at rest") : z <= -threshold ? tr("Slow at rest, which is good") : tr("At rest, as usual"),
                detail: baseline.restingHRMedian.map { tr("%@ beats a minute, usually %@", now, "\(Int($0.rounded()))") }
                    ?? tr("%@ beats a minute", now),
                stands: z >= threshold
            ))
        }
        return facts
    }

    /// A heartbeat within a few beats of the usual one is not worth naming
    /// as a reason, however steady the usual one is.
    private func isClear(_ beats: Double, _ usual: Double?) -> Bool {
        guard let usual else { return true }
        return abs(beats.rounded() - usual.rounded()) >= 5
    }
}

/// Today from midnight to midnight: one line, higher is tenser.
struct DayView: View {
    @Environment(StressViewModel.self) private var model

    var body: some View {
        let theme = Theme.plain
        let entries = WellbeingLog.shared.moodEntries(on: model.demoClock ?? .now)
        DetailPage(theme: theme) {
            VStack(spacing: 0) {
                Headline(title: headline, detail: tr("Measured %@ times while awake", "\(model.todayScores.count)"), theme: theme)
                if !model.todayScores.isEmpty {
                    DayLine(scores: model.todayScores, sleep: model.todaySleep)
                        .frame(height: 230)
                        .padding(.top, 28)
                    SmallPrint(text: tr("Higher means tenser. Purple is when you slept."), theme: theme)
                        .padding(.top, 12)
                        .padding(.bottom, 20)
                    if let score = model.current {
                        FactRow(title: tr("Last score"), value: tr("%@ of 100", "\(score.value)"), theme: theme)
                        RowLine(theme: theme)
                    }
                }
                if let comparison = model.comparison {
                    if let today = comparison.todayHRV {
                        FactRow(title: tr("Gaps between heartbeats"), value: pair(today, comparison.recentHRV),
                                detail: tr("Today's average (HRV, ms). Higher is more relaxed."), theme: theme)
                        RowLine(theme: theme)
                    }
                    if let today = comparison.todayRestingHR {
                        FactRow(title: tr("Heartbeat at rest"), value: pair(today, comparison.recentRestingHR),
                                detail: tr("Beats a minute. Lower is more relaxed."), theme: theme)
                        RowLine(theme: theme)
                    }
                }
                ForEach(entries.reversed()) { entry in
                    FeelingRow(entry: entry, theme: theme)
                }
            }
        }
    }

    private func pair(_ today: Double, _ recent: Double?) -> String {
        let now = "\(Int(today.rounded()))"
        guard let recent else { return now }
        return tr("Today %@, usually %@", now, "\(Int(recent.rounded()))")
    }

    private var headline: String {
        switch model.daySummary?.headline {
        case .calm: tr("A calm day so far")
        case .mixed: tr("Ups and downs today")
        case .tense: tr("A tense day so far")
        case .rising: tr("Tenser as the day goes on")
        case .easing: tr("Slowly easing off")
        case nil: tr("Nothing measured yet")
        }
    }
}

/// A check-in: the face, when, and the score at that moment.
struct FeelingRow: View {
    let entry: MoodEntry
    let theme: Theme

    var body: some View {
        HStack(spacing: 14) {
            Buddy(mood: BuddyMood(entry.mood)).frame(width: 48, height: 48)
            Text(tr("You felt: %@", entry.mood.title)).font(.body.weight(.bold)).foregroundStyle(theme.ink)
            Spacer(minLength: 8)
            Text(entry.date.formatted(.dateTime.hour().minute().locale(L10n.locale)))
                .font(.callout)
                .foregroundStyle(theme.sub)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

private struct DayLine: View {
    let scores: [StressScore]
    let sleep: [DateInterval]

    private var day: ClosedRange<Date> {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: scores.first?.date ?? .now)
        // Not a fixed 24 h: DST days are 23 or 25 hours long.
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(24 * 3600)
        return start...end
    }

    var body: some View {
        let theme = Theme.plain
        Chart {
            ForEach(sleep, id: \.start) { interval in
                RectangleMark(
                    xStart: .value("Asleep", max(interval.start, day.lowerBound)),
                    xEnd: .value("Awake", min(interval.end, day.upperBound)),
                    yStart: .value("Low", 0),
                    yEnd: .value("High", 100)
                )
                .foregroundStyle(Palette.fixed(0x807CE6).opacity(0.18))
            }
            ForEach(scores) { score in
                LineMark(x: .value("Time", score.date), y: .value("Stress", score.value))
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                    .foregroundStyle(theme.line)
            }
            ForEach(scores) { score in
                PointMark(x: .value("Time", score.date), y: .value("Stress", score.value))
                    .symbolSize(scores.count > 30 ? 40 : 150)
                    .foregroundStyle(score.level.solid)
            }
        }
        .chartXScale(domain: day)
        .chartYScale(domain: 0...100)
        .chartYAxis {
            AxisMarks(position: .leading, values: [15, 55, 90]) { value in
                AxisValueLabel {
                    let position = value.as(Int.self) ?? 0
                    Text(position < 40 ? tr("Relaxed") : position < 70 ? tr("A bit tense") : tr("Tense"))
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: 6)) { value in
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text("\(Calendar.current.component(.hour, from: date)):00")
                    }
                }
            }
        }
    }
}
