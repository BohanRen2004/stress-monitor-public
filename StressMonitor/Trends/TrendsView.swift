import Charts
import StressCore
import SwiftUI

/// When you get tense: characters standing on columns through a usual day, and
/// three answers to look further into.
struct TrendsView: View {
    @Environment(TrendsViewModel.self) private var model
    @Environment(StressViewModel.self) private var stress
    @Environment(TodayViewModel.self) private var today
    @Environment(AppRouter.self) private var router
    @State private var selected: Int?

    var body: some View {
        RootPage(theme: model.phase == .loaded ? .plain : .unsure, refresh: reload) { size in
            content(size: size)
        }
        .task {
            guard !DemoLaunch.isEnabled else { return }
            if model.phase == .idle { await model.load() }
            if today.phase == .idle { await today.load() }
        }
    }

    private func reload() async {
        await model.load()
        await today.load()
    }

    @ViewBuilder
    private func content(size: CGSize) -> some View {
        switch model.phase {
        case .idle, .loading:
            WaitingContent(title: tr("One moment…"), detail: tr("Looking at the last 30 days"), size: size)
        case .unavailable:
            WaitingContent(title: tr("I need an iPhone with an Apple Watch"), detail: tr("This device has no health data."), size: size)
        case .failed(let message):
            WaitingContent(title: tr("I couldn’t read your health data"), detail: message,
                           button: tr("Try again"), action: { Task { await model.load() } }, size: size)
        case .noData:
            NoDataContent(size: size) { await model.load() }
        case .collecting(let days, let needed):
            WaitingContent(title: tr("I’m getting to know you"),
                           detail: tr("Day %@ of %@. Just keep wearing your watch. Your stress will show up here.", "\(days)", "\(needed)"),
                           size: size)
        case .empty:
            WaitingContent(title: tr("No readings in the last 30 days"), detail: tr("Wear your watch while you’re awake and I’ll pick it back up."), size: size)
        case .loaded:
            if let patterns = model.patterns { loaded(patterns, size: size) }
        }
    }

    private func loaded(_ patterns: StressPatterns, size: CGSize) -> some View {
        let theme = Theme.plain
        return VStack(spacing: 0) {
            Headline(title: headline(patterns), detail: detail(patterns), size: 40, theme: theme)
            Spacer(minLength: 16)
            BlockColumns(blocks: patterns.blocks, highlighted: selected ?? patterns.mostTenseBlock?.startHour,
                         // What the headline, the caption and the rows leave free.
                         room: min(max(size.height - 460, 120), 300), theme: theme) { hour in
                withAnimation(.snappy) { selected = selected == hour ? nil : hour }
            }
            Text(caption(patterns))
                .font(.footnote)
                .foregroundStyle(theme.sub)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
            Spacer(minLength: 16)
            LinkRow(title: tr("Last 7 days"), value: weekAnswer(patterns), theme: theme) { router.open(.week) }
            RowLine(theme: theme)
            LinkRow(title: tr("Last 30 days"), value: patterns.calmDays == 1 ? tr("1 calm day") : tr("%@ calm days", "\(patterns.calmDays)"), theme: theme) { router.open(.month) }
            RowLine(theme: theme)
            LinkRow(title: impact.title, value: impact.value, theme: theme) { router.open(.impact) }
        }
        .frame(minHeight: size.height)
        .padding(.bottom, 8)
    }

    private func headline(_ patterns: StressPatterns) -> String {
        guard let tense = patterns.mostTenseBlock else { return tr("No time of day stands out") }
        if tense.level == .low { return tr("You’re calm most of the day") }
        return tr("Most stressed %@", blockName(tense.startHour))
    }

    private func detail(_ patterns: StressPatterns) -> String {
        guard let tense = patterns.mostTenseBlock else { return tr("Over the last 30 days") }
        if tense.level == .low { return tr("Slightly more stress from %@ to %@", clockHour(tense.startHour), clockHour(tense.endHour)) }
        return tr("Last 30 days: highest from %@ to %@", clockHour(tense.startHour), clockHour(tense.endHour))
    }

