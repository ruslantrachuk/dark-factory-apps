import SwiftUI
import WidgetKit

// The Home Screen widgets on iOS, in the app's language: the state set large on a wash of its color, quota, the
// projects that matter and how many things need a look. The Lock Screen ones are `AccessoryView`.

/// The wash behind every phone widget: the system background tinted by the state, as the app's hero card.
struct PhoneWidgetBackground: View {
    let state: IconState

    var body: some View {
        ZStack {
            #if os(iOS)
            Color(.systemBackground)
            #else
            Color(nsColor: .windowBackgroundColor)
            #endif
            LinearGradient(colors: [state.color.opacity(0.24), state.color.opacity(0.03)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

/// Glyph, the agent count or the state's word, and its line underneath.
private struct StateBlock: View {
    let entry: FactoryEntry
    var big: CGFloat = 44

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if case let .working(agents) = entry.state, agents > 0 {
                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    Text("\(agents)").font(.system(size: big, weight: .bold, design: .rounded).monospacedDigit())
                        .minimumScaleFactor(0.6)
                    Text(agents == 1 ? "agent" : "agents").font(.subheadline.weight(.semibold))
                }
                Text(entry.state.title).font(.caption.weight(.semibold)).foregroundStyle(entry.state.color)
            } else {
                Text(heroTitle(state: entry.state, feed: entry.feed))
                    .font(.system(size: big * 0.55, weight: .bold, design: .rounded))
                    .foregroundStyle(entry.state.isNoData ? entry.state.color : .primary)
                    .lineLimit(2).minimumScaleFactor(0.7)
            }
        }
    }
}

/// "3" on orange when things need a look; nothing otherwise.
private struct IssuesBadge: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Label("\(count)", systemImage: "exclamationmark.triangle.fill")
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(Capsule().fill(Color.orange.opacity(0.18)))
                .foregroundStyle(.orange)
        }
    }
}

/// One bar for a quota window: the small widget's line per agent.
private struct QuotaBar: View {
    let label: String
    let value: Double
    var blocked = false
    var agent = "claude"

    var body: some View {
        let tint = quotaTint(agent: agent, pct: value, blocked: blocked)
        HStack(spacing: 6) {
            HStack(spacing: 2) {
                AgentIcon(agent: agent, size: 10)
                Text(label)
            }
            .font(.caption2.weight(.semibold)).foregroundStyle(.secondary).fixedSize()
            .frame(minWidth: 30, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(tint.opacity(0.18))
                    Capsule().fill(tint).frame(width: max(4, g.size.width * min(max(value, 0), 100) / 100))
                }
            }
            .frame(height: 5)
            Text("\(Int(value.rounded()))%")
                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 30, alignment: .trailing)
        }
    }
}

/// A project as one line: badge, name, status; a tap opens the app at it. `short` keeps the status to what fits
/// half a medium widget.
private struct ProjectLine: View {
    let project: ProjectStatus
    let quota: Quota?
    let now: Date
    var short = false

    var body: some View {
        let status = rowStatus(project, quota: quota)
        Link(destination: projectLink(project.name)) {
            HStack(spacing: 8) {
                StatusBadge(status: status, size: 26)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 4) {
                        Text(project.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        if !short { AgentTags(project: project) }
                    }
                    // Half a medium widget has no room for tags beside the name: they take the status line, whose
                    // agent count the big number beside already says.
                    if short && !agentTags(project).isEmpty {
                        HStack(spacing: 4) { AgentTags(project: project) }
                    } else {
                        Text(short ? shortStatus(status) : statusText(status, now: now))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if project.error != nil {
                    Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                }
            }
        }
    }
}

struct PhoneSmallWidget: View {
    let entry: FactoryEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                FactoryIcon(state: entry.state, size: 18)
                Spacer()
                IssuesBadge(count: entry.feed.map { factoryIssues($0).count } ?? 0)
            }
            StateBlock(entry: entry, big: 40).padding(.top, 6)
            Spacer(minLength: 6)
            // One bar per agent, its fullest window: what decides whether work goes on.
            if let feed = entry.feed, !quotaGroups(feed).isEmpty {
                VStack(spacing: 5) {
                    ForEach(fullestPerAgent(feed)) { g in
                        QuotaBar(label: g.short, value: g.pct, blocked: g.blocked, agent: g.agent)
                    }
                }
            } else {
                Text(lineUnder).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .containerBackground(for: .widget) { PhoneWidgetBackground(state: entry.state) }
    }

    private var lineUnder: String {
        if case let .noData(_, lastGood) = entry.state {
            return lastGood.map { "Last update \(clock($0))" } ?? "No update yet"
        }
        return ""
    }
}

/// Each agent's fullest quota window.
private func fullestPerAgent(_ feed: Feed) -> [QuotaGaugeItem] {
    quotaGroups(feed).compactMap { $0.gauges.max { $0.pct < $1.pct } }
}

/// The large widget's header in the medium's width: the state on the left, the quota columns on the right, then the
/// projects that matter, two side by side.
struct PhoneMediumWidget: View {
    let entry: FactoryEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        FactoryIcon(state: entry.state, size: 18)
                        IssuesBadge(count: entry.feed.map { factoryIssues($0).count } ?? 0)
                    }
                    StateBlock(entry: entry, big: 38)
                }
                .layoutPriority(1)
                if let feed = entry.feed, !quotaGauges(feed).isEmpty {
                    QuotaRingsRow(groups: quotaGroups(feed), size: 50).frame(maxWidth: .infinity)
                }
            }
            Spacer(minLength: 0)
            if let feed = entry.feed {
                HStack(spacing: 12) {
                    ForEach(orderedProjects(feed).prefix(2)) { ProjectLine(project: $0, quota: feed.quota, now: entry.date, short: true) }
                }
            } else {
                Text(heroSubtitle(state: entry.state, feed: nil, now: entry.date))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .containerBackground(for: .widget) { PhoneWidgetBackground(state: entry.state) }
    }
}

struct PhoneLargeWidget: View {
    let entry: FactoryEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // The header: the factory's state on the left, the quota as rings on the right, one block.
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    FactoryIcon(state: entry.state, size: 20)
                    StateBlock(entry: entry, big: 44)
                }
                .layoutPriority(1)
                if let feed = entry.feed, !quotaGauges(feed).isEmpty {
                    QuotaRingsRow(groups: quotaGroups(feed), size: 56).frame(maxWidth: .infinity)
                }
            }
            let subtitle = heroSubtitle(state: entry.state, feed: entry.feed, now: entry.date)
            if !subtitle.isEmpty {
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if let feed = entry.feed {
                let issues = factoryIssues(feed)
                if let first = issues.first {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text(issues.count == 1 ? "\(first.title): \(first.detail)" : "\(issues.count) things need a look")
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.14)))
                }
                let projects = orderedProjects(feed)
                let shown = issues.isEmpty ? 5 : 4
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(projects.prefix(shown)) { ProjectLine(project: $0, quota: feed.quota, now: entry.date) }
                }
                Spacer(minLength: 0)
                HStack {
                    if projects.count > shown {
                        Text("+\(projects.count - shown) more")
                    }
                    Spacer()
                    Text("Updated \(clock(feed.heavyAt))")
                }
                .font(.caption2).foregroundStyle(.secondary)
            } else {
                Spacer()
            }
        }
        .containerBackground(for: .widget) { PhoneWidgetBackground(state: entry.state) }
    }
}
