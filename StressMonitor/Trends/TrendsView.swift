import Charts
import StressCore
import SwiftUI

/// When you get tense: characters standing on columns through a usual day, and
/// three answers to look further into.
struct TrendsView: View {
    @Environment(TrendsViewModel.self) private var model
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
            WaitingContent(title: tr("One moment"), detail: tr("Looking at the last 30 days"), size: size)
        case .unavailable:
            WaitingContent(title: tr("I need an iPhone with an Apple Watch"), detail: tr("Health data is not available on this device."), size: size)
        case .failed(let message):
            WaitingContent(title: tr("I could not read your health data"), detail: message,
                           button: tr("Try again"), action: { Task { await model.load() } }, size: size)
        case .noData:
            NoDataContent(size: size) { await model.load() }
        case .collecting(let days, let needed):
            WaitingContent(title: tr("I am getting to know you"),
                           detail: tr("Day %@ of %@. Keep wearing your watch; your stress shows up here by itself.", "\(days)", "\(needed)"),
                           size: size)
        case .empty:
            WaitingContent(title: tr("Nothing in the last 30 days"), detail: tr("Wear your watch while you are awake, and I will start again."), size: size)
        case .loaded:
            if let patterns = model.patterns { loaded(patterns, size: size) }
        }
    }

    private func loaded(_ patterns: StressPatterns, size: CGSize) -> some View {
        let theme = Theme.plain
        return VStack(spacing: 0) {
            Headline(title: headline(patterns), detail: detail(patterns), size: 40, theme: theme)
            Spacer(minLength: 16)
            BlockColumns(blocks: patterns.blocks, highlighted: selected ?? patterns.mostTenseBlock?.startHour, theme: theme) { hour in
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
            LinkRow(title: tr("Last 30 days"), value: tr("%@ relaxed days", "\(patterns.calmDays)"), theme: theme) { router.open(.month) }
            RowLine(theme: theme)
            LinkRow(title: impact.title, value: impact.value, theme: theme) { router.open(.impact) }
        }
        .frame(minHeight: size.height)
        .padding(.bottom, 8)
    }

    private func headline(_ patterns: StressPatterns) -> String {
        guard let tense = patterns.mostTenseBlock else { return tr("No time of day stands out") }
        if tense.level == .low { return tr("You are relaxed most of the day") }
        return tr("Tensest %@", blockName(tense.startHour))
    }

    private func detail(_ patterns: StressPatterns) -> String {
        guard let tense = patterns.mostTenseBlock else { return tr("Over the last 30 days") }
        if tense.level == .low { return tr("A little less so from %@:00 to %@:00", "\(tense.startHour)", "\(tense.endHour)") }
        return tr("Last 30 days: highest from %@:00 to %@:00", "\(tense.startHour)", "\(tense.endHour)")
    }

    private func caption(_ patterns: StressPatterns) -> String {
        if let selected, let block = patterns.blocks.first(where: { $0.startHour == selected }) {
            return tr("%@:00 to %@:00: usually %@", "\(block.startHour)", "\(block.endHour)", block.level.headline)
        }
        return tr("The higher I stand, the tenser you are. Below: the time of day.")
    }

    private func blockName(_ hour: Int) -> String {
        switch hour {
        case 0: tr("after midnight")
        case 3: tr("before dawn")
        case 6: tr("early in the morning")
        case 9: tr("in the morning")
        case 12: tr("around noon")
        case 15: tr("in the afternoon")
        case 18: tr("in the evening")
        default: tr("late in the evening")
        }
    }

    private func weekAnswer(_ patterns: StressPatterns) -> String {
        let week = patterns.days.suffix(7)
        guard let worst = week.filter({ $0.averageScore != nil }).max(by: { $0.averageScore! < $1.averageScore! }) else {
            return tr("Not measured")
        }
        if worst.level == .low { return tr("relaxed all along") }
        if worst.day == patterns.days.last?.day { return tr("tensest today") }
        return tr("tensest on %@", worst.day.formatted(.dateTime.weekday(.abbreviated).locale(L10n.locale)))
    }

    private var impact: (title: String, value: String) {
        let impacts = JournalAnalyzer.impacts(journal: WellbeingLog.shared.record.journal, days: today.report?.days ?? [])
        guard let strongest = impacts.max(by: { abs($0.difference) < abs($1.difference) }) else {
            return (tr("What affects you"), tr("not known yet"))
        }
        let isSure = strongest.daysWith >= JournalAnalyzer.daysToBeSure
        return (tr("Effect of: %@", strongest.tag.title), isSure ? impactText(strongest.difference) : tr("too early to say"))
    }
}

/// "recovery 12 points lower the next day".
func impactText(_ difference: Double) -> String {
    let points = Int(difference.rounded())
    if abs(points) < 3 { return tr("hardly any") }
    return points < 0 ? tr("%@ less recovered", "\(-points)") : tr("%@ more recovered", "\(points)")
}

