import SwiftUI
import WidgetKit
#if os(macOS)
import AppKit
private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
#else
import UIKit
private var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }
#endif

/// Holds one `/events` connection (no polling) and keeps the last feed; re-evaluates the state only at the moments it
/// can change without a message — ten seconds after a drop, or when the heavy facts turn 45 minutes old.
@MainActor
final class FeedModel: ObservableObject {
    static let urlKey = "feedURL"
    static let shared = FeedModel()

    @Published private(set) var feed: Feed?
    @Published private(set) var everReceived = false
    @Published private(set) var connected = false
    /// Since when there is no connection; nil while connected.
    @Published private(set) var lostAt: Date?
    @Published private(set) var checkedAt = Date()
    @Published private(set) var refreshing = false
    @Published var feedURL: String {
        didSet {
            UserDefaults.standard.set(feedURL, forKey: Self.urlKey)
            restart()
        }
    }
    /// FLEET_FEED_TOKEN when the server asks for one; in the Keychain, never in the defaults.
    @Published var feedToken: String {
        didSet {
            FeedToken.save(feedToken)
            restart()
        }
    }
    /// The server answered 401: a token is missing or wrong. Cleared by the next good connection.
    @Published private(set) var authError: FeedError?

    /// The project unfolded in the drop-down.
    @Published var expanded: String?
    /// The factory tile's own details unfolded.
    @Published var factoryExpanded = false

    /// The low point of the blink when work starts (off with Reduce motion).
    @Published private(set) var dim = false

    private var stream: FeedStream?
    /// Set by `pause()`: `resume()` reconnects only then, not on the first activation after launch.
    private var paused = false
    private var deadline: Task<Void, Never>?
    private var blinker: Task<Void, Never>?

    private init() {
        // what was set here, else the feed the build carries (none in the Mac app)
        feedURL = UserDefaults.standard.string(forKey: Self.urlKey) ?? BuiltInFeed.url ?? ""
        feedToken = FeedToken.load() ?? BuiltInFeed.token ?? ""
        restart()
    }

    var state: IconState {
        if let authError { return .noData(reason: authError.errorDescription ?? "Feed token rejected", lastGood: feed?.heavyAt) }
        return liveState(feed: feed, everReceived: everReceived, lostAt: lostAt, now: checkedAt)
    }

    /// Both settings at once, so the stream restarts once.
    func configure(url: String, token: String) {
        guard url != feedURL || token != feedToken else { return }
        FeedToken.save(token)
        UserDefaults.standard.set(url, forKey: Self.urlKey)
        _feedToken = Published(initialValue: token)
        _feedURL = Published(initialValue: url)
        objectWillChange.send()
        restart()
    }

    func restart() {
        stream?.stop()
        feed = nil
        everReceived = false
        connected = false
        lostAt = Date()
        authError = nil
        guard let url = validFeedURL(feedURL) else { return }
        stream = FeedStream(feedURL: url, token: feedToken.isEmpty ? nil : feedToken) { [weak self] event in
            self?.handle(event)
        }
        stream?.start()
        rearm()
    }

    private func handle(_ event: FeedStream.Event) {
        let before = state
        let firstMessage = !everReceived
        switch event {
        case .connected:
            connected = true
            lostAt = nil
            authError = nil
        case let .message(feed):
            self.feed = feed
            reloadWidget(for: feed)
            everReceived = true
            connected = true
            lostAt = nil
            endRefresh()
        case .disconnected:
            connected = false
            if lostAt == nil { lostAt = Date() }
            endRefresh()
        case let .refused(error):
            connected = false
            if lostAt == nil { lostAt = Date() }
            authError = error
            endRefresh()
        }
        checkedAt = Date()
        if !firstMessage, shouldBlink(from: before, to: state) { blink() }
        rearm()
    }

    /// Wakes once, at the next moment the state can change on its own; nothing runs in between.
    private func rearm() {
        deadline?.cancel()
        guard let at = stateDeadline(feed: feed, lostAt: lostAt, now: Date()) else { return }
        deadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, at.timeIntervalSinceNow) + 0.1))
            guard let self, !Task.isCancelled else { return }
            self.checkedAt = Date()
            self.rearm()
        }
    }

    private var widgetThrottle = WidgetThrottle()
    private var widgetReload: Task<Void, Never>?

    /// The system decides when the widget actually redraws; this only asks, when its rows change, at most every 30 s.
    private func reloadWidget(for feed: Feed) {
        switch widgetThrottle.offer(widgetSignature(feed), now: Date()) {
        case .none:
            return
        case .now:
            WidgetCenter.shared.reloadAllTimelines()
        case let .at(date):
            guard widgetReload == nil else { return }
            widgetReload = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow)))
                guard let self, !Task.isCancelled else { return }
                self.widgetThrottle.fired(at: Date())
                self.widgetReload = nil
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
    }

    private var refreshStarted: Date?

    /// The Refresh button: drop the connection and open a new one at once (the back-off starts over).
    func refreshNow() {
        guard let stream else { return }  // no feed URL: nothing to refresh, and no event would end the spinner
        refreshing = true
        refreshStarted = Date()
        stream.start()
    }

    /// The spinner stays at least half a second: a private-network reconnect is too fast to see.
    private func endRefresh() {
        guard refreshing, let started = refreshStarted else { return }
        refreshStarted = nil
        let left = 0.5 - Date().timeIntervalSince(started)
        Task { [weak self] in
            if left > 0 { try? await Task.sleep(for: .seconds(left)) }
            self?.refreshing = false
        }
    }

    /// iOS cannot keep the connection in the background: it closes on the way out and reopens on the way back.
    func pause() {
        paused = true
        stream?.stop()
        deadline?.cancel()
    }

    func resume() {
        guard paused, stream != nil else { return }
        paused = false
        checkedAt = Date()
        stream?.start()
        rearm()
    }

    /// Three slow blinks, then a steady icon: a continuous pulse kept the app awake and cost ~1 % CPU.
    private func blink() {
        guard !reduceMotion else { return }
        blinker?.cancel()
        blinker = Task { [weak self] in
            for _ in 0..<6 {
                try? await Task.sleep(for: .milliseconds(600))
                guard let self, !Task.isCancelled else { return }
                self.dim.toggle()
            }
            self?.dim = false
        }
    }
}

/// What the cards say about the connection, the same on the phone and the Mac.
extension FeedModel {
    var connectionKind: ConnectionPill.Kind {
        if authError == .insecureToken { return .needsHttps }
        if authError != nil { return .rejected }
        if connected { return .live }
        return everReceived ? .reconnecting : .connecting
    }

    var noDataAdvice: String {
        if authError == .insecureToken {
            return "The token is sent only over https, or over http to a private or Tailscale address."
        }
        if authError != nil { return "The server wants FLEET_FEED_TOKEN. Set it in Settings." }
        return connected ? "Live changes still arrive; the 15-minute update is missing."
                         : "Can't reach the server. Reconnecting automatically."
    }

    var noDataSymbol: String { authError != nil ? "key.slash" : "wifi.exclamationmark" }
}
