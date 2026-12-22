import Charts
import StressCore
import SwiftUI

/// Stress over the last 30 days: calm and tense days, an hour-by-hour map,
/// how the levels split, and daytime HRV and resting heart rate.
struct TrendsView: View {
    @Environment(TrendsViewModel.self) private var model

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 14) {
                        content
                        Text(tr("Trends use HRV readings taken awake, each scored against your current baseline, so past days show how they compare with your normal of today. Estimates, not medical measurements."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 4)
                    }
                    .padding(.horizontal)
                    .padding(.bottom)
                }
                .screenBackground()
                .navigationTitle(tr("Trends"))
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
        case .unavailable:
            MessageCard(title: tr("Health data unavailable"), message: tr("Use an iPhone paired with an Apple Watch."))
        case .failed(let message):
            MessageCard(title: tr("Could not read Health data"), message: message)
        case .collecting(let days, let needed):
            MessageCard(
                title: tr("Learning your baseline"),
                message: tr("Wear your Apple Watch as usual. StressMonitor needs HRV readings from at least %@ days to learn what is normal for you. Days so far: %@.", "\(needed)", "\(days)")
            )
        case .empty:
            MessageCard(title: tr("No readings in the last 30 days"),
                        message: tr("There is no HRV reading taken awake in the last 30 days to show."))
        case .loaded:
            if let patterns = model.patterns {
                ScreenSubtitle(isDemo: model.isDemo)
                DaysCard(patterns: patterns).id("days")
                HourMapCard(patterns: patterns).id("hours")
                LevelsCard(levels: patterns.levels).id("levels")
                HeartTrendCard(patterns: patterns).id("heart")
            }
        }
    }
}

// MARK: - Calm and tense days

private struct DaysCard: View {
    let patterns: StressPatterns

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: tr("Daily stress"), systemImage: "chart.bar.fill", tint: Palette.accent,
                          trailing: tr("Last 30 days"))
            HStack(spacing: 10) {
                DayCountTile(title: tr("Calm days"), count: patterns.calmDays, previous: patterns.previousCalmDays,
                             tint: Palette.good, moreIsBetter: true)
                DayCountTile(title: tr("Stressful days"), count: patterns.tenseDays, previous: patterns.previousTenseDays,
                             tint: Palette.fair, moreIsBetter: false)
            }
            Chart {
                ForEach(patterns.days) { day in
                    if let score = day.averageScore, let level = day.level {
                        BarMark(x: .value("Day", day.day, unit: .day), y: .value("Stress", score), width: .ratio(0.65))
                            .foregroundStyle(level.color.gradient)
                            .cornerRadius(3)
                    }
                }
                RuleMark(y: .value("Moderate", 40))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    .foregroundStyle(Color.secondary.opacity(0.6))
            }
            .chartYScale(domain: 0...100)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                    AxisValueLabel(format: .dateTime.month(.defaultDigits).day().locale(L10n.locale))
                }
            }
            .frame(height: 170)
            Text(tr("A day counts as calm when its average stress is Low."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .card()
    }
}

private struct DayCountTile: View {
    let title: String
    let count: Int
    let previous: Int?
    let tint: Color
    let moreIsBetter: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("\(count)")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                Text(tr("days")).font(.footnote).foregroundStyle(.secondary)
            }
            Text(change).font(.caption2).foregroundStyle(changeColor).lineLimit(2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.inset, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var delta: Int? { previous.map { count - $0 } }

    private var change: String {
        guard let delta else { return tr("Nothing to compare with yet") }
        if delta == 0 { return tr("Same as the 30 days before") }
        return delta > 0
            ? tr("%@ more than the 30 days before", "\(delta)")
            : tr("%@ fewer than the 30 days before", "\(-delta)")
    }

    private var changeColor: Color {
        guard let delta, delta != 0 else { return .secondary }
        return (delta > 0) == moreIsBetter ? Palette.good : Palette.fair
    }
}

// MARK: - Hour map