/// A usual day: one column per three hours, the character's face saying the
/// level so the height is never the only clue.
private struct BlockColumns: View {
    let blocks: [StressPatterns.HourBlock]
    let highlighted: Int?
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
                        Text("\(block.startHour)–\(block.endHour)")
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
                .accessibilityLabel("\(block.startHour):00–\(block.endHour):00")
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
        return max(16, 147 * (block.averageScore - 15) / (top - 15))
    }
}

// MARK: - Last 7 days

/// One character and one plain sentence per day.
struct WeekView: View {
    @Environment(TrendsViewModel.self) private var model
    @Environment(TodayViewModel.self) private var today

    var body: some View {
        let theme = Theme.plain
        DetailPage(theme: theme) {
            if let patterns = model.patterns {
                let days = Array(patterns.days.suffix(7).reversed())
                let measured = days.filter { $0.level != nil }
                let calm = measured.filter { $0.level == .low }.count
                VStack(spacing: 0) {
                    Headline(title: headline(calm: calm, measured: measured.count),
                             detail: tr("Stress was low on %@ of %@ days", "\(calm)", "\(measured.count)"), theme: theme)
                        .padding(.bottom, 20)
                    ForEach(days) { day in
                        WeekRow(day: day, isToday: day.day == patterns.days.last?.day, peak: patterns.peak(on: day.day), theme: theme)
                    }
                    if let recap = today.report.flatMap({ WeeklyRecap.make(days: $0.days) }) {
                        RecapRows(recap: recap, theme: theme).padding(.top, 24)
                    }
                }
            }
        }
    }

    private func headline(calm: Int, measured: Int) -> String {
        guard measured > 0 else { return tr("Nothing measured yet") }
        if calm * 3 >= measured * 2 { return tr("Mostly relaxed lately") }
        if calm * 3 <= measured { return tr("Quite tense lately") }
        return tr("Ups and downs lately")
    }
}

private struct WeekRow: View {
    let day: StressPatterns.Day
    let isToday: Bool
    let peak: StressPatterns.HourCell?
    let theme: Theme

    var body: some View {
        HStack(spacing: 16) {
            Buddy(mood: day.level.map { BuddyMood($0) } ?? .unsure).frame(width: 58, height: 58)
            Text(isToday ? tr("Today") : day.day.formatted(.dateTime.weekday(.abbreviated).locale(L10n.locale)))
                .font(.body.weight(.heavy))
                .foregroundStyle(theme.ink)
                .frame(minWidth: 48, alignment: .leading)
            Text(sentence)
                .font(.body)
                .foregroundStyle(theme.sub)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 76)
        .accessibilityElement(children: .combine)
    }

    private var sentence: String {
        guard let peak else { return tr("Not measured while awake") }
        if peak.level == .low { return tr("Relaxed all day") }
        if day.level == .low { return tr("Mostly relaxed, less so around %@", hourName(peak.hour)) }
        return tr("Tensest around %@", hourName(peak.hour))
    }
}

/// This week against the week before.
private struct RecapRows: View {
    let recap: WeeklyRecap
    let theme: Theme

    var body: some View {
        VStack(spacing: 0) {
            Text(tr("Against the week before"))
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
            FactRow(title: tr("Breathing with me"), value: tr("%@ min", "\(breathingMinutes)"), theme: theme)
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
        guard let change = metric.change else { return tr("nothing to compare") }
        if abs(change) < least { return tr("about the same") }
        return change > 0 ? up : down
    }
}

// MARK: - Last 30 days

struct MonthView: View {
    @Environment(TrendsViewModel.self) private var model

