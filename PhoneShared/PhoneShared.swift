import SwiftUI

// What the phone app and the phone widgets both show: the state's words, the quota ring and the list of things that
// need a look.

/// Before the first message there is no state to name yet, only the connection.
func heroTitle(state: IconState, feed: Feed?) -> String {
    if feed == nil, !state.isNoData { return "Connecting…" }
    return state.title
}

/// What the big line does not say: projects and sessions while working, the queue while waiting, the last work
/// while idle, the reason without data.
func heroSubtitle(state: IconState, feed: Feed?, now: Date) -> String {
    guard let feed else { return state.isNoData ? summaryText(state: state, feed: nil) : "" }
    let projects = feed.projects.count
    let inFactory = "\(projects) project\(projects == 1 ? "" : "s")"
    switch state {
    case .working:
        let working = feed.projects.filter(\.working).count
        let sessions = feed.projects.compactMap(\.busySessions).reduce(0, +)
        return ["\(working) of \(inFactory) building",
                sessions > 0 ? "\(sessions) session\(sessions == 1 ? "" : "s")" : nil].compactMap { $0 }
            .joined(separator: " · ")
    case .waitingQuota:
        let queued = feed.projects.filter(\.waitingQuota).reduce(0) { $0 + $1.queueReady }
        let resets = feed.quota?.resets?.fiveHour.flatMap { untilText($0, now: now) }
        return ["\(queued) task\(queued == 1 ? "" : "s") queued", resets.map { "quota back in \($0)" }]
            .compactMap { $0 }.joined(separator: " · ")
    case .idle:
        let last = feed.projects.compactMap(\.lastWorkedAt).max()
        return [inFactory, last.map { "last work \(dayAndTime($0, now: now))" }].compactMap { $0 }
            .joined(separator: " · ")
    case .noData:
        return summaryText(state: state, feed: feed)
    }
}

/// Beside the agent count while working: the numbers to read at a glance, each with its words — ("1/4", "projects working"),
/// ("1", "session").
func heroFacts(feed: Feed?) -> [(value: String, label: String)] {
    guard let feed else { return [] }
    let working = feed.projects.filter(\.working).count
    let sessions = feed.projects.compactMap(\.busySessions).reduce(0, +)
    var out = [(value: "\(working) of \(feed.projects.count)", label: feed.projects.count == 1 ? "project" : "projects")]
    if sessions > 0 { out.append((value: "\(sessions)", label: sessions == 1 ? "session" : "sessions")) }
    return out
}

/// Something a person should look at; `project` nil means the factory's scheduled work.
struct Issue: Identifiable {
    let id: String
    let title: String
    let detail: String
    let symbol: String
    let tint: Color
    let project: String?
}

/// What a person should look at, newest kind first: broken projects, stopped services, failed timers.
func factoryIssues(_ feed: Feed) -> [Issue] {
    var out: [Issue] = []
    for p in feed.projects {
        if let error = p.error {
            out.append(Issue(id: "\(p.name)-error", title: p.name, detail: error, symbol: "exclamationmark.triangle.fill",
                             tint: .orange, project: p.name))
        }
        if let issue = monitorIssue(p) {
            out.append(Issue(id: "\(p.name)-watchdog", title: p.name, detail: issue,
                             symbol: "shield.slash.fill", tint: .orange, project: p.name))
        }
        if p.oncall.installed && !p.oncall.running {
            out.append(Issue(id: "\(p.name)-oncall", title: p.name, detail: "On-call is not running",
                             symbol: "person.bubble.fill", tint: .orange, project: p.name))
        }
    }
    if let problem = codexProblem(feed.agentsCli) {
        out.append(Issue(id: "codex-cli", title: "Codex", detail: "Codex on the server: \(problem)",
                         symbol: "terminal.fill", tint: .orange, project: nil))
    }
    let names = failingJobs(feed.scheduled).map(jobLabel) + failingRoutines(feed.scheduled).map(\.name)
    if !names.isEmpty {
        out.append(Issue(id: "scheduled", title: "Scheduled work",
                         detail: "\(ListFormatter.localizedString(byJoining: names)) \(names.count == 1 ? "needs" : "need") a look",
                         symbol: "calendar.badge.exclamationmark", tint: .red, project: nil))
    }
    return out
}

/// A quota window as a ring with the percent inside, its name and the time to reset beside it; in its agent's
/// color, red from 80 %, where the factory stops taking new work.
struct QuotaRing: View {
    let label: String
    let value: Double
    let resets: Date?
    let now: Date
    var size: CGFloat = 46
    /// The agent says no usage is allowed: red, whatever the percent.
    var blocked = false
    /// Whose window: the ring takes the agent's color until it turns red.
    var agent = "claude"
    /// The agent's logo before the label, where no group header names the agent (the widgets).
    var showsAgent = false

    var body: some View {
        let tint = quotaTint(agent: agent, pct: value, blocked: blocked)
        HStack(spacing: size * 0.26) {
            ZStack {
                Circle().stroke(tint.opacity(0.15), lineWidth: size * 0.13)
                Circle().trim(from: 0, to: min(max(value, 0), 100) / 100)
                    .stroke(tint, style: StrokeStyle(lineWidth: size * 0.13, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int(value.rounded()))").font(.system(size: size * 0.33, weight: .bold, design: .rounded).monospacedDigit())
            }
            .frame(width: size, height: size)
            .animation(.snappy, value: value)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if showsAgent { AgentIcon(agent: agent, size: 13) }
                    Text(label)
                }
                .font(.subheadline.weight(.semibold))
                Text(resetText).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label) quota \(Int(value.rounded())) percent, \(resetText)")
    }

    private var resetText: String {
        if blocked { return "usage blocked" }
        guard let resets, let left = untilText(resets, now: now) else { return "\(Int(value.rounded()))% used" }
        return "\(left) left"
    }
}

/// "3 agents", "Waiting for quota", "Idle since 21:50": the status without the counts that do not fit.
func shortStatus(_ status: RowStatus) -> String {
    switch status {
    case let .building(_, agents): agents > 0 ? "\(agents) agent\(agents == 1 ? "" : "s")" : "Building"
    case .waitingQuota: "Waiting for quota"
    case let .lastWorked(when?): "Idle since \(clock(when))"
    case .lastWorked(nil): "Not worked yet"
    }
}
