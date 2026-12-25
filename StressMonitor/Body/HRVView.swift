import Charts
import StressCore
import SwiftUI

extension StressViewModel {
    func hrvStatus(at now: Date) -> HRVStatus {
        var daysLeft: Int?
        if case .collecting(let days, let needed) = phase { daysLeft = needed - days }
        return HRVStatus(score: current, baseline: baseline, daysLeft: daysLeft, now: demoClock ?? now)
    }
}

/// The row on the Body tab: the last HRV and how it compares.
struct HRVRow: View {
    @Environment(StressViewModel.self) private var model
    @Environment(AppRouter.self) private var router
    let theme: Theme

    var body: some View {
        // Redraw once a minute so the age of an old reading stays true.
        TimelineView(.everyMinute) { context in
            LinkRow(title: tr("Heart rate variability (HRV)"), value: value(at: context.date), theme: theme) { router.open(.hrv) }
        }
    }

    private func value(at now: Date) -> String {
        if model.phase == .idle || model.phase == .loading { return "" }
        let status = model.hrvStatus(at: now)
        guard let milliseconds = status.milliseconds else { return status.short }
        return tr("%@, %@", "\(milliseconds)", status.short)
    }
}

/// The last HRV as one number, next to what is usual and the days before.
struct HRVView: View {
    @Environment(StressViewModel.self) private var model
    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1

    var body: some View {
        TimelineView(.everyMinute) { context in
            page(model.hrvStatus(at: context.date))
        }
    }

    private func page(_ status: HRVStatus) -> some View {
        let theme: Theme = status.isFresh ? .rested : .unsure
        return DetailPage(theme: theme) {
            VStack(spacing: 0) {
                Buddy(mood: status.mood, face: status.face, isLively: true).frame(width: 120, height: 120)
                Headline(title: status.headline, detail: status.advice, theme: theme)
                if let milliseconds = status.milliseconds {
                    number(milliseconds, status: status, theme: theme).padding(.top, 14)
                }
                if let range = status.usualRange, model.recentHRV.contains(where: { $0.averageMs != nil }) {
                    HRVWeek(days: model.recentHRV, latest: status.milliseconds, latestIsLow: status.isLow,
                            isFresh: status.isFresh, range: range, theme: theme)
                        .frame(height: 170)
                        .padding(.top, 24)
                    SmallPrint(text: caption(status), theme: theme)
                        .padding(.top, 12)
                        .padding(.bottom, 20)
                    RowLine(theme: theme)
                }
                Finding(
                    title: tr("What is HRV?"),
                    detail: tr("The gaps between heartbeats are never quite the same. The more they differ, the more relaxed your body is. Only compare it with your own, never with other people's."),
                    theme: theme
                )
            }
        }
    }

    private func number(_ milliseconds: Int, status: HRVStatus, theme: Theme) -> some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(milliseconds)")
                    .font(.system(size: 72 * min(scale, 1.3), weight: .heavy))
                    .monospacedDigit()
                    .foregroundStyle(theme.ink)
                Text(tr("milliseconds")).font(.title3.weight(.bold)).foregroundStyle(theme.sub)
            }
            if let measured = status.measured, let range = status.usualRange {
                Text(tr("Measured %@. Usually %@ to %@.", measured, "\(range.lowerBound)", "\(range.upperBound)"))
                    .font(.body)
                    .foregroundStyle(theme.sub)
                    .multilineTextAlignment(.center)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func caption(_ status: HRVStatus) -> String {
        let band = tr("The pale band is what is usual for you. Each point is a day's average.")
        guard status.milliseconds != nil else { return band }
        return tr("The pale band is what is usual for you. The points are daily averages, the last one is your latest reading.")
    }
}

/// Six days' averages and the latest reading over the usual range.
private struct HRVWeek: View {
    let days: [HRVDay]
    let latest: Int?
    let latestIsLow: Bool
    let isFresh: Bool
    let range: ClosedRange<Int>
    let theme: Theme

    private struct Point: Identifiable {
        let id: Int
        let value: Double
    }

    private var points: [Point] {
        var points = days.enumerated().compactMap { index, day in day.averageMs.map { Point(id: index, value: $0) } }
        if let latest { points.append(Point(id: days.count, value: Double(latest))) }
        return points
    }

    private var slots: Int { days.count + (latest == nil ? 0 : 1) }

    private var scale: ClosedRange<Double> {
        let values = points.map(\.value) + [Double(range.lowerBound), Double(range.upperBound)]
        let low = values.min() ?? 0, high = values.max() ?? 100
        let room = max((high - low) * 0.2, 4)
        return max(0, low - room)...(high + room)
    }

    private func label(_ index: Int) -> String {
        guard index < days.count else { return isFresh ? tr("Now") : tr("Latest") }
        return days[index].day.formatted(.dateTime.weekday(.abbreviated).locale(L10n.locale))
    }

    private func color(_ point: Point) -> Color {
        guard isFresh else { return theme.sub }
        return point.id == days.count && latestIsLow ? Palette.fixed(0xF4683F) : Palette.fixed(0x3F74E3)
    }

    var body: some View {
        Chart {
            RectangleMark(
                xStart: .value("From", -0.45), xEnd: .value("To", Double(slots) - 0.55),
                yStart: .value("Low", Double(range.lowerBound)), yEnd: .value("High", Double(range.upperBound))
            )
            .foregroundStyle(theme.line)
            .cornerRadius(12)
            .accessibilityHidden(true)
            ForEach(points) { point in
                LineMark(x: .value("Day", Double(point.id)), y: .value("HRV", point.value))
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(isFresh ? Palette.fixed(0x3F74E3) : theme.sub)
                    .accessibilityHidden(true)
            }
            ForEach(points) { point in
                PointMark(x: .value("Day", Double(point.id)), y: .value("HRV", point.value))
                    .symbolSize(point.id == days.count ? 190 : 80)
                    .foregroundStyle(color(point))
                    .accessibilityLabel(label(point.id))
                    .accessibilityValue("\(Int(point.value.rounded()))")
            }
        }
        .chartXScale(domain: -0.5...(Double(slots) - 0.5))
        .chartYScale(domain: scale)
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: (0..<slots).map(Double.init)) { value in
                AxisValueLabel(centered: false, anchor: .top) {
                    if let index = value.as(Double.self) {
                        Text(label(Int(index))).font(.footnote).foregroundStyle(theme.sub)
                    }
                }
            }
        }
    }
}