    private func caption(_ patterns: StressPatterns) -> String {
        if let selected, let block = patterns.blocks.first(where: { $0.startHour == selected }) {
            return tr("%@ to %@: usually %@", clockHour(block.startHour), clockHour(block.endHour), block.level.phrase)
        }
        return tr("The higher I stand, the more stressed you are. Tap me for details.")
    }

    private func blockName(_ hour: Int) -> String {
        switch hour {
        case 0: tr("after midnight")
        case 3: tr("before dawn")
        case 6: tr("early in the morning")
        case 9: tr("in the morning")
        case 12: tr("around midday")
        case 15: tr("in the afternoon")
        case 18: tr("in the evening")
        default: tr("late at night")
        }
    }

    private func weekAnswer(_ patterns: StressPatterns) -> String {
        let today = patterns.days.last?.day
        let week = patterns.days.suffix(7).compactMap { day -> (day: Date, score: Double)? in
            let live = day.day == today ? stress.daySummary?.averageScore : nil
            return (live ?? day.averageScore).map { (day.day, $0) }
        }
        guard let worst = week.max(by: { $0.score < $1.score }) else { return tr("No reading") }
        if StressLevel(score: Int(worst.score.rounded())) == .low { return tr("calm all week") }
        if worst.day == today { return tr("most stressed today") }
        return tr("most stressed on %@", worst.day.formatted(.dateTime.weekday(.abbreviated).locale(L10n.locale)))
    }

    private var impact: (title: String, value: String) {
        let title = tr("What affects you")
        let effects = HabitAnalyzer.effects(days: model.habitDays, activity: today.activity)
        if let clear = effects.first(where: \.isClear) { return (title, clear.habit.shortAnswer(helps: clear.relief > 0)) }
        let impacts = JournalAnalyzer.impacts(journal: WellbeingLog.shared.record.journal, days: today.report?.days ?? [])
        guard let strongest = impacts.max(by: { abs($0.difference) < abs($1.difference) }) else {
            return (title, tr("still learning"))
        }
        let isSure = strongest.daysWith >= JournalAnalyzer.daysToBeSure
        return (tr("%@, next day", strongest.tag.title), isSure ? impactText(strongest.difference) : tr("too early to say"))
    }
}

/// The morning after, in words: 0 to 100 points mean nothing to most people.
func impactText(_ difference: Double) -> String {
    switch difference {
    case ..<(-10): tr("much less rested")
    case ..<(-3): tr("a bit less rested")
    case ...3: tr("about the same")
    case ...10: tr("a bit more rested")
    default: tr("much more rested")
    }
}

extension HabitEffect.Habit {
    var title: String {
        switch self {
        case .enoughSleep: tr("Slept 7+ hours")
        case .daylight: tr("20+ minutes of daylight")
        case .moreSteps: tr("Walked more than usual")
        }
    }

    /// The other side of the comparison.
    var opposite: String {
        switch self {
        case .enoughSleep: tr("Slept less than 7 hours")
        case .daylight: tr("Less daylight")
        case .moreSteps: tr("Walked less")
        }
    }

    func headline(helps: Bool) -> String {
        switch self {
        case .enoughSleep: helps ? tr("You’re calmer when you sleep enough") : tr("You’re more stressed after long sleep")
        case .daylight: helps ? tr("You’re calmer when you get daylight") : tr("You’re more stressed on days outside")
        case .moreSteps: helps ? tr("You’re calmer when you walk more") : tr("You’re more stressed when you walk more")
        }
    }

    func shortAnswer(helps: Bool) -> String {
        switch self {
        case .enoughSleep: helps ? tr("calmer with enough sleep") : tr("more stressed after long sleep")
        case .daylight: helps ? tr("calmer with daylight") : tr("more stressed on days outside")
        case .moreSteps: helps ? tr("calmer when you walk more") : tr("more stressed when you walk more")
        }
    }
}

