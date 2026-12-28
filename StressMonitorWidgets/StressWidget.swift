import SwiftUI
import WidgetKit

@main
struct StressWidgets: WidgetBundle {
    var body: some Widget {
        StressWidget()
    }
}

/// How you are now, on the Home Screen and the Lock Screen.
struct StressWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "StressWidget", provider: StressProvider()) { entry in
            StressWidgetView(entry: entry).widgetURL(HomeWidgetView.todayURL)
        }
        .configurationDisplayName(tr("Phewy"))
        .description(tr("My face shows how stressed you are right now."))
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

private struct StressWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    let entry: StressEntry

    var body: some View {
        switch family {
        case .systemSmall, .systemMedium:
            let view = HomeWidgetView(snapshot: entry.snapshot, now: entry.date, size: family == .systemSmall ? .small : .medium,
                                      isTinted: renderingMode != .fullColor)
            view.containerBackground(view.theme.background, for: .widget)
        default:
            AccessoryStressView(entry: entry)
                // Health data: hidden while the iPhone is locked, for people
                // who turned that on in Settings.
                .privacySensitive()
                .containerBackground(Color.clear, for: .widget)
        }
    }
}

#Preview("Small", as: .systemSmall) {
    StressWidget()
} timeline: {
    StressEntry(date: .now, snapshot: .example)
    StressEntry(date: .now, snapshot: nil)
}

#Preview("Medium", as: .systemMedium) {
    StressWidget()
} timeline: {
    StressEntry(date: .now, snapshot: .example)
}
