import SwiftUI
import WatchConnectivity

/// The factory on the wrist: the state and agent count, quota, what needs a look and the projects. The feed URL and
/// token come from the iPhone app; the watch reads `status.json` once a minute while the app is on screen.
@main
struct FactoryBarWatchApp: App {
    @StateObject private var model = WatchModel()

    var body: some Scene {
        WindowGroup {
            WatchHome(model: model)
        }
    }
}

@MainActor
final class WatchModel: NSObject, ObservableObject {
    static let urlKey = "feedURL"

    @Published private(set) var feed: Feed?
    @Published private(set) var state: IconState = .idle
    @Published private(set) var checkedAt = Date()
    @Published private(set) var feedURL: String
    @Published private(set) var refreshing = false
    private var lastGood: Date?

    override init() {
        feedURL = UserDefaults.standard.string(forKey: Self.urlKey) ?? BuiltInFeed.url ?? ""
        super.init()
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    func refresh() async {
        guard let url = validFeedURL(feedURL), !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let result = await FeedClient(url: url, token: FeedToken.load() ?? BuiltInFeed.token).fetch()
        if case let .success(feed) = result {
            self.feed = feed
            lastGood = feed.heavyAt
        }
        checkedAt = Date()
        state = iconState(feed: result, now: checkedAt, lastGood: lastGood)
    }

    /// The iPhone app's settings; a new URL starts over, a new token alone reads the feed again.
    fileprivate func apply(_ context: [String: Any]) {
        guard let url = context["feedURL"] as? String else { return }
        let token = context["feedToken"] as? String
        let newToken = (token ?? "") != (FeedToken.load() ?? "")
        FeedToken.save(token)
        if url != feedURL {
            UserDefaults.standard.set(url, forKey: Self.urlKey)
            feedURL = url
            feed = nil
            lastGood = nil
        } else if !newToken {
            return
        }
        Task { await refresh() }
    }
}

extension WatchModel: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let context = session.receivedApplicationContext
        Task { @MainActor in self.apply(context) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        Task { @MainActor in self.apply(context) }
    }
}

/// Vertical pages, turned with the crown: the state now, what needs a look (only when something does), the
/// projects; a project opens its own screen: agents, roles, queue, stands, services, level. A swipe left leads to
/// the factory: its release, the quota windows, its scheduled work.
struct WatchHome: View {
    @ObservedObject var model: WatchModel