/// A usual day: one column per three hours, the character's face saying the
/// level so the height is never the only clue.
private struct BlockColumns: View {
    let blocks: [StressPatterns.HourBlock]
    let highlighted: Int?
    /// How high the highest column stands.
    let room: CGFloat
    let theme: Theme
    let select: (Int) -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(blocks) { block in
                let isHighlighted = block.startHour == highlighted
                Button { select(block.startHour) } label: {
                    VStack(spacing: 0) {
                        Buddy(mood: BuddyMood(block.level)).frame(maxWidth: 54)
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(block.level.pale)
                            .frame(maxWidth: 46)
                            .frame(height: height(block))
                            .padding(.top, -5)
                        // Six ranges with AM and PM do not fit; the start is enough.
                        Text(L10n.isChinese ? tr("%@–%@", "\(block.startHour)", "\(block.endHour)") : clockHour(block.startHour))
                            .font(.footnote.weight(isHighlighted ? .heavy : .medium))
                            .foregroundStyle(isHighlighted ? theme.ink : theme.sub)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .padding(.top, 10)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(Press())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(clockHour(block.startHour)) – \(clockHour(block.endHour))")
                .accessibilityValue(block.level.word)
                .accessibilityAddTraits(.isButton)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(maxWidth: .infinity)
    }

    /// Usual scores sit between about 15 and 50; the scale only shrinks when
    /// one goes beyond that.
    private func height(_ block: StressPatterns.HourBlock) -> CGFloat {
        let top = max(47, blocks.map(\.averageScore).max() ?? 0)
        return max(16, room * (block.averageScore - 15) / (top - 15))
    }
}

// MARK: - Last 7 days

/// One character and one plain sentence per day.
struct WeekView: View {
    @Environment(TrendsViewModel.self) private var model
    @Environment(StressViewModel.self) private var stress
    @Environment(TodayViewModel.self) private var today
    @Environment(AppRouter.self) private var router

    var body: some View {
        let theme = Theme.plain
        DetailPage(theme: theme) {
            if let patterns = model.patterns {
                let days = Array(patterns.days.suffix(7).reversed())
                let today = patterns.days.last?.day
                let levels = days.compactMap { level($0, today: today) }
                let calm = levels.filter { $0 == .low }.count
                VStack(spacing: 0) {
                    Headline(title: headline(calm: calm, measured: levels.count),
                             detail: tr("Calm on %@ of %@ days", "\(calm)", "\(levels.count)"), theme: theme)
                        .padding(.bottom, 20)
                    ForEach(days) { day in
                        Button { router.openDay(day.day) } label: {
                            WeekRow(day: day.day, isToday: day.day == today, level: level(day, today: today),
                                    peak: (day.day == today ? StressPatterns.peak(of: stress.todayScores) : nil) ?? patterns.peak(on: day.day),
                                    theme: theme)
                        }
                        .buttonStyle(Press())
                    }
                    if let recap = self.today.report.flatMap({ WeeklyRecap.make(days: $0.days) }) {
                        RecapRows(recap: recap, theme: theme).padding(.top, 24)
                    }
                }
            }
        }
    }

    private func level(_ day: StressPatterns.Day, today: Date?) -> StressLevel? {
        day.day == today ? stress.todayLevel ?? day.level : day.level
    }

    private func headline(calm: Int, measured: Int) -> String {
        guard measured > 0 else { return tr("No readings yet") }
        if calm * 3 >= measured * 2 { return tr("Mostly calm lately") }
        if calm * 3 <= measured { return tr("Pretty stressed lately") }
        return tr("Some ups and downs lately")
    }
}

private struct WeekRow: View {
    let day: Date
    let isToday: Bool
    let level: StressLevel?
    let peak: StressPatterns.HourCell?
    let theme: Theme

    var body: some View {
        HStack(spacing: 16) {
            Buddy(mood: level.map { BuddyMood($0) } ?? .unsure).frame(width: 58, height: 58)
            Text(isToday ? tr("Today") : day.formatted(.dateTime.weekday(.abbreviated).locale(L10n.locale)))
                .font(.body.weight(.heavy))
                .foregroundStyle(theme.ink)
                .frame(minWidth: 48, alignment: .leading)
            Text(dayPeakText(level: level, peak: peak))
                .font(.body)
                .foregroundStyle(theme.sub)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.bold))
                .foregroundStyle(theme.ink.opacity(0.6))
        }
        .multilineTextAlignment(.leading)
        .frame(minHeight: 76)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// This week against the week before.
private struct RecapRows: View {
    let recap: WeeklyRecap
    let theme: Theme

    var body: some View {
        VStack(spacing: 0) {
            Text(tr("Compared with the week before"))
                .font(.title2.weight(.heavy))
                .foregroundStyle(theme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 4)
            FactRow(title: tr("Recovery"), value: change(recap.recovery, up: tr("better"), down: tr("worse"), least: 3), theme: theme)
            RowLine(theme: theme)
            FactRow(title: tr("Sleep"), value: change(recap.sleepHours, up: tr("longer"), down: tr("shorter"), least: 0.25), theme: theme)
            RowLine(theme: theme)
            FactRow(title: tr("Stress"), value: change(recap.stress, up: tr("higher"), down: tr("lower"), least: 3), theme: theme)
            RowLine(theme: theme)
            FactRow(title: tr("Activity"), value: change(recap.strain, up: tr("more"), down: tr("less"), least: 0.5), theme: theme)
            RowLine(theme: theme)
            FactRow(title: tr("Breathing exercises"), value: tr("%@ min", "\(breathingMinutes)"), theme: theme)
        }
    }

    private var breathingMinutes: Int {
        let calendar = Calendar.current
        let start = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: .now)) ?? .now
        let seconds = WellbeingLog.shared.record.breathing.filter { $0.date >= start }.reduce(0) { $0 + $1.seconds }
        return Int((seconds / 60).rounded())
    }

