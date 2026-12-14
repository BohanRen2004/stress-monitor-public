import StressCore
import SwiftUI
import WidgetKit

@main
struct StressWidgets: WidgetBundle {
    var body: some Widget {
        StressComplication()
    }
}

struct StressComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "StressComplication", provider: StressProvider()) { entry in
            StressComplicationView(entry: entry)
                // Health data: hidden on the watch face while the Watch is locked.
                .privacySensitive()
                .containerBackground(Color.clear, for: .widget)
        }
        .configurationDisplayName(tr("Stress"))
        .description(tr("Estimated physiological stress from your latest HRV reading."))
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct StressEntry: TimelineEntry {
    let date: Date
    /// `nil` when there is no reading from today yet.
    let snapshot: StressSnapshot?
}

/// Reads the snapshot the Watch app saves. The Watch app reloads timelines
/// after every new reading. The timeline itself already holds everything the
/// widget can predict (the reading turning stale, the day ending), so it asks
/// for nothing more until midnight: WidgetKit only grants a few dozen reloads
/// a day, and a reload every 30 minutes used most of them up.
struct StressProvider: TimelineProvider {
    func placeholder(in context: Context) -> StressEntry {
        StressEntry(date: .now, snapshot: .example)
    }

    func getSnapshot(in context: Context, completion: @escaping (StressEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : currentEntry(at: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StressEntry>) -> Void) {
        let now = Date.now
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!

        let current = currentEntry(at: now)
        var entries = [current]
        // Grey the reading out once it is over 4 hours old, with no app wake-up needed.
        if let snapshot = current.snapshot {
            // One second past the limit: at exactly 4 h the reading still counts as fresh.
            let staleAt = snapshot.date.addingTimeInterval(ReadingFreshness.defaultMaxAge + 1)
            if staleAt > now && staleAt < tomorrow {
                entries.append(StressEntry(date: staleAt, snapshot: snapshot))
            }
        }
        // Yesterday's reading should not linger on the watch face after midnight.
        entries.append(StressEntry(date: tomorrow, snapshot: nil))
        completion(Timeline(entries: entries, policy: .after(tomorrow)))
    }

    private func currentEntry(at now: Date) -> StressEntry {
        let snapshot = SharedStore.snapshot
        return StressEntry(date: now, snapshot: snapshot?.isCurrent(at: now) == true ? snapshot : nil)
    }
}

struct StressComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let entry: StressEntry

    private var valueText: String { entry.snapshot.map { "\($0.value)" } ?? "--" }
    private var gaugeValue: Double { Double(entry.snapshot?.value ?? 0) }
    /// An old reading is still shown, but greyed out so it does not pass for "now".
    private var isStale: Bool {
        ReadingFreshness(readingDate: entry.snapshot?.date, now: entry.date) == .stale
    }
    private var gaugeTint: Gradient { isStale ? Gradient(colors: [.gray]) : .stress }

    var body: some View {
        switch family {
        case .accessoryRectangular: rectangular
        case .accessoryInline: inline
        case .accessoryCorner: corner
        default: circular
        }
    }

    private var circular: some View {
        Gauge(value: gaugeValue, in: 0...100) {
            Image(systemName: "waveform.path.ecg")
        } currentValueLabel: {
            Text(valueText)
        }
        .gaugeStyle(.accessoryCircular)
        .tint(gaugeTint)
        .widgetAccentable()
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(tr("Stress")).font(.headline).widgetAccentable()
                Spacer()
                if let snapshot = entry.snapshot {
                    Text(tr(snapshot.level.title)).foregroundStyle(isStale ? Color.secondary : snapshot.level.color)
                }
            }
            Text(valueText)
                .font(.system(.title2, design: .rounded).weight(.semibold))
                .foregroundStyle(isStale ? Color.secondary : Color.primary)
            if let snapshot = entry.snapshot {
                Text(tr("HRV %@ ms · %@", "\(Int(snapshot.hrvMs.rounded()))", snapshot.date.formatted(.dateTime.hour().minute())))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text(tr("No reading today")).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var inline: some View {
        if let snapshot = entry.snapshot {
            Text(tr("Stress %@ · %@", "\(snapshot.value)", tr(snapshot.level.title)))
        } else {
            Text(tr("Stress --"))
        }
    }

    private var corner: some View {
        Text(valueText)
            .font(.system(.title3, design: .rounded).weight(.semibold))
            .widgetCurvesContent()
            .widgetLabel {
                Gauge(value: gaugeValue, in: 0...100) {
                    Text(tr("Stress"))
                }
                .tint(gaugeTint)
            }
    }
}

extension StressSnapshot {
    static let example = StressSnapshot(
        date: .now, value: 62, level: .moderate, hrvMs: 42, baselineHRVMs: 51, isCalibrated: true
    )
}

#Preview("Rectangular", as: .accessoryRectangular) {
    StressComplication()
} timeline: {
    StressEntry(date: .now, snapshot: .example)
    StressEntry(date: .now, snapshot: nil)
}

#Preview("Circular", as: .accessoryCircular) {
    StressComplication()
} timeline: {
    StressEntry(date: .now, snapshot: .example)
}
