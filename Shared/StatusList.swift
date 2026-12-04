import SwiftUI
#if os(macOS)
import AppKit
#endif

// Layout in the style of Control Center: a summary tile and a quota tile on top, one rounded tile per project.

/// A rounded Control Center tile; `active` tints it with the accent color.
struct Tile<Content: View>: View {
    var active = false
    var highlighted = false
    var padding: CGFloat = 10
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(fill))
    }

    private var fill: Color {
        if active { return Color.accentColor.opacity(highlighted ? 0.2 : 0.12) }
        return Color.primary.opacity(highlighted ? 0.1 : 0.05)
    }
}

/// The factory tile: state and what runs, then the quota gauges with time to each reset. With `expanded` (the
/// drop-down) a click folds out the scheduled work below, like a project's details.
struct SummaryTiles: View {
    let state: IconState
    let feed: Feed?
    let now: Date
    var expanded: Binding<Bool>? = nil
    @State private var hovering = false

    var body: some View {
        let open = expanded?.wrappedValue == true
        Tile(highlighted: hovering) {
            VStack(alignment: .leading, spacing: 8) {
                if let expanded, feed != nil {
                    Button { expanded.wrappedValue.toggle() } label: {
                        summary.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        hovering = inside
                        pointingHand(inside)
                    }
                    .help("Scheduled work")
                } else {
                    summary
                }
                if open, let feed {
                    Divider()
                    FactoryDetails(feed: feed, now: now)
                }
            }
        }
    }

    /// Two columns, as the two tiles were: the factory and its state on the left, the quota gauges on the right.
    private var summary: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    FactoryIcon(state: state)
                    Text(state.isNoData ? "No data" : "Factory").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(state.color)
                    if !state.isNoData, let v = factoryVersionText(feed?.factory) {
                        Text(v.text).font(.system(size: 11)).foregroundStyle(v.behind ? Color.orange : Color.secondary)
                            .lineLimit(1)
                            .help(agentsCliText(feed?.agentsCli) ?? "")
                    }
                    if scheduledNeedsAttention(feed?.scheduled) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(.orange)
                            .help("A scheduled job failed or is not running")
                    }
                }
                Text(summaryText(state: state, feed: feed)).font(.system(size: 11)).foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !state.isNoData {
                Group {
                    if let feed, !quotaGroups(feed).isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(quotaGroups(feed)) { group in
                                AgentLabel(title: group.title, agent: group.agent, font: .system(size: 10, weight: .semibold))
                                ForEach(group.gauges) { g in
                                    Gauge(label: g.short, value: g.pct, resets: g.resetsAt, now: now, blocked: g.blocked,
                                          agent: g.agent)
                                }
                            }
                        }
                    } else {
                        Text("Quota unknown").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let expanded, feed != nil {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expanded.wrappedValue ? 90 : 0))
                    .animation(chevronTurn, value: expanded.wrappedValue)
                    .frame(maxHeight: .infinity)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A quota bar in its agent's color, red from 80 %, where the factory stops taking new work. With `resets`, the time left to it under
/// the bar and the reset time in the tooltip.
struct Gauge: View {
    let label: String
    let value: Double
    var resets: Date? = nil
    var now = Date()
    /// The agent says no usage is allowed: a red bar and "usage blocked" under it.
    var blocked = false
    /// Whose window: the bar takes the agent's color until it turns red.
    var agent = "claude"

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            bar
            if blocked {
                Text("usage blocked").font(.system(size: 9)).foregroundStyle(.red).padding(.leading, labelWidth + 6)
            } else if let resets, let left = untilText(resets, now: now) {
                Text("resets in \(left)").font(.system(size: 9)).foregroundStyle(.secondary).padding(.leading, labelWidth + 6)
                    .help("Resets \(Calendar.current.isDate(resets, inSameDayAs: now) ? clock(resets) : dayAndTime(resets, now: now))")
            }
        }
    }

    /// Wide enough for "Codex" when another agent's bar sits under Claude's "5h".
    private var labelWidth: CGFloat { label.count > 3 ? 34 : 16 }

    private var bar: some View {
        HStack(spacing: 6) {
            Text(label).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                .frame(width: labelWidth, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.1))
                    Capsule().fill(quotaTint(agent: agent, pct: value, blocked: blocked))
                        .frame(width: g.size.width * min(max(value, 0), 100) / 100)
                }
            }
            .frame(height: 5)
            Text("\(Int(value.rounded()))%").font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 30, alignment: .trailing)
        }
    }
}