    /// A change smaller than `least` is noise.
    private func change(_ metric: WeeklyRecap.Metric, up: String, down: String, least: Double) -> String {
        guard let change = metric.change else { return tr("not enough data") }
        if abs(change) < least { return tr("about the same") }
        return change > 0 ? up : down
    }
}

// MARK: - Last 30 days

struct MonthView: View {
    @Environment(TrendsViewModel.self) private var model
    @Environment(AppRouter.self) private var router

    var body: some View {
        let theme = Theme.plain
        DetailPage(theme: theme) {
            if let patterns = model.patterns {
                VStack(spacing: 0) {
                    Headline(title: headline(patterns), detail: comparison(patterns), theme: theme).padding(.bottom, 20)
                    let levels = patterns.days.compactMap(\.level)
                    HStack(spacing: 0) {
                        ForEach(StressLevel.allCases, id: \.self) { level in
                            let count = levels.filter { $0 == level }.count
                            SmallBuddy(mood: BuddyMood(level), title: count == 1 ? tr("1 day") : tr("%@ days", "\(count)"),
                                       word: level.word, theme: theme)
                        }
                    }
                    LevelDays(levels: levels).padding(.vertical, 20)
                    RowLine(theme: theme)
                    LinkRow(title: tr("See earlier months"), theme: theme) { router.open(.months) }
                    RowLine(theme: theme)
                    DailyLine(title: tr("HRV"), detail: { tr("%@ ms on average. Higher is calmer.", $0) },
                              days: patterns.days, value: \.averageHRVMs, average: patterns.hrv.all, least: { $0 * 0.08 },
                              higher: tr("higher this week"), lower: tr("lower this week"), tint: Palette.fixed(0x3DB58B), theme: theme)
                    RowLine(theme: theme)
                    DailyLine(title: tr("Resting heart rate"), detail: { tr("%@ beats per minute on average. Lower is calmer.", $0) },
                              days: patterns.days, value: \.restingHR, average: patterns.restingHR.all, least: { _ in 2 },
                              higher: tr("faster this week"), lower: tr("slower this week"), tint: Palette.fixed(0xF4683F), theme: theme)
                    SmallPrint(text: tr("Every day is compared with your usual right now. These are estimates, not medical measurements."), theme: theme)
                        .padding(.top, 8)
                }
            }
        }
    }

    private func headline(_ patterns: StressPatterns) -> String {
        if patterns.calmDays >= patterns.tenseDays {
            return patterns.calmDays == 1 ? tr("You had 1 calm day") : tr("You had %@ calm days", "\(patterns.calmDays)")
        }
        return patterns.tenseDays == 1 ? tr("You had 1 stressful day") : tr("You had %@ stressful days", "\(patterns.tenseDays)")
    }

