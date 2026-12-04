import SwiftUI

/// The factory on the phone: the state at a glance, live over `/events` while the app is open.
@main
struct FactoryBarIOSApp: App {
    @StateObject private var model = FeedModel.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
        }
        .onChange(of: phase) { _, phase in
            switch phase {
            case .active: model.resume()
            case .background: model.pause()
            default: break
            }
        }
    }
}

/// The phone layout in a compact width (iPhone, iPad in a narrow split), the sidebar layout in a regular one.
struct RootView: View {
    @ObservedObject var model: FeedModel
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        Group {
            if width == .regular {
                WideScreen(model: model)
            } else {
                StatusScreen(model: model)
            }
        }
        .onAppear {
            WatchSync.shared.start()
            WatchSync.shared.send(url: model.feedURL, token: model.feedToken)
        }
        .onChange(of: model.feedURL) { _, url in WatchSync.shared.send(url: url, token: model.feedToken) }
        .onChange(of: model.feedToken) { _, token in WatchSync.shared.send(url: model.feedURL, token: token) }
    }
}

enum Route: Hashable {
    case project(String)
    case schedule
}

struct StatusScreen: View {
    @ObservedObject var model: FeedModel
    @State private var path: [Route] = []
    @State private var editing = false

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if model.feedURL.isEmpty {
                    Onboarding { editing = true }
                } else {
                    list
                }
            }
            .navigationTitle("Factory")
            .navigationDestination(for: Route.self) { route in
                switch route {
                case let .project(name): ProjectScreen(model: model, name: name)
                case .schedule: ScheduleScreen(model: model)
                }
            }
            .toolbar {
                if !model.feedURL.isEmpty {
                    Button { editing = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                }
            }
        }
        .sheet(isPresented: $editing) {
            SettingsScreen(url: model.feedURL, token: model.feedToken) { url, token in
                model.configure(url: url, token: token)
            }
        }
        // factorybar://project/<name> from the widget: straight to that project.
        .onOpenURL { url in
            if let name = projectName(in: url) { path = [.project(name)] }
        }
    }

    private var list: some View {
        let feed = model.feed
        let projects = feed.map(orderedProjects) ?? []
        let active = projects.filter(isWorkingNow)
        let idle = projects.filter { !isWorkingNow($0) }
        let issues = feed.map(factoryIssues) ?? []
        return List {
            Section {
                HeroCard(state: model.state, feed: feed, connection: model.connectionKind)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            if case let .noData(_, lastGood) = model.state {
                Section {
                    Label(model.noDataAdvice, systemImage: model.noDataSymbol)
                    if let lastGood {
                        LabeledContent("Last update", value: dayAndTime(lastGood, now: model.checkedAt))
                    }
                }
            }
            if !issues.isEmpty {
                Section("Needs attention") {
                    ForEach(issues) { issue in
                        NavigationLink(value: issue.project.map(Route.project) ?? .schedule) {
                            Label {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(issue.title).font(.subheadline.weight(.semibold))
                                    Text(issue.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                                }
                            } icon: {
                                Image(systemName: issue.symbol).foregroundStyle(issue.tint)
                            }
                        }
                    }
                }
            }
            if let feed {
                Section("Quota") {
                    QuotaCard(groups: quotaGroups(feed), now: model.checkedAt).padding(.vertical, 6)
                }
                if !active.isEmpty {
                    Section("Working now") { rows(active, feed: feed) }
                }
                if !idle.isEmpty {
                    Section(active.isEmpty ? "Projects" : "Idle") { rows(idle, feed: feed) }
                }
                if projects.isEmpty {
                    Section { Text("No projects in the feed").foregroundStyle(.secondary) }
                }
                Section {
                    NavigationLink(value: Route.schedule) {
                        Label {
                            HStack {
                                Text("Scheduled work")
                                Spacer()
                                if scheduledNeedsAttention(feed.scheduled) {
                                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                }
                            }
                        } icon: {
                            Image(systemName: "calendar.badge.clock")
                        }
                    }
                } footer: {
                    Text(updatedText(feed)).frame(maxWidth: .infinity).padding(.top, 8)
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { model.refreshNow() }
        .animation(.snappy, value: feed?.projects.map(\.name))
    }

    private func rows(_ projects: [ProjectStatus], feed: Feed) -> some View {
        ForEach(projects) { p in
            NavigationLink(value: Route.project(p.name)) {
                ProjectListRow(project: p, quota: feed.quota, now: model.checkedAt)
            }
        }
    }

}

/// First launch: what the app is and the one thing it needs.
struct Onboarding: View {
    let connect: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            FactoryIcon(state: .working(agents: 0), size: 72)
            VStack(spacing: 8) {
                Text("Connect your factory").font(.title2.weight(.bold))
                Text("FactoryBar reads the status feed that fleet.py serve publishes on your server. It never changes anything there.")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            Button(action: connect) {
                Text("Add Feed URL").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 32)
    }
}
