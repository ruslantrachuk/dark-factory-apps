import SwiftUI

// The drop-down laid out like the phone: what needs a look, the projects working now and idle as grouped cards, the
// scheduled work; a project still unfolds in place.

/// The sections under the factory and quota cards.
struct MenuSections: View {
    let feed: Feed
    let now: Date
    @Binding var expanded: String?
    @Binding var scheduledOpen: Bool

    var body: some View {
        let projects = orderedProjects(feed)
        let active = projects.filter(isWorkingNow)
        let idle = projects.filter { !isWorkingNow($0) }
        let issues = factoryIssues(feed)
        VStack(alignment: .leading, spacing: 12) {
            if !issues.isEmpty {
                section("Needs attention") {
                    rows(issues) { issue in
                        IssueRow(issue: issue) {
                            if let project = issue.project { expanded = project } else { scheduledOpen = true }
                        }
                    }
                }
            }
            if !active.isEmpty { section("Working now") { rows(active, content: tile) } }
            if !idle.isEmpty { section(active.isEmpty ? "Projects" : "Idle") { rows(idle, content: tile) } }
            if projects.isEmpty {
                card { Text("No projects in the feed").font(.system(size: 12)).foregroundStyle(.secondary).padding(10) }
            }
            card { ScheduledRow(feed: feed, now: now, open: $scheduledOpen) }
        }
    }

    private func tile(_ p: ProjectStatus) -> some View {
        AccordionTile(project: p, quota: feed.quota, now: now, agents: agentFacts(p, now: now),
                      roles: roleFacts(p, feed: feed),
                      expanded: Binding(get: { expanded == p.id }, set: { expanded = $0 ? p.id : nil }), grouped: true)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 6)
            card(content: content)
        }
    }

    /// Rows of one card, a hairline between them as in the phone's grouped list.
    private func rows<Item: Identifiable, Row: View>(_ items: [Item], @ViewBuilder content: @escaping (Item) -> Row)
        -> some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                if i > 0 { Divider().padding(.leading, 50) }
                content(item)
            }
        }
    }
}

/// A rounded card on the drop-down's material.
func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    content()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cardFill))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
}

/// Something to look at; a click unfolds its project, or the scheduled work.
private struct IssueRow: View {
    let issue: Issue
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: issue.symbol).foregroundStyle(issue.tint).frame(width: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(issue.title).font(.system(size: 13, weight: .semibold))
                    Text(issue.detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .contentShape(Rectangle())
            .background(hovering ? Color.primary.opacity(0.05) : Color.clear)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0; pointingHand($0) }
    }
}

/// "Scheduled work", with a warning when a job or routine needs a look; a click unfolds the jobs and routines.
private struct ScheduledRow: View {
    let feed: Feed
    let now: Date
    @Binding var open: Bool
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { open.toggle() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "calendar.badge.clock").foregroundStyle(.secondary).frame(width: 30)
                    Text("Scheduled work").font(.system(size: 13))
                    if scheduledNeedsAttention(feed.scheduled) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .animation(chevronTurn, value: open)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0; pointingHand($0) }
            if open {
                Divider()
                FactoryDetails(feed: feed, now: now)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(hovering ? Color.primary.opacity(0.05) : Color.clear)
    }
}