/// Only the chevrons turn: the drop-down's window does not follow an animated height, so folding and unfolding
/// change it in one step rather than shaking the tiles while it catches up.
let chevronTurn = Animation.easeInOut(duration: 0.15)

/// The project tiles shared by the drop-down and the widget: working and waiting first, then idle.
/// `linkRows`: tiles are `Link`s that open the drop-down at the project (the widget); otherwise an accordion: a
/// click opens the project's details under its row and closes the one open before.
/// `limit`: the widget shows as many as fit and a "+N more" line.
struct StatusList: View {
    let feed: Feed
    let now: Date
    let linkRows: Bool
    var compact = false
    var limit: Int? = nil
    /// The unfolded project, kept by the app so the widget can open the drop-down at one.
    var expanded: Binding<String?> = .constant(nil)

    var body: some View {
        let ordered = orderedProjects(feed)
        let shown = limit.map { Array(ordered.prefix($0)) } ?? ordered
        VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            if ordered.isEmpty {
                Tile { Text("No projects in the feed").font(.system(size: 12)).foregroundStyle(.secondary) }
            }
            ForEach(shown) { tile($0) }
            if shown.count < ordered.count {
                Text("+\(ordered.count - shown.count) more").font(.system(size: 11)).foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }
        }
    }

    @ViewBuilder
    private func tile(_ p: ProjectStatus) -> some View {
        if linkRows {
            Link(destination: projectLink(p.name)) { ProjectTile(project: p, quota: feed.quota, now: now, compact: compact) }
        } else {
            AccordionTile(project: p, quota: feed.quota, now: now, agents: agentFacts(p, now: now), roles: roleFacts(p, feed: feed),
                          expanded: Binding(
                get: { expanded.wrappedValue == p.id },
                set: { open in expanded.wrappedValue = open ? p.id : nil }))
        }
    }
}

/// A project in the drop-down: the row with a chevron; a click unfolds the details below it.
struct AccordionTile: View {
    let project: ProjectStatus
    let quota: Quota?
    let now: Date
    let agents: [AgentFact]
    let roles: [AgentFact]
    @Binding var expanded: Bool
    /// A row of a grouped card (the drop-down's sections, as on the phone) rather than a tile of its own.
    var grouped = false
    @State private var hovering = false

    var body: some View {
        if grouped {
            content.padding(.horizontal, 10).padding(.vertical, 8)
                .background(hovering ? Color.primary.opacity(0.05) : Color.clear)
        } else {
            Tile(active: project.working, highlighted: hovering) { content }
        }
    }

    private var content: some View {
            VStack(alignment: .leading, spacing: 8) {
                Button { expanded.toggle() } label: {
                    ProjectRow(project: project, quota: quota, now: now, compact: false, chevron: expanded)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    hovering = inside
                    pointingHand(inside)
                }
                if expanded {
                    Divider()
                    ProjectDetails(project: project, now: now, agents: agents, roles: roles)
                }
            }
    }
}

/// The widget's tile: the row alone.
struct ProjectTile: View {
    let project: ProjectStatus
    let quota: Quota?
    let now: Date
    var compact = false

