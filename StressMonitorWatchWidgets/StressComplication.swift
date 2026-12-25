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
        .configurationDisplayName(tr("Phewy"))
        .description(tr("My face shows how tense you are right now."))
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
    @Environment(\.widgetRenderingMode) private var renderingMode
    let entry: StressEntry

    /// An old reading does not pass for "now": the character turns grey.
    private var fresh: StressSnapshot? {
        guard let snapshot = entry.snapshot,
              ReadingFreshness(readingDate: snapshot.date, now: entry.date) == .fresh else { return nil }
        return snapshot
    }

    private var title: String { fresh?.level.headline ?? tr("Not measured") }

    /// The same character as in the app. On faces that tint everything it is
    /// drawn in one colour, so the face stays readable.
    private var buddy: some View {
        Buddy(mood: fresh.map { BuddyMood($0.level) } ?? .unsure, isFlat: renderingMode != .fullColor)
    }

    var body: some View {
        switch family {
        case .accessoryRectangular: rectangular
        case .accessoryInline: inline
        case .accessoryCorner: corner
        default: circular
        }
    }

    private var circular: some View {
        buddy
            .padding(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
    }

    private var rectangular: some View {
        HStack(spacing: 8) {
            buddy.frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .widgetAccentable()
                if let snapshot = entry.snapshot {
                    Text(tr("Measured at %@", snapshot.date.formatted(.dateTime.hour().minute())))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text(tr("Wear your watch and sit still"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var inline: some View {
        Text(tr("Phewy: %@", title))
    }

    private var corner: some View {
        buddy
            .widgetLabel { Text(title) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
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