    private func comparison(_ patterns: StressPatterns) -> String? {
        guard let previous = patterns.previousCalmDays else { return tr("Over the last 30 days") }
        let change = patterns.calmDays - previous
        if change == 0 { return tr("The same number of calm days as the 30 days before") }
        return change > 0
            ? tr("Calm days: %@ more than the 30 days before", "\(change)")
            : tr("Calm days: %@ fewer than the 30 days before", "\(-change)")
    }
}

private struct DailyLine: View {
    let title: String
    /// The line under the title, given the average.
    let detail: (String) -> String
    let days: [StressPatterns.Day]
    let value: KeyPath<StressPatterns.Day, Double?>
    let average: Double?
    /// The smallest difference from the average worth naming.
    let least: (Double) -> Double
    let higher: String
    let lower: String
    let tint: Color
    let theme: Theme

    var body: some View {
        let values = days.compactMap { $0[keyPath: value] }
        VStack(alignment: .leading, spacing: 12) {
            FactRow(title: title, value: summary, detail: average.map { detail("\(Int($0.rounded()))") }, theme: theme).padding(.bottom, -12)
            if values.count >= 2, let low = values.min(), let high = values.max() {
                let pad = max((high - low) * 0.15, 2)
                Chart {
                    ForEach(days) { day in
                        if let y = day[keyPath: value] {
                            LineMark(x: .value("Day", day.day, unit: .day), y: .value("Value", y))
                                .interpolationMethod(.monotone)
                                .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                                .foregroundStyle(tint)
                        }
                    }
                }
                .chartYScale(domain: (low - pad)...(high + pad))
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in AxisValueLabel() }
                }
                .chartXAxis {
                    // The last week has no room for its label.
                    AxisMarks(values: .stride(by: .day, count: 7)) { mark in
                        if mark.index < mark.count - 1 {
                            AxisValueLabel(format: .dateTime.month(.defaultDigits).day().locale(L10n.locale))
                        }
                    }
                }
                .frame(height: 110)
                .padding(.bottom, 18)
            }
        }
    }

    private var summary: String {
        let week = days.suffix(7).compactMap { $0[keyPath: value] }
        guard let average, !week.isEmpty else { return tr("No reading") }
        let difference = week.reduce(0, +) / Double(week.count) - average
        if abs(difference) < least(average) { return tr("as usual this week") }
        return difference > 0 ? higher : lower
    }
}

// MARK: - Months

/// One character and one plain sentence per month, back to the first
/// readings. A tap opens the weeks of a month.
struct MonthsView: View {
    @Environment(TrendsViewModel.self) private var model
    @State private var opened: Date?

    var body: some View {
        let theme = Theme.plain
        DetailPage(theme: theme) {
            VStack(spacing: 0) {
                Headline(title: headline, detail: detail, theme: theme).padding(.bottom, 16)
                ForEach(model.months) { month in
                    Button {
                        withAnimation(.snappy) { opened = opened == month.month ? nil : month.month }
                    } label: {
                        MonthRow(month: month, isOpen: opened == month.month, theme: theme)
                    }
                    .buttonStyle(Press())
                    if opened == month.month {
                        ForEach(month.weeks) { WeekOfMonthRow(week: $0, theme: theme) }
                    }
                    RowLine(theme: theme)
                }
                if model.isLoadingMonths {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(tr("Looking further back…")).font(.callout).foregroundStyle(theme.sub)
                    }
                    .padding(.vertical, 20)
                } else if !model.months.isEmpty {
                    SmallPrint(text: tr("Green days were calm, yellow a bit stressful, and red stressful. Tap a month to see its weeks."), theme: theme)
                        .padding(.top, 16)
                    if model.months.count <= 2 {
                        // iOS 27 lets people share only the last 30 days.
                        SmallPrint(text: tr("Nothing earlier? Your iPhone may only be sharing the last 30 days with me. To share more, open Settings, then Privacy & Security, then Health."), theme: theme)
                            .padding(.top, 12)
                    }
                }
            }
        }
        .task {
            await model.loadMonths()
            #if DEBUG
            if DemoLaunch.scrollTarget == "weeks" { opened = model.months.first?.month }
            #endif
        }
    }

    private var comparison: MonthSummary.Comparison? {
        guard model.months.count >= 2 else { return nil }
        return model.months[0].compared(with: model.months[1], now: now)
    }

    private var now: Date {
        #if DEBUG
        if model.isDemo { return DemoData.clock() }
        #endif
        return .now
    }

    private var headline: String {
        guard let comparison else { return model.isLoadingMonths && model.months.isEmpty ? tr("One moment…") : tr("Your months") }
        switch comparison.change {
        case .calmer: return tr("Calmer than last month")
        case .same: return tr("About the same as last month")
        case .tenser: return tr("More stressful than last month")
        }
    }

    private var detail: String? {
        guard let comparison else { return nil }
        return tr("By day %@: %@ calm days, vs. %@ last month", "\(comparison.throughDay)", "\(comparison.calmDays)",
                  "\(comparison.previousCalmDays)")
    }
}

