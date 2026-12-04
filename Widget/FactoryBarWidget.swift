import SwiftUI
import WidgetKit

struct FactoryWidgetView: View {
    let entry: FactoryEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            AccessoryView(entry: entry, family: family)
        #if os(iOS) || os(macOS)
        case .systemSmall:
            PhoneSmallWidget(entry: entry)
        case .systemMedium:
            PhoneMediumWidget(entry: entry)
        case .systemLarge:
            PhoneLargeWidget(entry: entry)
        #endif
        default:
            large
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 8) {
            SummaryTiles(state: entry.state, feed: entry.feed, now: entry.date)
            if case let .noData(_, lastGood) = entry.state {
                NoDataView(reason: "The widget tries again in 15 minutes.", lastGood: lastGood)
            } else if let feed = entry.feed {
                StatusList(feed: feed, now: entry.date, linkRows: true, compact: true, limit: 5)
                Spacer(minLength: 0)
                Text(updatedText(feed)).font(.system(size: 10)).foregroundStyle(.secondary).padding(.leading, 4)
            }
            Spacer(minLength: 0)
        }
        .containerBackground(.background, for: .widget)
    }
}

@main
struct FactoryBarWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "FactoryBarWidget", intent: FeedURLIntent.self, provider: Provider()) { entry in
            FactoryWidgetView(entry: entry)
        }
        .configurationDisplayName("Factory")
        .description("The factory at a glance: agents at work, quota, projects and what needs a look.")
        .supportedFamilies(families)
    }
}

#if os(iOS)
private let families: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge, .accessoryCircular]
#elseif os(macOS)
private let families: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge]
#else
private let families: [WidgetFamily] = [.systemLarge]
#endif
