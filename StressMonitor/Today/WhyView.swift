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
                            ? tr("At %@, everything looked about the same as usual", time(score.date))
                            : tr("At %@, your watch picked up %@ of 3 signs", time(score.date), "\(count)"),
                        theme: theme
                    )
                    .padding(.bottom, 12)
                    ForEach(facts) { fact in
                        if fact.id > 0 { RowLine(theme: theme) }
                        Finding(title: fact.title, detail: fact.detail, theme: theme)
                    }
                    SmallPrint(text: tr("Coffee, exercise, or a short night can look the same. This is an estimate, not medical advice."), theme: theme)
                        .padding(.top, 12)
                        .padding(.bottom, 24)
                    MainButton(title: tr("Got it"), theme: theme) { router.back() }
                    TextLink(title: tr("See my whole day"), theme: theme) { router.openDay(nil) }.padding(.top, 6)
                }
            }
        } else {
            DetailPage(theme: .unsure) {
                Headline(title: tr("No readings yet"), theme: .unsure).padding(.top, 40)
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
                title: z >= threshold ? tr("Your heart is beating faster") : z <= -threshold ? tr("Your heart is beating slower") : tr("Your heart rate is as usual"),
                detail: baseline.readingHRMedian.map { tr("%@ beats per minute, usually %@", now, "\(Int($0.rounded()))") }
                    ?? tr("%@ beats per minute", now),
                stands: z >= threshold
            ))
        }

        let numbers = tr("Your HRV is %@ ms now, usually %@ ms", "\(Int(score.hrvMs.rounded()))", "\(Int(baseline.hrvMedianMs.rounded()))")
        facts.append(Fact(
            id: facts.count,
            title: score.hrvZ <= -threshold ? tr("Your HRV is down")
                : score.hrvZ >= threshold ? tr("Your HRV is up, which is good") : tr("Your HRV is as usual"),
            detail: tr("When you’re stressed, the time between heartbeats varies less.") + "\n" + numbers,
            stands: score.hrvZ <= -threshold
        ))

        if let resting = model.todayRestingHR {
            let z = isClear(resting, baseline.restingHRMedian) ? score.restingHRZ ?? 0 : 0
            let now = "\(Int(resting.rounded()))"
            facts.append(Fact(
                id: facts.count,
                title: z >= threshold ? tr("Your resting heart rate is up") : z <= -threshold ? tr("Your resting heart rate is nice and low") : tr("Your resting heart rate is as usual"),
                detail: baseline.restingHRMedian.map { tr("%@ beats per minute, usually %@", now, "\(Int($0.rounded()))") }
                    ?? tr("%@ beats per minute", now),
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

/// One day from midnight to midnight: seven characters to pick the day, one
/// line where higher is tenser, and what else happened.
struct DayView: View {
    @Environment(StressViewModel.self) private var model
    @Environment(TrendsViewModel.self) private var trends
    @Environment(AppRouter.self) private var router

    private var calendar: Calendar { .current }
    private var today: Date { calendar.startOfDay(for: model.demoClock ?? .now) }

    var body: some View {
        let theme = Theme.plain
        let day = router.day.map { calendar.startOfDay(for: $0) } ?? today
        let isToday = day == today
        let scores = isToday ? model.todayScores : trends.scores(on: day)
        DetailPage(theme: theme) {
            VStack(spacing: 0) {
                if let patterns = trends.patterns {
                    DayPicker(days: patterns.days.suffix(7).map { ($0.day, $0.day == today ? model.todayLevel ?? $0.level : $0.level) },
                              today: today, selected: day, theme: theme) { picked in
                        withAnimation(.snappy) { router.day = picked }
                    }
                    .padding(.bottom, 18)
                }
                Headline(title: isToday ? todayHeadline : headline(day), detail: detail(day, isToday: isToday, scores: scores), theme: theme)
                if !scores.isEmpty {
                    DayLine(hours: (isToday ? model.chartDay : nil) ?? hours(of: day), scores: scores,
                            sleep: isToday ? model.todaySleep : trends.sleep(on: day))
                        // Another day starts without a picked point.
                        .id(day)
                        .padding(.top, 24)
                }
                DayFacts(day: day, isToday: isToday, theme: theme).padding(.top, 20)
            }
        }
        .task {
            // Opened from Today, before the Trends tab has been.
            guard !DemoLaunch.isEnabled, trends.phase == .idle else { return }
            await trends.load()
        }
    }

    private func hours(of day: Date) -> ClosedRange<Date> {
        // Not a fixed 24 h: DST days are 23 or 25 hours long.
        day...(calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(24 * 3600))
    }

    private var todayHeadline: String {
        switch model.daySummary?.headline {
        case .calm: tr("A calm day so far")
        case .mixed: tr("Some ups and downs today")
        case .tense: tr("A stressful day so far")
        case .rising: tr("Your stress is building")
        case .peaked: tr("Stressed earlier, a bit calmer now")
        case .easing: tr("You’re winding down")
        case nil: tr("No readings yet")
        }
    }

    private func headline(_ day: Date) -> String {
        let name = day.formatted(.dateTime.weekday(.wide).locale(L10n.locale))
        switch trends.patterns?.days.first(where: { $0.day == day })?.level {
        case .low: return tr("%@ was calm", name)
        case .moderate: return tr("%@ was a bit stressful", name)
        case .high: return tr("%@ was stressful", name)
        case nil: return tr("No readings on %@", name)
        }
    }

    private func detail(_ day: Date, isToday: Bool, scores: [StressScore]) -> String? {
        if isToday { return tr("Readings while awake: %@", "\(model.todayScores.count)") }
        guard !scores.isEmpty else { return tr("Wear your watch while you’re awake.") }
        return dayPeakText(level: trends.patterns?.days.first { $0.day == day }?.level, peak: trends.patterns?.peak(on: day))
    }
}

/// "Most stressed around 7 PM", for a day that is over or under way.
func dayPeakText(level: StressLevel?, peak: StressPatterns.HourCell?) -> String {
    guard let peak else { return tr("No readings while awake") }
    if peak.level == .low { return tr("Calm all day") }
    if level == .low { return tr("Mostly calm, peaked around %@", hourName(peak.hour)) }
    return tr("Most stressed around %@", hourName(peak.hour))
}

/// The last seven days as small characters. A tap shows that day.
private struct DayPicker: View {
    let days: [(day: Date, level: StressLevel?)]
    let today: Date
    let selected: Date
    let theme: Theme
    let pick: (Date) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(days, id: \.day) { item in
                let isSelected = item.day == selected
                Button { pick(item.day) } label: {
                    VStack(spacing: 2) {
                        Buddy(mood: item.level.map { BuddyMood($0) } ?? .unsure).frame(width: 38, height: 38)
                        Text(item.day == today ? tr("Today") : item.day.formatted(.dateTime.weekday(.abbreviated).locale(L10n.locale)))
                            .font(.footnote.weight(isSelected ? .heavy : .medium))
                            .foregroundStyle(isSelected ? theme.ink : theme.sub)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, minHeight: 68)
                    .background(isSelected ? theme.line : .clear, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(Press())
                .accessibilityElement(children: .combine)
                .accessibilityValue(item.level?.word ?? tr("No reading"))
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(.horizontal, -10)
    }
}

/// Sleep, steps, breathing, heartbeat and feelings of one day, each against
/// what is usual. Rows without data are left out.
private struct DayFacts: View {
    @Environment(StressViewModel.self) private var model
    @Environment(TrendsViewModel.self) private var trends
    @Environment(TodayViewModel.self) private var today
    let day: Date
    let isToday: Bool
    let theme: Theme

    private struct Fact: Identifiable {
        let title: String
        let value: String
        var detail: String?
        var id: String { title }
    }

    var body: some View {
        let facts = facts
        let entries = WellbeingLog.shared.moodEntries(on: day)
        VStack(spacing: 0) {
            if !facts.isEmpty || !entries.isEmpty {
                Text(isToday ? tr("Also today") : tr("Also that day"))
                    .font(.title2.weight(.heavy))
                    .foregroundStyle(theme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(facts) { fact in
                FactRow(title: fact.title, value: fact.value, detail: fact.detail, theme: theme)
                RowLine(theme: theme)
            }
            ForEach(entries.reversed()) { entry in
                FeelingRow(entry: entry, theme: theme)
            }
        }
    }

    private var facts: [Fact] {
        var facts: [Fact] = []
        if let night = trends.night(on: day) {
            let word = trends.usualSleep.map { usual in
                compare(night.asleep - usual, least: 30 * 60, more: tr("longer than usual"), less: tr("shorter than usual"))
            }
            facts.append(Fact(title: tr("Sleep"), value: join(formatDuration(night.asleep), word),
                              detail: sleepTimes(night, day: day)))
        }
        if let steps = today.activity.first(where: { $0.day == day })?.steps {
            let usual = ActivityStanding.make(days: today.activity, today: model.demoClock ?? .now).steps.usual
            // Today is not over, so it is not compared yet.
            let word = isToday ? nil : usual.map { usual in
                compare(steps - usual, least: usual * 0.2, more: tr("more than usual"), less: tr("less than usual"))
            }
            facts.append(Fact(title: tr("Walking"), value: join(tr("%@ steps", stepText(steps)), word)))
        }
        let breathing = Int((WellbeingLog.shared.breathingSeconds(on: day) / 60).rounded())
        if breathing > 0 {
            facts.append(Fact(title: tr("Breathing exercises"), value: tr("%@ min", "\(breathing)")))
        }
        let numbers = heartNumbers
        if let hrv = numbers.hrv, let usual = numbers.usualHRV {
            facts.append(Fact(
                title: tr("HRV"),
                value: compare(hrv - usual, least: usual * 0.1, more: tr("higher than usual"), less: tr("lower than usual")),
                detail: tr("%@ ms on average, usually %@. Higher is calmer.", "\(Int(hrv.rounded()))", "\(Int(usual.rounded()))")
            ))
        }
        if let resting = numbers.resting, let usual = numbers.usualResting {
            facts.append(Fact(
                title: tr("Resting heart rate"),
                value: compare(resting - usual, least: 3, more: tr("faster than usual"), less: tr("slower than usual")),
                detail: tr("%@ beats per minute, usually %@", "\(Int(resting.rounded()))", "\(Int(usual.rounded()))")
            ))
        }
        return facts
    }

    private var heartNumbers: (hrv: Double?, usualHRV: Double?, resting: Double?, usualResting: Double?) {
        if isToday, let comparison = model.comparison {
            return (comparison.todayHRV, comparison.recentHRV, comparison.todayRestingHR, comparison.recentRestingHR)
        }
        let summary = trends.patterns?.days.first { $0.day == day }
        return (summary?.averageHRVMs, trends.patterns?.hrv.all, summary?.restingHR, trends.patterns?.restingHR.all)
    }

    private func compare(_ difference: Double, least: Double, more: String, less: String) -> String {
        if abs(difference) < least { return tr("as usual") }
        return difference > 0 ? more : less
    }

    private func join(_ amount: String, _ word: String?) -> String {
        word.map { tr("%@, %@", amount, $0) } ?? amount
    }
}

/// "5,600".
func stepText(_ steps: Double) -> String {
    Int(steps.rounded()).formatted(.number.locale(L10n.locale))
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
    let hours: ClosedRange<Date>
    let scores: [StressScore]
    let sleep: [DateInterval]

    /// Where the finger is; nil once it lifts.
    @State private var touched: Date?
    /// The reading picked last, which stays.
    @State private var picked: StressScore?
    private let theme = Theme.plain

    var body: some View {
        VStack(spacing: 12) {
            chart.frame(height: 210)
            if let picked {
                HStack(spacing: 8) {
                    Buddy(mood: BuddyMood(picked.level)).frame(width: 32, height: 32)
                    Text(tr("%@: %@", picked.date.formatted(.dateTime.hour().minute().locale(L10n.locale)), picked.level.phrase))
                        .font(.body.weight(.bold))
                        .foregroundStyle(theme.ink)
                }
                .accessibilityElement(children: .combine)
            }
            SmallPrint(text: tr("Higher means more stressed. Purple is when you slept. Tap a dot for details."), theme: theme)
        }
        .onChange(of: touched) { _, date in
            guard let date else { return }
            picked = scores.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
        }
        #if DEBUG
        .onAppear { if DemoLaunch.scrollTarget == "point" { picked = scores.dropLast().last } }
        #endif
    }

    private var chart: some View {
        Chart {
            ForEach(sleep, id: \.start) { interval in
                RectangleMark(
                    xStart: .value("Asleep", max(interval.start, hours.lowerBound)),
                    xEnd: .value("Awake", min(interval.end, hours.upperBound)),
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
            if let picked {
                RuleMark(x: .value("Time", picked.date))
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    .foregroundStyle(theme.ink.opacity(0.35))
                PointMark(x: .value("Time", picked.date), y: .value("Stress", picked.value))
                    .symbolSize(320)
                    .foregroundStyle(picked.level.solid)
            }
        }
        .chartXSelection(value: $touched)
        .chartXScale(domain: hours)
        .chartYScale(domain: 0...100)
        .chartYAxis {
            AxisMarks(position: .leading, values: [15, 55, 90]) { value in
                AxisValueLabel {
                    let position = value.as(Int.self) ?? 0
                    Text(position < 40 ? tr("Calm") : position < 70 ? tr("A bit stressed") : tr("Stressed"))
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: 6)) { value in
                // Centered on its hour; by default the label starts there
                // and everything seems to happen an hour early.
                AxisValueLabel(centered: false, anchor: .top) {
                    if let date = value.as(Date.self) {
                        let hour = Calendar.current.component(.hour, from: date)
                        Text(L10n.isChinese ? "\(hour):00" : clockHour(hour))
                    }
                }
            }
        }
    }
}