private struct MonthRow: View {
    let month: MonthSummary
    let isOpen: Bool
    let theme: Theme

    var body: some View {
        HStack(spacing: 14) {
            Buddy(mood: BuddyMood(month.level)).frame(width: 58, height: 58)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(name).font(.body.weight(.heavy)).foregroundStyle(theme.ink)
                    Text(tr("%@ of %@ days calm", "\(month.count(.low))", "\(month.days.count)"))
                        .font(.callout)
                        .foregroundStyle(theme.sub)
                }
                LevelDays(levels: month.days.map(\.level))
            }
            Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                .font(.footnote.weight(.bold))
                .foregroundStyle(theme.ink.opacity(0.6))
        }
        .frame(minHeight: 80)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// The year only when it is not this one.
    private var name: String {
        let format = Date.FormatStyle.dateTime.month(.wide).locale(L10n.locale)
        let isThisYear = Calendar.current.isDate(month.month, equalTo: .now, toGranularity: .year)
        return month.month.formatted(isThisYear ? format : format.year())
    }
}

/// How the days split into relaxed, a bit tense and tense.
private struct LevelDays: View {
    let levels: [StressLevel]

    var body: some View {
        let parts = StressLevel.allCases.map { level in (level, levels.filter { $0 == level }.count) }.filter { $0.1 > 0 }
        GeometryReader { proxy in
            let room = proxy.size.width - 3 * CGFloat(max(parts.count - 1, 0))
            HStack(spacing: 3) {
                ForEach(parts, id: \.0) { level, count in
                    Capsule().fill(level.solid).frame(width: max(6, room * CGFloat(count) / CGFloat(max(levels.count, 1))))
                }
            }
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }
}

private struct WeekOfMonthRow: View {
    let week: MonthSummary.Week
    let theme: Theme

    var body: some View {
        HStack(spacing: 12) {
            Buddy(mood: week.level.map { BuddyMood($0) } ?? .unsure).frame(width: 36, height: 36)
            Text(dates).font(.callout.weight(.bold)).foregroundStyle(theme.ink)
            Spacer(minLength: 8)
            Text(week.days.isEmpty ? tr("No reading") : tr("%@ of %@ days calm", "\(week.calmDays)", "\(week.days.count)"))
                .font(.callout)
                .foregroundStyle(theme.sub)
        }
        .padding(.leading, 12)
        .frame(minHeight: 48)
        .accessibilityElement(children: .combine)
    }

    private var dates: String {
        week.firstDay == week.lastDay ? tr("Day %@", "\(week.firstDay)") : tr("Days %@–%@", "\(week.firstDay)", "\(week.lastDay)")
    }
}

// MARK: - What affects you

/// What goes together with calmer days, found from Health without notes,
/// then what the notes say about the morning after.
struct ImpactView: View {
    @Environment(TrendsViewModel.self) private var model
    @Environment(TodayViewModel.self) private var today
    @Environment(AppRouter.self) private var router