    var body: some View {
        Tile(active: project.working, padding: compact ? 7 : 10) {
            ProjectRow(project: project, quota: quota, now: now, compact: compact, chevron: nil)
        }
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Badge, name, status line, module icons; `chevron` (nil: none) points down while the details are open.
struct ProjectRow: View {
    let project: ProjectStatus
    let quota: Quota?
    let now: Date
    let compact: Bool
    let chevron: Bool?

    var body: some View {
        let status = rowStatus(project, quota: quota)
        HStack(spacing: compact ? 8 : 10) {
            StatusBadge(status: status, size: compact ? 24 : 30)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(project.name).font(.system(size: compact ? 12 : 13, weight: .semibold)).lineLimit(1)
                    if let template = templateText(project.template) {
                        Text(template).font(.system(size: 11)).foregroundStyle(.orange).lineLimit(1).fixedSize()
                    }
                }
                Text(statusText(status, now: now)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(compact ? 1 : 2)
                // Under the status, not beside the name: in 320 points two tags leave the name a few letters.
                if !agentTags(project).isEmpty {
                    HStack(spacing: 4) { AgentTags(project: project, font: .system(size: 10, weight: .medium)) }
                        .padding(.top, 1)
                }
                if !compact, let error = project.error {
                    Text(error).font(.system(size: 11)).foregroundStyle(.orange).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            ModuleIcons(project: project)
            if let open = chevron {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(open ? 90 : 0))
                    .animation(chevronTurn, value: open)
            }
        }
    }
}

/// The second layer: the session, each stand, On-call, watchdog and queue — whatever the project has.
private struct ProjectDetails: View {
    let project: ProjectStatus
    let now: Date
    let agents: [AgentFact]
    let roles: [AgentFact]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(agents) { AgentDetailRow(fact: $0) }
            if !roles.isEmpty { RolesRow(roles: roles) }
            ForEach(project.stands ?? []) { stand in
                DetailRow(symbol: "display", title: stand.name, value: standText(stand),
                          tint: stand.running ? .green : nil,
                          url: stand.running ? stand.link : nil)
            }
            if project.oncall.installed {
                DetailRow(symbol: "person.bubble", title: "On-call", value: oncallText(project.oncall, now: now),
                          tint: project.oncall.running ? .green : nil,
                          url: project.oncall.link.map { openTarget($0) })
            }
            if project.watchdog.installed {
                DetailRow(symbol: "checkmark.shield.fill", title: "Watchdog", value: project.watchdog.isRunning ? "on" : "off",
                          tint: project.watchdog.isRunning ? .green : nil)
                if let channel = channelText(project.watchdog, now: now) {
                    DetailRow(symbol: "arrow.right.circle", title: "Channel to On-call", value: channel,
                              tint: project.watchdog.channel == true ? .green : .orange)
                }
                ForEach(monitorOwnProblems(project.watchdog)) { problem in
                    DetailRow(symbol: "exclamationmark.circle", title: problem.title, value: problem.text, tint: .orange)
                }
            }
            if let level = project.level {
                DetailRow(symbol: "stairs", title: "Level", value: levelText(level))
                if let modules = modulesText(level) {
                    ModulesRow(summary: modules, modules: level.modules)
                }
            }
            ForEach(project.scheduled ?? []) { jobRow($0, now: now) }
            DetailRow(symbol: "tray.full", title: "Queue",
                      value: project.queueReady > 0 ? "\(project.queueReady) ready" : "empty")
        }
    }
}

/// The Modules line folds once more: a click lists every canon module and whether the project has it.
struct ModulesRow: View {
    let summary: String
    let modules: [Level.Module]
    @State var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { open.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.stack.3d.up").foregroundStyle(.secondary).frame(width: 16)
                    Text("Modules").foregroundStyle(.primary)
                    Text(summary).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .animation(chevronTurn, value: open)
                }
                .font(.system(size: 11))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                ForEach(modules, id: \.name) { m in
                    HStack(spacing: 6) {
                        Image(systemName: m.installed ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(m.installed ? Color.green : Color.secondary.opacity(0.6)).frame(width: 16)
                        Text(m.name).foregroundStyle(m.installed ? .primary : .secondary)
                        Spacer(minLength: 4)
                        Text(m.installed ? "installed" : "not installed").foregroundStyle(.secondary)
                    }
                    .font(.system(size: 11))
                    .padding(.leading, 22)
                }
            }
        }
    }
}

/// The factory's second layer: its scheduled work, the server's timers and the account's cloud routines.
struct FactoryDetails: View {
    let feed: Feed
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if feed.scheduled?.server == nil && feed.scheduled?.cloud == nil {
                Text("Scheduled jobs unknown").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            ForEach(feed.scheduled?.server ?? []) { jobRow($0, now: now) }
            ForEach(feed.scheduled?.cloud?.routines ?? []) { r in
                DetailRow(symbol: "cloud", title: r.name, value: routineText(r, now: now),
                          tint: r.enabled && r.result == "failed" ? .red : nil,
                          url: r.link.map { openTarget($0) })
                    .opacity(r.enabled ? 1 : 0.5)
            }
        }
    }
}

