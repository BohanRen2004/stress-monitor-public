import StressCore
import SwiftUI

// MARK: - Journal

/// WHOOP-style journal: tap what applied to a day. The next sleep and its
/// recovery are where it shows, so the default is the day before the next
/// sleep (`DailyReport.journalDay`): for a late sleeper at 2 AM that is still
/// yesterday. "Before last sleep" catches what was not logged in time.
struct JournalCard: View {
    /// The day before the next sleep.
    let day: Date
    @State private var showsEarlier = false

    private var log: WellbeingLog { WellbeingLog.shared }

    var body: some View {
        let calendar = Calendar.current
        let current = calendar.startOfDay(for: day)
        let day = showsEarlier ? calendar.date(byAdding: .day, value: -1, to: current) ?? current : current
        let selected = log.tags(on: day)

        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: tr("Journal"), systemImage: "book.closed", tint: Palette.sleep,
                          trailing: day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().locale(L10n.locale)))

            Picker(tr("Day"), selection: $showsEarlier) {
                Text(tr("Before next sleep")).tag(false)
                Text(tr("Before last sleep")).tag(true)
            }
            .pickerStyle(.segmented)

            FlowLayout(spacing: 8) {
                ForEach(JournalTag.allCases) { tag in
                    let isOn = selected.contains(tag)
                    Button {
                        log.toggle(tag, on: day)
                    } label: {
                        Label(tag.title, systemImage: tag.systemImage)
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .foregroundStyle(isOn ? Color.white : Color.primary)
                            .background(isOn ? Palette.sleep : Palette.inset, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }

            Text(tr("Tap what applied before this sleep. After a few weeks, StressMonitor shows how each one moved the recovery that followed."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .card()
    }
}

/// Next-morning recovery after journaled days with a tag against days without it.
struct TagImpactCard: View {
    let days: [DaySummary]

    var body: some View {
        let impacts = JournalAnalyzer.impacts(journal: WellbeingLog.shared.record.journal, days: days)

        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: tr("What moves your recovery"), systemImage: "chart.bar.xaxis", tint: Palette.sleep,
                          trailing: tr("%@ days", "\(days.count)"))

            if impacts.isEmpty {
                Text(tr("Log the journal for a couple of weeks. A tag shows here once there are %@ mornings after days with it and %@ without.",
                        "\(JournalAnalyzer.minimumDays)", "\(JournalAnalyzer.minimumDays)"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 12) {
                    ForEach(impacts, id: \.tag) { impact in
                        ImpactRow(impact: impact)
                    }
                }
                Text(tr("Average recovery the morning after a journaled day with the tag, compared with days without it. A pattern, not proof of cause."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .card()
    }
}

private struct ImpactRow: View {
    let impact: TagImpact

    var body: some View {
        let difference = Int(impact.difference.rounded())
        let tint = difference <= -3 ? Palette.poor : difference >= 3 ? Palette.good : Color.secondary
        HStack(spacing: 12) {
            IconBadge(systemImage: impact.tag.systemImage, tint: tint, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(impact.tag.title).font(.subheadline.weight(.semibold))
                Text(tr("%@%% with · %@%% without · %@ days", "\(Int(impact.recoveryWith.rounded()))",
                        "\(Int(impact.recoveryWithout.rounded()))", "\(impact.daysWith)"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(verbatim: difference > 0 ? "+\(difference)%" : "\(difference)%")
                .font(.system(.title3, design: .rounded).weight(.bold))
                .monospacedDigit()
                .foregroundStyle(tint)
        }
    }
}

// MARK: - Weekly recap

/// This week against last week: recovery, sleep, stress and strain, plus
/// check-ins and breathing.
struct WeeklyRecapCard: View {
    let days: [DaySummary]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: tr("This week"), systemImage: "calendar", tint: Palette.accent, trailing: tr("vs last week"))

            if let recap = WeeklyRecap.make(days: days) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    RecapTile(title: tr("Recovery"), metric: recap.recovery, format: { "\(Int($0.rounded()))%" },
                              higherIsBetter: true, tint: Palette.good)
                    RecapTile(title: tr("Sleep"), metric: recap.sleepHours, format: { formatDuration($0 * 3600) },
                              higherIsBetter: true, tint: Palette.sleep, changeFormat: { formatDuration(abs($0) * 3600) })
                    RecapTile(title: tr("Stress"), metric: recap.stress, format: { "\(Int($0.rounded()))" },
                              higherIsBetter: false, tint: Palette.fair)
                    RecapTile(title: tr("Strain"), metric: recap.strain, format: { String(format: "%.1f", $0) },
                              higherIsBetter: nil, tint: Palette.strain, changeFormat: { String(format: "%.1f", abs($0)) })
                }

                let log = WellbeingLog.shared
                let weekStart = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: .now)) ?? .now
                let checkIns = log.record.moods.filter { $0.date >= weekStart }.count
                let breathing = log.record.breathing.filter { $0.date >= weekStart }.reduce(0) { $0 + $1.seconds }
                HStack(spacing: 16) {
                    Label(tr("%@ check-ins", "\(checkIns)"), systemImage: "face.smiling")
                    Label(tr("%@ min breathing", "\(Int((breathing / 60).rounded()))"), systemImage: "wind")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)

                if let best = recap.bestRecoveryDay {
                    Text(highlights(best: best, stressed: recap.mostStressedDay))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(tr("A recap appears once this week has %@ days of data.", "\(WeeklyRecap.minimumDays)"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .card()
    }

    private func highlights(best: Date, stressed: Date?) -> String {
        let weekday = Date.FormatStyle().weekday(.wide).locale(L10n.locale)
        guard let stressed else { return tr("Best recovery: %@.", best.formatted(weekday)) }
        return tr("Best recovery: %@. Most stressed: %@.", best.formatted(weekday), stressed.formatted(weekday))
    }
}

private struct RecapTile: View {
    let title: String
    let metric: WeeklyRecap.Metric
    let format: (Double) -> String
    /// nil when neither direction is better (strain).
    let higherIsBetter: Bool?
    let tint: Color
    var changeFormat: ((Double) -> String)?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(metric.thisWeek.map(format) ?? "--")
                .font(.system(.title3, design: .rounded).weight(.bold))
                .monospacedDigit()
            if let change = metric.change {
                let text = changeFormat?(change) ?? "\(Int(abs(change).rounded()))"
                let isFlat = abs(change) < 0.05
                let isBetter = higherIsBetter.map { $0 == (change > 0) }
                Label(isFlat ? tr("Same as last week") : text,
                      systemImage: isFlat ? "equal" : change > 0 ? "arrow.up" : "arrow.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isFlat || isBetter == nil ? Color.secondary : isBetter! ? Palette.good : Palette.poor)
            } else {
                Text(tr("No data last week")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.inset, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Flow layout

/// Lays children out left to right, wrapping to a new line when full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = rows[rows.count - 1].indices.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
            if needed > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows
    }
}