/// When in the day stress is usually high: the answer in one sentence, then a
/// typical day as eight bars. The day-by-day map is there for the curious,
/// behind a button, so nobody has to decode it to get the answer.
private struct HourMapCard: View {
    let patterns: StressPatterns
    @State private var showsDays = DemoLaunch.isEnabled && DemoLaunch.sheet == "days"

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: tr("When you are most stressed"), systemImage: "clock.fill", tint: Palette.accent,
                          trailing: tr("Last 30 days"))
            Text(answer)
                .font(.title3.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
            TypicalDay(blocks: patterns.blocks, highlighted: patterns.mostTenseBlock?.startHour)
            Text(tr("The taller the bar, the higher your usual stress at that time. No bar: no data from when you were awake, for example because you were asleep."))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            Button {
                withAnimation(.snappy) { showsDays.toggle() }
            } label: {
                HStack {
                    Text(showsDays ? tr("Hide day by day") : tr("See day by day"))
                    Spacer()
                    Image(systemName: "chevron.down").rotationEffect(.degrees(showsDays ? 180 : 0))
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.accent)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showsDays { dayByDay }
        }
        .card()
    }

    private var answer: String {
        guard let tense = patterns.mostTenseBlock, let calm = patterns.calmestBlock else {
            return tr("No time of day stands out yet.")
        }
        if tense.level == .low {
            return tr("You are usually calm all day, a little less so from %@.", Self.hours(tense))
        }
        return tr("You are usually most stressed from %@ and calmest from %@.", Self.hours(tense), Self.hours(calm))
    }

    private var dayByDay: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Each row is one day. Read it from left to right, midnight to midnight."))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                ForEach(StressLevel.allCases, id: \.self) { level in
                    LegendItem(color: level.color, title: tr(level.title))
                }
                LegendItem(color: Palette.track, title: tr("No data"))
            }
            .font(.caption)
            HourMap(patterns: patterns)
                .frame(height: HourMap.height(rows: patterns.days.count))
        }
    }

    static func hours(_ block: StressPatterns.HourBlock) -> String {
        "\(block.startHour):00–\(block.endHour):00"
    }
}

/// A usual day in eight three-hour bars, each with its level in words, so the
/// color is never the only clue.
private struct TypicalDay: View {
    let blocks: [StressPatterns.HourBlock]
    let highlighted: Int?

    private static let barArea: CGFloat = 96

    var body: some View {
        // Scores rarely average above 60, so the bars use the room there is.
        let top = max(60, blocks.map(\.averageScore).max() ?? 0)
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(Array(stride(from: 0, to: 24, by: StressPatterns.blockHours)), id: \.self) { hour in
                let block = blocks.first { $0.startHour == hour }
                let end = hour + StressPatterns.blockHours
                VStack(spacing: 5) {
                    Text(block.map { tr($0.level.title) } ?? "–")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(block?.level.color ?? .secondary)
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(block?.level.color ?? Palette.track)
                        .frame(height: block.map { max(8, Self.barArea * $0.averageScore / top) } ?? 3)
                    Text("\(hour)–\(end)")
                        .font(.caption2.weight(hour == highlighted ? .bold : .regular))
                        .foregroundStyle(hour == highlighted ? .primary : .secondary)
                        .monospacedDigit()
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(hour):00–\(end):00")
                .accessibilityValue(block.map { tr($0.level.title) } ?? tr("No data"))
            }
        }
        .frame(height: Self.barArea + 40, alignment: .bottom)
    }
}

private struct HourMap: View {
    let patterns: StressPatterns

    static let labelWidth: CGFloat = 32
    static let headerHeight: CGFloat = 14
    static let rowHeight: CGFloat = 8

    static func height(rows: Int) -> CGFloat { headerHeight + CGFloat(rows) * rowHeight }

    var body: some View {
        let rows = Dictionary(uniqueKeysWithValues: patterns.days.enumerated().map { ($1.day, $0) })
        Canvas { context, size in
            let cellWidth = (size.width - Self.labelWidth) / 24
            let gap: CGFloat = 1.5

            for hour in stride(from: 0, through: 18, by: 6) {
                let x = Self.labelWidth + (CGFloat(hour) + 0.5) * cellWidth
                context.draw(Text("\(hour):00").font(.caption2).foregroundStyle(.secondary),
                             at: CGPoint(x: x, y: Self.headerHeight / 2))
            }
            for (index, day) in patterns.days.enumerated() {
                let y = Self.headerHeight + CGFloat(index) * Self.rowHeight
                // Every 7th day and today, unless today sits right under a label.
                let last = patterns.days.count - 1
                if index % 7 == 0 && last - index >= 3 || index == last {
                    let label = index == last
                        ? tr("Today")
                        : day.day.formatted(.dateTime.month(.defaultDigits).day().locale(L10n.locale))
                    context.draw(Text(label).font(.system(size: 8)).foregroundStyle(.secondary),
                                 at: CGPoint(x: Self.labelWidth - 4, y: y + Self.rowHeight / 2), anchor: .trailing)
                }
                for hour in 0..<24 {
                    let rect = CGRect(x: Self.labelWidth + CGFloat(hour) * cellWidth, y: y,
                                      width: cellWidth - gap, height: Self.rowHeight - gap)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(Palette.track.opacity(0.6)))
                }
            }
            for cell in patterns.cells {
                guard let row = rows[cell.day] else { continue }
                let rect = CGRect(x: Self.labelWidth + CGFloat(cell.hour) * cellWidth,
                                  y: Self.headerHeight + CGFloat(row) * Self.rowHeight,
                                  width: cellWidth - gap, height: Self.rowHeight - gap)
                context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(cell.level.color))
            }
        }
        .accessibilityElement()
        .accessibilityLabel(tr("Stress for each hour of the last 30 days"))
    }
}

