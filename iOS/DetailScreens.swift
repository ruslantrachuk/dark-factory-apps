import SwiftUI

/// One project: what it is doing, its session, stands, services, level and timers. Reads the live feed, so it
/// changes while open.
struct ProjectScreen: View {
    @ObservedObject var model: FeedModel
    let name: String

    var body: some View {
        Group {
            if let project = model.feed?.projects.first(where: { $0.name == name }) {
                content(project)
            } else {
                ContentUnavailableView(name, systemImage: "questionmark.folder",
                                       description: Text(model.feed == nil ? "Waiting for the feed." : "Not in the feed."))
            }
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func content(_ p: ProjectStatus) -> some View {
        let status = rowStatus(p, quota: model.feed?.quota)
        let now = model.checkedAt
        return List {
            Section {
                VStack(spacing: 10) {
                    StatusBadge(status: status, size: 64)
                    Text(p.name).font(.title2.weight(.bold))
                    Text(statusText(status, now: now)).font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    if let template = templateText(p.template) {
                        Text(template).font(.caption.weight(.medium)).foregroundStyle(.orange)
                    }
                    HStack(spacing: 6) { AgentTags(project: p, font: .caption.weight(.medium)) }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }
            if let error = p.error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            let agents = agentFacts(p, now: now)
            let roles = model.feed.map { roleFacts(p, feed: $0) } ?? []
            if !agents.isEmpty || !roles.isEmpty {
                Section("Agents") {
                    ForEach(agents) { AgentFactRow(fact: $0) }
                    if !roles.isEmpty { RolesRows(roles: roles) }
                }
            }
            if let stands = p.stands, !stands.isEmpty {
                Section("Stands") {
                    ForEach(stands) { s in
                        FactRow(symbol: s.running ? "display" : "display.trianglebadge.exclamationmark",
                                title: s.name, value: standText(s),
                                tint: s.running ? .green : .secondary,
                                url: s.running ? s.link : nil)
                    }
                }
            }
            Section("Services") {
                if p.oncall.installed {
                    FactRow(symbol: "person.bubble.fill", title: "On-call", value: oncallText(p.oncall, now: now),
                            tint: p.oncall.running ? .green : .secondary,
                            url: p.oncall.link.map { openTarget($0) })
                }
                if p.watchdog.installed {
                    FactRow(symbol: "checkmark.shield.fill", title: "Watchdog", value: p.watchdog.isRunning ? "on" : "off",
                            tint: p.watchdog.isRunning ? .green : .orange)
                    if let channel = channelText(p.watchdog, now: now) {
                        FactRow(symbol: "arrow.right.circle.fill", title: "Channel to On-call", value: channel,
                                tint: p.watchdog.channel == true ? .green : .orange)
                    }
                    ForEach(monitorOwnProblems(p.watchdog)) { problem in
                        FactRow(symbol: "exclamationmark.circle.fill", title: problem.title, value: problem.text, tint: .orange)
                    }
                }
                FactRow(symbol: "tray.full.fill", title: "Queue",
                        value: p.queueReady > 0 ? "\(p.queueReady) ready" : "empty",
                        tint: p.queueReady > 0 ? .accentColor : .secondary)
            }
            if let level = p.level {
                Section("Level") {
                    FactRow(symbol: "stairs", title: "Level \(level.level)", value: level.name, tint: .accentColor)
                    if let fence = level.fence {
                        FactRow(symbol: "square.dashed", title: "Fence", value: fence)
                    }
                    if let next = level.next {
                        FactRow(symbol: "arrow.up.forward", title: "Next", value: next)
                    }
                    if let summary = modulesText(level) {
                        ModulesRows(summary: summary, modules: level.modules)
                    }
                }
            }
            if let jobs = p.scheduled, !jobs.isEmpty {
                Section("Timers") { ForEach(jobs) { JobFactRow(job: $0, now: now) } }
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, 0, for: .scrollContent)
        .refreshable { model.refreshNow() }
    }
}

/// "Roles 3 · 1 held"; a tap lists each broker role under it, free or the session that holds it.
private struct RolesRows: View {
    let roles: [AgentFact]
    @State private var open = false

    var body: some View {
        Button { withAnimation(.snappy) { open.toggle() } } label: {
            HStack(spacing: 0) {
                FactRow(symbol: "person.2.fill", title: "Roles",
                        value: "\(roles.count) · \(roles.filter { $0.tone == .active }.count) held")
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(open ? 90 : 0)).padding(.leading, 8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        if open {
            ForEach(roles) { AgentFactRow(fact: $0) }
        }
    }
}

/// "Modules 2 of 5 installed"; a tap anywhere on the row lists each canon module under it.
private struct ModulesRows: View {
    let summary: String
    let modules: [Level.Module]
    @State private var open = false

    var body: some View {
        Button { withAnimation(.snappy) { open.toggle() } } label: {
            HStack(spacing: 0) {
                FactRow(symbol: "square.stack.3d.up.fill", title: "Modules", value: summary)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(open ? 90 : 0)).padding(.leading, 8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        if open {
            ForEach(modules, id: \.name) { m in
                FactRow(symbol: m.installed ? "checkmark.circle.fill" : "circle", title: m.name,
                        value: m.installed ? "installed" : nil, tint: m.installed ? .green : .secondary)
            }
        }
    }
}

/// The factory's own scheduled work: the server's timers and the account's cloud routines.
struct ScheduleScreen: View {
    @ObservedObject var model: FeedModel

    var body: some View {
        let scheduled = model.feed?.scheduled
        let now = model.checkedAt
        List {
            if let v = factoryVersionText(model.feed?.factory) {
                Section {
                    FactRow(symbol: "shippingbox.fill", title: "Factory release", value: v.text,
                            tint: v.behind ? .orange : .accentColor)
                } footer: {
                    if v.behind { Text("A newer canon release is out.") }
                }
            }
            if let cli = model.feed?.agentsCli, agentsCliText(cli) != nil {
                Section("Agents") {
                    if let v = cli.claude?.version {
                        FactRow(symbol: "sparkle", title: "Claude Code", value: v, tint: .accentColor)
                    }
                    if let codex = cli.codex {
                        let problem = codexProblem(cli)
                        FactRow(symbol: "terminal.fill", title: "Codex",
                                value: [codex.version, problem].compactMap { $0 }.joined(separator: " · "),
                                tint: problem == nil ? .teal : .orange)
                    }
                }
            }
            Section("Server") {
                if let server = scheduled?.server {
                    ForEach(server) { JobFactRow(job: $0, now: now) }
                } else {
                    Text("Unknown on this server").foregroundStyle(.secondary)
                }
            }
            Section {
                if let cloud = scheduled?.cloud {
                    ForEach(cloud.routines) { r in
                        FactRow(symbol: "cloud.fill", title: r.name, value: routineText(r, now: now),
                                tint: !r.enabled ? .secondary : r.result == "failed" ? .red : .accentColor,
                                url: r.link.map { openTarget($0) })
                            .opacity(r.enabled ? 1 : 0.5)
                    }
                } else {
                    Text("Not checked yet").foregroundStyle(.secondary)
                }
            } header: {
                Text("Cloud routines")
            } footer: {
                if let at = scheduled?.cloud?.checkedAt { Text("Checked \(dayAndTime(at, now: now))") }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Scheduled work")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { model.refreshNow() }
    }
}

/// A server timer: green after a good run, red on failure, orange when it is not installed or off.
struct JobFactRow: View {
    let job: Job
    let now: Date

    var body: some View {
        FactRow(symbol: jobSymbol(job), title: jobLabel(job), value: jobText(job, now: now),
                tint: jobTint(job) ?? .secondary)
    }
}

/// Where the feed is served and its token, in a native form.
struct SettingsScreen: View {
    @State var url: String
    @State var token: String
    let save: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("http://100.x.y.z:8765/status.json", text: $url)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                } header: {
                    Text("Feed URL")
                } footer: {
                    Text("The address fleet.py serve listens on (FLEET_FEED_ADDR) over Tailscale, or its Funnel address.")
                }
                Section {
                    SecureField("Empty when the server has no token", text: $token)
                } header: {
                    Text("Token")
                } footer: {
                    Text("FLEET_FEED_TOKEN from the server's fleet.env. Kept in the Keychain.")
                }
                Section {
                    Label("Widgets keep their own URL and token: long-press a widget → Edit Widget.",
                          systemImage: "square.grid.2x2")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save(url.trimmingCharacters(in: .whitespaces), token.trimmingCharacters(in: .whitespacesAndNewlines))
                        dismiss()
                    }
                    .disabled(validFeedURL(url) == nil)
                }
            }
        }
    }
}