    var body: some View {
        let theme = Theme.plain
        let effects = HabitAnalyzer.effects(days: model.habitDays, activity: today.activity)
        let clear = effects.first(where: \.isClear)
        let impacts = JournalAnalyzer.impacts(journal: WellbeingLog.shared.record.journal, days: today.report?.days ?? [])
            .sorted { $0.difference < $1.difference }
        DetailPage(theme: theme) {
            VStack(spacing: 0) {
                if let clear {
                    Headline(title: clear.habit.headline(helps: clear.relief > 0),
                             detail: tr("I found this in your Health data. No logging needed."), theme: theme)
                    EffectColumns(effect: clear, theme: theme).padding(.top, 20)
                    SmallPrint(text: tr("The higher I stand, the more stressed you were."), theme: theme).padding(.top, 10)
                } else {
                    Buddy(mood: .unsure, isLively: true).frame(width: 140, height: 140)
                    Headline(title: effects.isEmpty ? tr("I don’t know yet") : tr("Nothing stands out so far"),
                             detail: effects.isEmpty
                                ? tr("Keep wearing your watch, even to bed. In a few weeks, I can compare your days.")
                                : tr("Sleep, daylight, and steps don’t seem to change your stress much."), theme: theme)
                }

                VStack(spacing: 0) {
                    ForEach(effects.filter { $0.habit != clear?.habit }) { effect in
                        FactRow(title: effect.habit.title, value: answer(effect),
                                detail: tr("Days compared: %@ with, %@ without", "\(effect.with.days)", "\(effect.without.days)"), theme: theme)
                        RowLine(theme: theme)
                    }
                }
                .padding(.top, 14)

                if !impacts.isEmpty {
                    Text(tr("From your log: the morning after"))
                        .font(.title2.weight(.heavy))
                        .foregroundStyle(theme.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 26)
                    ForEach(impacts, id: \.tag) { impact in
                        FactRow(title: impact.tag.title,
                                value: impact.daysWith >= JournalAnalyzer.daysToBeSure
                                    ? impactText(impact.difference) : tr("maybe %@", impactText(impact.difference)),
                                detail: tr("Days compared: %@ with, %@ without", "\(impact.daysWith)", "\(impact.daysWithout)"), theme: theme)
                        RowLine(theme: theme)
                    }
                }
                if !effects.isEmpty || !impacts.isEmpty {
                    SmallPrint(text: tr("This is a pattern, not proof of a cause."), theme: theme).padding(.top, 18)
                }
                Spacer(minLength: 24)
                MainButton(title: tr("Log coffee or alcohol"), theme: theme) { router.open(.journal) }
            }
        }
    }

    private func answer(_ effect: HabitEffect) -> String {
        if abs(effect.relief) < HabitAnalyzer.clearDifference { return tr("about the same") }
        return effect.relief > 0 ? tr("a bit calmer") : tr("a bit more stressed")
    }
}

/// The two kinds of days side by side, on columns like in the usual day.
private struct EffectColumns: View {
    let effect: HabitEffect
    let theme: Theme

    var body: some View {
        HStack(alignment: .bottom, spacing: 16) {
            column(effect.with, title: effect.habit.title)
            column(effect.without, title: effect.habit.opposite)
        }
    }

    private func column(_ side: HabitEffect.Side, title: String) -> some View {
        VStack(spacing: 0) {
            Buddy(mood: BuddyMood(side.level)).frame(width: 104, height: 104)
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(side.level.pale)
                .frame(width: 92, height: height(side))
                .padding(.top, -9)
            Text(title).font(.body.weight(.bold)).foregroundStyle(theme.ink).padding(.top, 12)
            Text(tr("%@ of %@ days calm", "\(side.calmDays)", "\(side.days)")).font(.subheadline).foregroundStyle(theme.sub)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// The tenser side stands 90 points high, the other as much lower as the
    /// difference: 4 points of stress are a small step, 15 a big one.
    private func height(_ side: HabitEffect.Side) -> CGFloat {
        let top = max(effect.with.averageStress, effect.without.averageStress)
        return max(20, 90 - 4.5 * (top - side.averageStress))
    }
}