/// A server timer: green check after a good run, red on failure, orange when it is not installed or off.
private func jobRow(_ job: Job, now: Date) -> DetailRow {
    DetailRow(symbol: jobSymbol(job), title: jobLabel(job), value: jobText(job, now: now), tint: jobTint(job))
}

/// An Agents line: a session opens (Claude in Claude, a Codex thread in the ChatGPT app); without an app for the
/// Codex thread a click copies `codex resume <id>` to run on the server.
#if os(macOS)
/// Whether an installed app opens the link (`codex://`: the ChatGPT app).
private func appOpens(_ url: URL) -> Bool { NSWorkspace.shared.urlForApplication(toOpen: url) != nil }
#else
private func appOpens(_ url: URL) -> Bool { false }
#endif

private struct AgentDetailRow: View {
    let fact: AgentFact
    var indent: CGFloat = 0
    @State private var copied = false

    var body: some View {
        Group {
            switch fact.action?.target(opens: appOpens) {
            case let .open(url):
                DetailRow(symbol: fact.symbol, title: fact.title, value: fact.value, tint: fact.tone.color, url: url,
                          subagents: fact.subagents)
            case let .copy(command):
                Button {
                    copyToPasteboard(command)
                    copied = true
                    Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        FactIcon(symbol: fact.symbol, tint: fact.tone.color, size: 12).frame(width: 16)
                        Text(fact.title).foregroundStyle(.primary)
                        Text(copied ? "copied — run on the server" : fact.value).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: copied ? "checkmark" : "doc.on.doc").foregroundStyle(Color.accentColor)
                    }
                    .font(.system(size: 11))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover(perform: pointingHand)
                .help("Copy \(command)")
            case nil:
                DetailRow(symbol: fact.symbol, title: fact.title, value: fact.value, tint: fact.tone.color,
                          subagents: fact.subagents)
            }
        }
        .padding(.leading, indent)
    }
}

/// The Roles line folds like Modules: a click lists each broker role, free or the session that holds it.
private struct RolesRow: View {
    let roles: [AgentFact]
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { open.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "person.2").foregroundStyle(.secondary).frame(width: 16)
                    Text("Roles").foregroundStyle(.primary)
                    Text("\(roles.count) · \(roles.filter { $0.tone == .active }.count) held").foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .animation(chevronTurn, value: open)
                }
                .font(.system(size: 11))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                ForEach(roles) { AgentDetailRow(fact: $0, indent: 22) }
            }
        }
    }
}

/// One detail line; with `url` it is a link and shows an arrow.
private struct DetailRow: View {
    let symbol: String
    let title: String
    let value: String
    var tint: Color? = nil
    var url: URL? = nil
    var subagents = 0
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let url {
            Button { openURL(url) } label: { line(linked: true) }
                .buttonStyle(.plain)
                .onHover(perform: pointingHand)
                .help(url.absoluteString)
        } else {
            line(linked: false)
        }
    }

    private func line(linked: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            FactIcon(symbol: symbol, tint: tint ?? Color.secondary, size: 12).frame(width: 16)
            Text(title).foregroundStyle(.primary)
            Text(value).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            SubagentsBadge(count: subagents, font: .system(size: 11, weight: .semibold))
            Spacer(minLength: 4)
            if linked { Image(systemName: "arrow.up.right").foregroundStyle(Color.accentColor) }
        }
        .font(.system(size: 11))
        .contentShape(Rectangle())
    }
}

/// Why there is no data and when the last good feed was.
struct NoDataView: View {
    let reason: String
    let lastGood: Date?

    var body: some View {
        Tile {
            VStack(alignment: .leading, spacing: 3) {
                Text(reason).font(.system(size: 12))
                Text(lastGood.map { "Last update \(clock($0))" } ?? "No update yet")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }
}