    var body: some View {
        let theme = Theme.plain
        DetailPage(theme: theme) {
            if let patterns = model.patterns {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        SmallBuddy(mood: .calm, title: tr("%@ days", "\(patterns.calmDays)"), word: tr("Relaxed"), theme: theme)
                        SmallBuddy(mood: .uneasy, title: tr("%@ days", "\(patterns.tenseDays)"), word: tr("Less relaxed"), theme: theme)
                    }
                    .frame(maxWidth: 260)
                    .padding(.bottom, 12)
                    Headline(title: headline(patterns), detail: comparison(patterns), theme: theme).padding(.bottom, 28)
                    PartsBar(parts: StressLevel.allCases.map { level in
                        PartsBar.Part(name: level.word, value: Double(patterns.levels.count(level)),
                                      text: "\(Int((patterns.levels.share(level) * 100).rounded()))%", color: level.solid)
                    }, theme: theme)
                    SmallPrint(text: tr("Out of %@ measurements while awake", "\(patterns.levels.total)"), theme: theme)
                        .padding(.vertical, 16)
                    RowLine(theme: theme)
                    DailyLine(title: tr("Gaps between heartbeats"), detail: tr("HRV, ms. Higher is more relaxed."),
                              days: patterns.days, value: \.averageHRVMs, average: patterns.hrv, tint: Palette.fixed(0x3DB58B), theme: theme)
                    RowLine(theme: theme)
                    DailyLine(title: tr("Heartbeat at rest"), detail: tr("Beats a minute. Lower is more relaxed."),
                              days: patterns.days, value: \.restingHR, average: patterns.restingHR, tint: Palette.fixed(0xF4683F), theme: theme)
                    SmallPrint(text: tr("Every day is compared with what is usual for you now. These are estimates, not medical measurements."), theme: theme)
                        .padding(.top, 8)
                }
            }
        }
    }

    private func headline(_ patterns: StressPatterns) -> String {
        patterns.calmDays >= patterns.tenseDays
            ? tr("%@ days were relaxed", "\(patterns.calmDays)")
            : tr("%@ days were less relaxed", "\(patterns.tenseDays)")
    }

    private func comparison(_ patterns: StressPatterns) -> String? {
        guard let previous = patterns.previousCalmDays else { return tr("Over the last 30 days") }
        let change = patterns.calmDays - previous
        if change == 0 { return tr("As many relaxed days as the 30 days before") }
        return change > 0
            ? tr("%@ more relaxed days than the 30 days before", "\(change)")
            : tr("%@ fewer relaxed days than the 30 days before", "\(-change)")
    }
}

private struct DailyLine: View {
    let title: String
    let detail: String
    let days: [StressPatterns.Day]
    let value: KeyPath<StressPatterns.Day, Double?>
    let average: StressPatterns.Average
    let tint: Color
    let theme: Theme

    var body: some View {
        let values = days.compactMap { $0[keyPath: value] }
        VStack(alignment: .leading, spacing: 12) {
            FactRow(title: title, value: summary, detail: detail, theme: theme).padding(.bottom, -12)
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
        guard let all = average.all else { return tr("Not measured") }
        let usual = "\(Int(all.rounded()))"
        guard let workdays = average.workdays else { return tr("average %@", usual) }
        return tr("average %@, workdays %@", usual, "\(Int(workdays.rounded()))")
    }
}

// MARK: - What affects you

/// Recovery the morning after days with something (alcohol, a late meal)
/// against days without it.
struct ImpactView: View {
    @Environment(TodayViewModel.self) private var today
    @Environment(AppRouter.self) private var router

    var body: some View {
        let theme = Theme.plain
        let impacts = JournalAnalyzer.impacts(journal: WellbeingLog.shared.record.journal, days: today.report?.days ?? [])
            .sorted { $0.difference < $1.difference }
        DetailPage(theme: theme) {
            VStack(spacing: 0) {
                Buddy(mood: impacts.isEmpty ? .unsure : .rested, face: worst(impacts) == nil ? nil : .sad, isLively: true)
                    .frame(width: 140, height: 140)
                if let worst = worst(impacts) {
                    if worst.daysWith >= JournalAnalyzer.daysToBeSure {
                        Headline(title: tr("Hits you hardest: %@", worst.tag.title),
                                 detail: tr("How recovered you are the next morning, 0 to 100"), theme: theme)
                    } else {
                        Headline(title: tr("Maybe it is: %@", worst.tag.title),
                                 detail: tr("Only %@ days so far. After %@ I can be surer.", "\(worst.daysWith)", "\(JournalAnalyzer.daysToBeSure)"),
                                 theme: theme)
                    }
                } else if impacts.isEmpty {
                    Headline(title: tr("I do not know yet"),
                             detail: tr("Note what you did each day. Once something has happened on %@ days and not on %@ others, I can compare.",
                                        "\(JournalAnalyzer.minimumDays)", "\(JournalAnalyzer.minimumDays)"), theme: theme)
                } else {
                    Headline(title: tr("Nothing hits you hard"), detail: tr("How recovered you are the next morning, 0 to 100"), theme: theme)
                }
                VStack(spacing: 0) {
                    ForEach(Array(impacts.enumerated()), id: \.element.tag) { index, impact in
                        if index > 0 { RowLine(theme: theme) }
                        FactRow(title: impact.tag.title, value: impactText(impact.difference),
                                detail: tr("%@ with it, %@ without (%@ days)", "\(Int(impact.recoveryWith.rounded()))",
                                           "\(Int(impact.recoveryWithout.rounded()))", "\(impact.daysWith)"), theme: theme)
                    }
                }
                .padding(.vertical, 20)
                if !impacts.isEmpty {
                    SmallPrint(text: tr("This is a pattern, not proof that one causes the other."), theme: theme).padding(.bottom, 20)
                }
                MainButton(title: tr("Note today"), theme: theme) { router.open(.journal) }
            }
        }
    }

    private func worst(_ impacts: [TagImpact]) -> TagImpact? {
        impacts.first.flatMap { $0.difference <= -3 ? $0 : nil }
    }
}