    var body: some View {
        NavigationStack {
            Group {
                if model.feedURL.isEmpty {
                    setup
                } else {
                    pages
                }
            }
            .containerBackground(model.state.color.gradient.opacity(0.45), for: .navigation)
            .navigationDestination(for: String.self) { WatchProjectView(model: model, name: $0) }
        }
        .task(id: model.feedURL) {
            // Once a minute while on screen; the task ends when the app leaves it.
            while !Task.isCancelled {
                await model.refresh()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private var setup: some View {
        VStack(spacing: 10) {
            FactoryIcon(state: .working(agents: 0), size: 40)
            Text("Open FactoryBar on your iPhone and set the feed there.")
                .font(.footnote).multilineTextAlignment(.center).foregroundStyle(.secondary)
        }
        .navigationTitle("Factory")
    }

    private var pages: some View {
        let issues = model.feed.map(factoryIssues) ?? []
        let active = model.feed?.projects.filter(isWorkingNow) ?? []
        // The crown turns the work's pages; a swipe left leads to the factory itself.
        return TabView {
            TabView {
                NowPage(model: model, issues: issues.count, active: active)
                if !issues.isEmpty {
                    IssuesPage(issues: issues)
                }
                if let feed = model.feed, !feed.projects.isEmpty {
                    ProjectsPage(feed: feed)
                }
            }
            .tabViewStyle(.verticalPage)
            if let feed = model.feed {
                FactoryPage(feed: feed, now: model.checkedAt)
            }
        }
        .tabViewStyle(.page)
    }
}

/// The state in the middle of the screen: the agent count or the state's word, which projects are at work, and
/// every agent's quota as rings in rings, centered under it.
private struct NowPage: View {
    @ObservedObject var model: WatchModel
    let issues: Int
    let active: [ProjectStatus]

    var body: some View {
        VStack(spacing: 2) {
            Spacer(minLength: 0)
            if case let .working(agents) = model.state, agents > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(agents)").font(.system(size: 52, weight: .bold, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText())
                    VStack(alignment: .leading, spacing: 0) {
                        Text(agents == 1 ? "agent" : "agents").font(.headline)
                        Text(model.state.title).font(.caption.weight(.semibold)).foregroundStyle(model.state.color)
                    }
                }
            } else {
                Text(heroTitle(state: model.state, feed: model.feed))
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(model.state.isNoData ? model.state.color : .primary)
                    .lineLimit(2).minimumScaleFactor(0.7)
            }
            Text(line).font(.footnote).foregroundStyle(.secondary)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let feed = model.feed, !quotaGauges(feed).isEmpty {
                // One ring set per agent, so every window of every agent fits: smaller as agents are added.
                QuotaRingsRow(groups: quotaGroups(feed), size: 52, spacing: 22)
            }
            Spacer(minLength: 0)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
        .toolbar {
            // Now, rather than at the next minute: after a dropped connection, or just to look.
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await model.refresh() }
                } label: {
                    if model.refreshing {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(model.refreshing)
                .accessibilityLabel("Refresh")
            }
            if issues > 0 {
                ToolbarItem(placement: .topBarLeading) {
                    Label("\(issues)", systemImage: "exclamationmark.triangle.fill")
                        .labelStyle(.titleAndIcon)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    /// Under the big line: the projects at work by name ("storefront, billing-api +1"), else the last work or
    /// the reason without data.
    private var line: String {
        guard model.feed != nil, !active.isEmpty else {
            return heroSubtitle(state: model.state, feed: model.feed, now: model.checkedAt)
        }
        let names = active.prefix(2).map(\.name).joined(separator: ", ")
        return active.count > 2 ? "\(names) +\(active.count - 2)" : names
    }
}

/// What needs a look, one card each.
private struct IssuesPage: View {
    let issues: [Issue]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(issues) { issue in
                    if let project = issue.project {
                        NavigationLink(value: project) { IssueCard(issue: issue) }.buttonStyle(.plain)
                    } else {
                        IssueCard(issue: issue)
                    }
                }
            }
        }
        .navigationTitle("Needs a look")
    }
}

/// One thing to look at; a tap opens its project where it has one.
private struct IssueCard: View {
    let issue: Issue

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: issue.symbol).foregroundStyle(issue.tint).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(issue.title).font(.footnote.weight(.semibold)).lineLimit(1)
                Text(issue.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.orange.opacity(0.15)))
    }
}

/// Every project, the working and waiting ones first; a tap opens the project.
private struct ProjectsPage: View {
    let feed: Feed

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(orderedProjects(feed)) { p in
                    let status = rowStatus(p, quota: feed.quota)
                    NavigationLink(value: p.name) {
                        HStack(spacing: 8) {
                            StatusBadge(status: status, size: 26)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(p.name).font(.footnote.weight(.semibold)).lineLimit(1)
                                Text(shortStatus(status)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                // Under the status, not beside the name: two tags leave the name a few letters.
                                if !agentTags(p).isEmpty {
                                    HStack(spacing: 4) { AgentTags(project: p, font: .system(size: 9, weight: .semibold)) }
                                        .padding(.top, 2)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle("Projects")
    }
}

/// The factory itself: the release the server runs, the agents' quota windows, its scheduled work.
private struct FactoryPage: View {
    let feed: Feed
    let now: Date

    var body: some View {
        List {
            if let v = factoryVersionText(feed.factory) {
                line(Image(systemName: "shippingbox.fill").foregroundStyle(v.behind ? .orange : .secondary),
                     "Release", v.behind ? "\(v.text) · update out" : v.text)
            }
            let groups = quotaGroups(feed)
            if !groups.isEmpty {
                Section("Quota") {
                    ForEach(groups.flatMap(\.gauges)) { g in
                        line(AgentIcon(agent: g.agent, size: 16), windowName(g.short),
                             (["\(Int(g.pct.rounded()))%"] + [g.resetsAt.flatMap { untilText($0, now: now) }
                                .map { "\($0) left" }].compactMap { $0 }).joined(separator: " · "),
                             tint: quotaTint(agent: g.agent, pct: g.pct, blocked: g.blocked))
                    }
                }
            }
            if let jobs = feed.scheduled?.server, !jobs.isEmpty {
                Section("Scheduled") {
                    ForEach(jobs) { j in
                        line(Image(systemName: jobSymbol(j)).foregroundStyle(jobTint(j) ?? .secondary), jobLabel(j),
                             jobText(j, now: now))
                    }
                }
            }
            if let routines = feed.scheduled?.cloud?.routines, !routines.isEmpty {
                Section("Routines") {
                    ForEach(routines) { r in
                        line(Image(systemName: "cloud.fill").foregroundStyle(r.enabled && r.result == "failed" ? .red : .secondary),
                             r.name, routineText(r, now: now))
                    }
                }
            }
        }
        .navigationTitle("Factory")
    }

    private func line<Icon: View>(_ icon: Icon, _ title: String, _ value: String, tint: Color = .secondary) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            icon.frame(width: 18)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.footnote.weight(.semibold))
                if !value.isEmpty { Text(value).font(.caption2).foregroundStyle(tint).lineLimit(2) }
            }
        }
    }
}

