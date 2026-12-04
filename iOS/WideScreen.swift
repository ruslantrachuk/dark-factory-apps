import SwiftUI

/// The iPad in a regular width: one dashboard that uses the width (state and quota side by side, the projects as a
/// grid of cards); a project or the scheduled work opens over it, as on the phone. No sidebar: it would only list
/// the projects the grid already shows.
struct WideScreen: View {
    @ObservedObject var model: FeedModel
    @State private var path: [Route] = []
    @State private var editing = false

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if model.feedURL.isEmpty {
                    Onboarding { editing = true }
                } else {
                    Dashboard(model: model) { path.append($0) }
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
                    Button { path.append(.schedule) } label: { Image(systemName: "calendar.badge.clock") }
                        .accessibilityLabel("Scheduled work")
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
        .onOpenURL { url in
            if let name = projectName(in: url) { path = [.project(name)] }
        }
    }
}

/// The overview on a wide screen: the state and the quota side by side, what needs a look, the projects as cards.
private struct Dashboard: View {
    @ObservedObject var model: FeedModel
    let open: (Route) -> Void

    var body: some View {
        let feed = model.feed
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top, spacing: 16) {
                    HeroCard(state: model.state, feed: feed, connection: model.connectionKind)
                    if let feed {
                        card {
                            VStack(alignment: .leading, spacing: 14) {
                                Text("Quota").font(.headline)
                                let groups = quotaGroups(feed)
                                if !groups.isEmpty {
                                    QuotaCard(groups: groups, now: model.checkedAt)
                                } else {
                                    Text("Quota unknown").foregroundStyle(.secondary)
                                }
                            }
                        }
                        .frame(width: 280)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                if case let .noData(_, lastGood) = model.state {
                    card {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(model.noDataAdvice, systemImage: model.noDataSymbol)
                            if let lastGood {
                                Text("Last update \(dayAndTime(lastGood, now: model.checkedAt))")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if let feed {
                    let issues = factoryIssues(feed)
                    if !issues.isEmpty {
                        section("Needs attention") {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 12)], spacing: 12) {
                                ForEach(issues) { issue in
                                    Button { open(issue.project.map(Route.project) ?? .schedule) } label: {
                                        card {
                                            HStack(spacing: 12) {
                                                Image(systemName: issue.symbol).font(.title3).foregroundStyle(issue.tint)
                                                    .frame(width: 28)
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(issue.title).font(.subheadline.weight(.semibold))
                                                    Text(issue.detail).font(.subheadline).foregroundStyle(.secondary)
                                                        .lineLimit(2)
                                                }
                                                Spacer(minLength: 0)
                                            }
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    let projects = orderedProjects(feed)
                    section("Projects") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 12)], spacing: 12) {
                            ForEach(projects) { p in
                                Button { open(.project(p.name)) } label: { ProjectCard(project: p, feed: feed, now: model.checkedAt) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                    Text(updatedText(feed)).font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(24)
        }
        .background(Color(.systemGroupedBackground))
        .refreshable { model.refreshNow() }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.weight(.semibold))
            content()
        }
    }
}

/// A rounded white card on the grouped background.
private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    content()
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
}

/// A project on the dashboard: badge and modules on top, name, status, queue and level. Its problems are in
/// "Needs attention" above, not repeated here.
private struct ProjectCard: View {
    let project: ProjectStatus
    let feed: Feed
    let now: Date

    var body: some View {
        let status = rowStatus(project, quota: feed.quota)
        card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    StatusBadge(status: status, size: 40)
                    Spacer()
                    ModuleIcons(project: project).font(.subheadline)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name).font(.headline).lineLimit(1)
                    Text(statusText(status, now: now)).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    AgentTags(project: project, font: .caption.weight(.medium))
                    if project.queueReady > 0 {
                        tag("\(project.queueReady) queued", symbol: "tray.full.fill", tint: .accentColor)
                    }
                    if let level = project.level {
                        tag("Level \(level.level)", symbol: "stairs", tint: .secondary)
                    }
                }
            }
        }
        .frame(minHeight: 150)
        .overlay {
            if project.working {
                RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1.5)
            }
        }
    }

    private func tag(_ text: String, symbol: String, tint: Color) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption.weight(.medium)).lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Capsule().fill(tint.opacity(0.12)))
            .foregroundStyle(tint)
    }
}