private struct LegendItem: View {
    let color: Color
    let title: String

    var body: some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9)
            Text(title).foregroundStyle(.secondary)
        }
    }
}

private struct StatTile: View {
    let title: String
    let value: String
    let detail: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(value)
                .font(.system(.title3, design: .rounded).weight(.bold))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.inset, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Levels

private struct LevelsCard: View {
    let levels: StressPatterns.LevelCounts

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: tr("Stress levels"), systemImage: "chart.pie.fill", tint: Palette.accent,
                          trailing: tr("%@ readings", "\(levels.total)"))
            GeometryReader { proxy in
                HStack(spacing: 3) {
                    ForEach(StressLevel.allCases, id: \.self) { level in
                        if levels.count(level) > 0 {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(level.color)
                                .frame(width: max(0, proxy.size.width * levels.share(level) - 3))
                        }
                    }
                }
            }
            .frame(height: 16)
            HStack(alignment: .top, spacing: 0) {
                ForEach(StressLevel.allCases, id: \.self) { level in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Circle().fill(level.color).frame(width: 7, height: 7)
                            Text(tr(level.title)).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        }
                        Text("\(Int((levels.share(level) * 100).rounded()))%")
                            .font(.headline)
                            .monospacedDigit()
                        Text(tr("%@ readings", "\(levels.count(level))")).font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .card()
    }
}

// MARK: - HRV and resting heart rate

private struct HeartTrendCard: View {
    let patterns: StressPatterns

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: tr("HRV and resting heart rate"), systemImage: "heart.text.square.fill", tint: Palette.heart)
            DailyLine(title: tr("Daily average HRV, awake"), days: patterns.days, value: \.averageHRVMs, tint: Palette.calm)
            HStack(spacing: 10) {
                StatTile(title: tr("Average"), value: format(patterns.hrv.all, unit: "ms"), detail: tr("All days"), tint: Palette.calm)
                StatTile(title: tr("Workdays"), value: format(patterns.hrv.workdays, unit: "ms"), detail: tr("Monday to Friday"), tint: Palette.calm)
            }
            Divider()
            DailyLine(title: tr("Resting heart rate"), days: patterns.days, value: \.restingHR, tint: Palette.heart)
            HStack(spacing: 10) {
                StatTile(title: tr("Average"), value: format(patterns.restingHR.all, unit: "bpm"), detail: tr("All days"), tint: Palette.heart)
                StatTile(title: tr("Workdays"), value: format(patterns.restingHR.workdays, unit: "bpm"), detail: tr("Monday to Friday"), tint: Palette.heart)
            }
        }
        .card()
    }

    private func format(_ value: Double?, unit: String) -> String {
        guard let value else { return "--" }
        let number = "\(Int(value.rounded()))"
        return unit == "ms" ? tr("%@ ms", number) : tr("%@ bpm", number)
    }
}

private struct DailyLine: View {
    let title: String
    let days: [StressPatterns.Day]
    let value: KeyPath<StressPatterns.Day, Double?>
    let tint: Color

    var body: some View {
        let values = days.compactMap { $0[keyPath: value] }
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold))
            if values.count >= 2, let low = values.min(), let high = values.max() {
                let pad = max((high - low) * 0.15, 2)
                Chart {
                    ForEach(days) { day in
                        if let y = day[keyPath: value] {
                            LineMark(x: .value("Day", day.day, unit: .day), y: .value("Value", y))
                                .interpolationMethod(.monotone)
                                .foregroundStyle(tint)
                            PointMark(x: .value("Day", day.day, unit: .day), y: .value("Value", y))
                                .foregroundStyle(tint)
                                .symbolSize(14)
                        }
                    }
                }
                .chartYScale(domain: (low - pad)...(high + pad))
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.month(.defaultDigits).day().locale(L10n.locale))
                    }
                }
                .frame(height: 120)
            } else {
                Text(tr("Not enough days yet.")).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}