/// One project on the wrist: its state, who works on it, its roles, queue, stands and services.
private struct WatchProjectView: View {
    @ObservedObject var model: WatchModel
    let name: String

    var body: some View {
        Group {
            if let feed = model.feed, let p = feed.projects.first(where: { $0.name == name }) {
                content(p, feed: feed)
            } else {
                Text(model.feed == nil ? "Waiting for the feed." : "Not in the feed.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle(name)
    }

    private func content(_ p: ProjectStatus, feed: Feed) -> some View {
        let status = rowStatus(p, quota: feed.quota)
        let now = model.checkedAt
        return List {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    StatusBadge(status: status, size: 30)
                    Text(statusText(status, now: now)).font(.footnote).lineLimit(3)
                }
                if let error = p.error {
                    Label(error, systemImage: "exclamationmark.triangle.fill").font(.caption2).foregroundStyle(.orange)
                }
            }
            .listRowBackground(Color.clear)
            let agents = agentFacts(p, now: now)
            if !agents.isEmpty {
                Section("Agents") {
                    ForEach(agents) { fact in
                        row(icon: FactIcon(symbol: fact.symbol, tint: fact.tone.color, size: 16), title: fact.title,
                            value: fact.subagents > 0 ? "\(fact.value) · \(fact.subagents) subagents" : fact.value)
                    }
                }
            }
            let roles = roleFacts(p, feed: feed)
            if !roles.isEmpty {
                Section("Roles") {
                    ForEach(roles) { r in
                        row(icon: FactIcon(symbol: r.symbol, tint: r.tone.color, size: 16), title: r.title, value: r.value)
                    }
                }
            }
            Section {
                row(icon: Image(systemName: "tray.full.fill"), title: "Queue",
                    value: p.queueReady > 0 ? "\(p.queueReady) ready" : "empty")
                if let stands = p.stands, !stands.isEmpty {
                    row(icon: Image(systemName: "display"), title: "Stands",
                        value: "\(stands.filter(\.running).count) of \(stands.count) running")
                }
                if p.oncall.installed {
                    row(icon: Image(systemName: "person.bubble.fill"), title: "On-call", value: oncallText(p.oncall, now: now))
                }
                if p.watchdog.installed {
                    row(icon: Image(systemName: "checkmark.shield.fill"), title: "Watchdog", value: p.watchdog.isRunning ? "on" : "off")
                    if let channel = channelText(p.watchdog, now: now) {
                        row(icon: Image(systemName: "arrow.right.circle.fill"), title: "Channel", value: channel)
                    }
                }
                if let level = p.level {
                    row(icon: Image(systemName: "stairs"), title: "Level", value: "\(level.level) · \(level.name)")
                }
            }
        }
    }

    private func row<Icon: View>(icon: Icon, title: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            icon.frame(width: 18)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.footnote.weight(.semibold))
                Text(value).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }
}
