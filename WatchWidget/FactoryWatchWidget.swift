import SwiftUI
import WidgetKit

/// The watch face: one circle with the same glyph and agent count as the menu bar icon. The longer families were
/// dropped: on a wrist only the count reads at a glance. Its feed URL and token are set when the complication is
/// edited (the watch app's are not shared: that needs an App Group, which a free personal team does not have).
@main
struct FactoryWatchWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "FactoryWatchWidget", intent: FeedURLIntent.self, provider: Provider()) { entry in
            WatchComplication(entry: entry)
        }
        .configurationDisplayName("Factory")
        .description("Agents at work, or what the factory is doing.")
        .supportedFamilies([.accessoryCircular])
    }
}

private struct WatchComplication: View {
    let entry: FactoryEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        AccessoryView(entry: entry, family: family)
    }
}
