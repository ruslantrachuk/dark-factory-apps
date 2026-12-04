import SwiftUI
import WidgetKit

struct FactoryEntry: TimelineEntry {
    let date: Date
    let feed: Feed?
    let state: IconState
}

struct Provider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> FactoryEntry {
        FactoryEntry(date: Date(), feed: nil, state: .idle)
    }

    func snapshot(for configuration: FeedURLIntent, in context: Context) async -> FactoryEntry {
        if context.isPreview, feed(for: configuration) == nil, let feed = sampleFeed(now: Date()) {
            return FactoryEntry(date: Date(), feed: feed, state: iconState(feed: .success(feed), now: Date(), lastGood: nil))
        }
        return await entry(for: configuration)
    }

    #if os(watchOS)
    /// The watch face lists complications from these; the feed URL is filled in when the complication is edited.
    func recommendations() -> [AppIntentRecommendation<FeedURLIntent>] {
        [AppIntentRecommendation(intent: FeedURLIntent(), description: "Factory")]
    }
    #endif

    /// One entry; the system is asked to reload in 15 minutes and picks the exact moment.
    func timeline(for configuration: FeedURLIntent, in context: Context) async -> Timeline<FactoryEntry> {
        let entry = await entry(for: configuration)
        return Timeline(entries: [entry], policy: .after(entry.date.addingTimeInterval(900)))
    }

    private func entry(for configuration: FeedURLIntent) async -> FactoryEntry {
        let result: Result<Feed, Error>
        if let feed = feed(for: configuration) {
            result = await FeedClient(url: feed.url, token: feed.token).fetch()
        } else {
            result = .failure(FeedError.notConfigured)
        }
        let now = Date()
        // The widget keeps no history, so a fetch error has no last good time to show.
        return FactoryEntry(date: now, feed: try? result.get(), state: iconState(feed: result, now: now, lastGood: nil))
    }

    /// The widget's own feed, or the one the build carries: the watch face cannot edit a complication's URL.
    private func feed(for configuration: FeedURLIntent) -> (url: URL, token: String?)? {
        chooseFeed(url: configuration.feedURL, token: configuration.feedToken,
                   builtInURL: BuiltInFeed.url, builtInToken: BuiltInFeed.token)
    }
}
