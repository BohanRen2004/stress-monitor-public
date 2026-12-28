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
            AccessoryStressView(entry: entry)
                // Health data: hidden on the watch face while the Watch is locked.
                .privacySensitive()
                .containerBackground(Color.clear, for: .widget)
        }
        .configurationDisplayName(tr("Phewy"))
        .description(tr("My face shows how stressed you are right now."))
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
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
