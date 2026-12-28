import StressCore
import SwiftUI
import WidgetKit

struct StressEntry: TimelineEntry {
    let date: Date
    /// `nil` when there is no reading from today yet.
    let snapshot: StressSnapshot?
}

/// Reads the snapshot the app on the same device saves. The app reloads
/// timelines after every new reading. The timeline itself already holds
/// everything the widget can predict (the reading turning stale, the day
/// ending), so it asks for nothing more: WidgetKit only grants a few dozen
/// reloads a day, and a reload every 30 minutes used most of them up.
struct StressProvider: TimelineProvider {
    func placeholder(in context: Context) -> StressEntry {
        StressEntry(date: .now, snapshot: .example)
    }

    func getSnapshot(in context: Context, completion: @escaping (StressEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : currentEntry(at: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StressEntry>) -> Void) {
        let now = Date.now
        let current = currentEntry(at: now)
        guard let snapshot = current.snapshot else {
            // Nothing to show; the app reloads the widget once there is.
            return completion(Timeline(entries: [current], policy: .never))
        }
        // Grey the reading out once it is over 4 hours old, and drop it when
        // its day is over, with no app wake-up needed.
        var entries = [current]
        let end = snapshot.expires()
        if snapshot.staleAt > now, snapshot.staleAt < end {
            entries.append(StressEntry(date: snapshot.staleAt, snapshot: snapshot))
        }
        entries.append(StressEntry(date: end, snapshot: nil))
        completion(Timeline(entries: entries, policy: .never))
    }

    private func currentEntry(at now: Date) -> StressEntry {
        let snapshot = SharedStore.snapshot
        return StressEntry(date: now, snapshot: snapshot?.isCurrent(at: now) == true ? snapshot : nil)
    }
}

/// The Watch face and the iPhone Lock Screen.
struct AccessoryStressView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    let entry: StressEntry

    /// An old reading does not pass for "now": the character turns grey.
    private var fresh: StressSnapshot? { entry.snapshot?.fresh(at: entry.date) }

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
        #if os(watchOS)
        case .accessoryCorner: corner
        #endif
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

    #if os(watchOS)
    private var corner: some View {
        buddy
            .widgetLabel { Text(title) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
    }
    #endif
}

extension StressSnapshot {
    /// Itself while it still says something about now, otherwise nil.
    func fresh(at now: Date) -> StressSnapshot? {
        ReadingFreshness(readingDate: date, now: now) == .fresh ? self : nil
    }

    static let example = StressSnapshot(
        date: .now, value: 54, level: .moderate, hrvMs: 45, baselineHRVMs: 51, isCalibrated: true
    )
}
