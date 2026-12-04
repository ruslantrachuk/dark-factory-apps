import Foundation

/// A feed older than this is "no data": the server stopped writing it.
let staleAfter: TimeInterval = 2700

enum IconState: Equatable {
    case working(agents: Int)
    case waitingQuota
    case idle
    case noData(reason: String, lastGood: Date?)
}

enum FeedError: Error, Equatable, LocalizedError {
    case notConfigured
    case notWrittenYet
    case http(Int)
    /// 401: the server wants a token (FLEET_FEED_TOKEN) and got none, or a wrong one.
    case unauthorized(hadToken: Bool)
    /// A token for a plain-http address outside the user's own networks: never sent (`tokenTravelsSafely`).
    case insecureToken
    case undecodable
    case unreachable(String)

    /// The server or the app itself refuses: retrying soon will not help.
    var isRefusal: Bool {
        switch self {
        case .unauthorized, .insecureToken: true
        default: false
        }
    }

    var errorDescription: String? {
        switch self {
        case .notConfigured: "feed URL not set"
        case .notWrittenYet: "feed not written yet"
        case let .http(code): "server answered \(code)"
        case .unauthorized(true): "Feed token rejected"
        case .unauthorized(false): "Feed token missing"
        case .insecureToken: "Feed token needs https"
        case .undecodable: "feed unreadable"
        case let .unreachable(why): "server unreachable: \(why)"
        }
    }
}

/// No connection for this long is "no data".
let lostAfter: TimeInterval = 10

/// The widget's one-shot fetch. `lastGood` is when the last fresh feed was generated; a stale feed reports its own
/// time instead.
func iconState(feed: Result<Feed, Error>, now: Date, lastGood: Date?) -> IconState {
    switch feed {
    case let .failure(error):
        return .noData(reason: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription,
                       lastGood: lastGood)
    case let .success(feed):
        return feedState(feed, now: now)
    }
}

/// The menu bar on its `/events` connection: the last feed received, whether one ever arrived, and since when the
/// connection is down (nil while connected). Before ten seconds without a connection the last state stands.
func liveState(feed: Feed?, everReceived: Bool, lostAt: Date?, now: Date) -> IconState {
    if let lostAt, now.timeIntervalSince(lostAt) >= lostAfter {
        return .noData(reason: everReceived ? "Connection lost" : "Server unreachable", lastGood: feed?.heavyAt)
    }
    guard let feed else { return .idle }  // connecting: the drop-down says so, the icon stays neutral
    return feedState(feed, now: now)
}

/// When `liveState` can change without a message: ten seconds after the connection dropped, or when the heavy facts
/// turn 45 minutes old. Nil when neither is ahead.
func stateDeadline(feed: Feed?, lostAt: Date?, now: Date) -> Date? {
    let candidates = [lostAt?.addingTimeInterval(lostAfter), feed.map { $0.heavyAt.addingTimeInterval(staleAfter) }]
    return candidates.compactMap { $0 }.filter { $0 > now }.min()
}

private func feedState(_ feed: Feed, now: Date) -> IconState {
    // A time ahead of the Mac's clock counts as fresh.
    if now.timeIntervalSince(feed.heavyAt) > staleAfter {
        return .noData(reason: "Status not updated since \(clock(feed.heavyAt))", lastGood: feed.heavyAt)
    }
    guard feed.projects.contains(where: \.working) else {
        return feed.projects.contains(where: \.waitingQuota) ? .waitingQuota : .idle
    }
    return .working(agents: feed.projects.reduce(0) { $0 + $1.agents })
}

/// The icon blinks once when work starts — not on launch, not while it keeps running.
func shouldBlink(from before: IconState, to after: IconState) -> Bool {
    guard case .working = after else { return false }
    switch before {
    case .working: return false
    case .noData(_, nil): return false  // the first fetch after launch
    default: return true
    }
}

enum RowStatus: Equatable {
    case building(sessions: Int?, agents: Int)
    case waitingQuota(until: Date?, queued: Int)
    case lastWorked(Date?)
}

func rowStatus(_ p: ProjectStatus, quota: Quota?) -> RowStatus {
    if p.working { return .building(sessions: p.busySessions, agents: p.agents) }
    if p.waitingQuota { return .waitingQuota(until: quota?.resetsAt, queued: p.queueReady) }
    return .lastWorked(p.lastWorkedAt)
}

/// The "Working now" section: doing something, or held back only by quota.
func isWorkingNow(_ p: ProjectStatus) -> Bool { p.working || p.waitingQuota }

/// The order every list shows: working and waiting first, then the idle ones, most recently active first.
func orderedProjects(_ feed: Feed) -> [ProjectStatus] {
    let idle = feed.projects.filter { !isWorkingNow($0) }
        .sorted { ($0.lastWorkedAt ?? .distantPast) > ($1.lastWorkedAt ?? .distantPast) }
    return feed.projects.filter(isWorkingNow) + idle
}

/// The status line in two parts: the sketch shows the second one muted ("Waiting for quota until 20:40 · 5 queued").
func statusParts(_ status: RowStatus, now: Date, calendar: Calendar = .current) -> (String, String?) {
    switch status {
    case let .building(sessions, agents): ((["Building"] + counts(sessions: sessions, agents: agents)).joined(separator: " · "), nil)
    case let .waitingQuota(until?, queued): ("Waiting for quota until \(clock(until, calendar: calendar))", "\(queued) queued")
    case let .waitingQuota(nil, queued): ("Waiting for quota", "\(queued) queued")
    case let .lastWorked(when?): ("Last worked \(dayAndTime(when, now: now, calendar: calendar))", nil)
    case .lastWorked(nil): ("Not worked yet", nil)
    }
}

func statusText(_ status: RowStatus, now: Date, calendar: Calendar = .current) -> String {
    let (main, tail) = statusParts(status, now: now, calendar: calendar)
    return tail.map { "\(main) · \($0)" } ?? main
}

/// The summary tile's second line: "2 working · 2 sessions · 3 agents", "Waiting for quota", "Idle", or the no-data
/// reason.
func summaryText(state: IconState, feed: Feed?) -> String {
    if case let .noData(reason, _) = state { return reason }
    guard let feed else { return "" }
    let working = feed.projects.filter(\.working).count
    let agents = feed.projects.reduce(0) { $0 + $1.agents }
    let known = feed.projects.compactMap(\.busySessions)
    let sessions = known.isEmpty ? nil : known.reduce(0, +)
    if working > 0 { return (["\(working) working"] + counts(sessions: sessions, agents: agents)).joined(separator: " · ") }
    return feed.projects.contains(where: \.waitingQuota) ? "Waiting for quota" : "Idle"
}

/// "1 session", "3 agents": each only when above zero; sub-agents are rare, so a zero is noise.
func counts(sessions: Int?, agents: Int) -> [String] {
    var parts: [String] = []
    if let sessions, sessions > 0 { parts.append("\(sessions) session\(sessions == 1 ? "" : "s")") }
    if agents > 0 { parts.append("\(agents) agent\(agents == 1 ? "" : "s")") }
    return parts
}

/// How a stand's checkout relates to origin/main: "on main", "3 behind main", "feat/x · +2 to main · 1 behind".
/// Nil when the server does not know the checkout.
func standFreshness(_ s: Stand) -> String? {
    guard let ref = s.ref else { return nil }
    let behind = s.behind ?? 0, ahead = s.ahead ?? 0
    if ref == "main" && ahead == 0 { return behind > 0 ? "\(behind) behind main" : "on main" }
    var parts = [ref]
    if ahead > 0 { parts.append("+\(ahead) to main") }
    if behind > 0 { parts.append("\(behind) behind") }
    return parts.joined(separator: " · ")
}

/// "2h 10m", "45m", "3d 4h" until `date`; nil once it is past.
func untilText(_ date: Date, now: Date) -> String? {
    let minutes = Int(date.timeIntervalSince(now) / 60)
    guard minutes > 0 else { return nil }
    if minutes < 60 { return "\(minutes)m" }
    if minutes < 24 * 60 { return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m" }
    let hours = minutes / 60
    return hours % 24 == 0 ? "\(hours / 24)d" : "\(hours / 24)d \(hours % 24)h"
}

/// Next to "Factory": "v14", or "v14 → v15" with `behind` when the canon has a newer release; nil without a version.
func factoryVersionText(_ f: FactoryVersion?) -> (text: String, behind: Bool)? {
    guard let version = f?.version else { return nil }
    guard let latest = f?.latest, latest != version else { return (version, false) }
    return ("\(version) → \(latest)", true)
}

/// Next to a project's name: "template v13" only when the template is behind; nil when current or unknown.
func templateText(_ t: TemplateVersion?) -> String? {
    guard t?.current == false, let version = t?.version else { return nil }
    return "template \(version)"
}

/// "3 · client modules · fence standard".
func levelText(_ l: Level) -> String {
    (["\(l.level) · \(l.name)"] + [l.fence.map { "fence \($0)" }].compactMap { $0 }).joined(separator: " · ")
}

/// The folded Modules line: "4 of 5 installed"; nil when the server lists none.
func modulesText(_ l: Level) -> String? {
    l.modules.isEmpty ? nil : "\(l.modules.filter(\.installed).count) of \(l.modules.count) installed"
}

/// The server jobs that need a look: failed, not installed or off.
func failingJobs(_ s: Scheduled?) -> [Job] {
    (s?.server ?? []).filter { $0.result == "failed" || $0.notRunning }
}

/// The routines that need a look: enabled and failed. A routine turned off on purpose is not a problem.
func failingRoutines(_ s: Scheduled?) -> [Routine] {
    (s?.cloud?.routines ?? []).filter { $0.enabled && $0.result == "failed" }
}

/// The factory needs a look: a server job or a cloud routine does.
func scheduledNeedsAttention(_ s: Scheduled?) -> Bool {
    !failingJobs(s).isEmpty || !failingRoutines(s).isEmpty
}

/// A job's name for people; an unknown one falls back to the server's title.
func jobLabel(_ j: Job) -> String {
    let known = ["janitor": "Janitor", "watch": "Watcher", "feed": "Feed",
                 "routines": "Cloud check", "stand": "Stand", "desk-watch": "On-call guard"]
    return known[j.name] ?? j.title ?? j.name
}

/// When it runs: "every 15min" as is; a calendar one by its next run, "next 06:30" or "next 1 Nov 06:30".
func whenText(schedule: String?, nextAt: Date?, now: Date, calendar: Calendar = .current) -> String? {
    if let schedule, schedule.hasPrefix("every ") { return schedule }
    guard let next = nextAt else { return nil }
    if calendar.isDate(next, inSameDayAs: now) { return "next \(clock(next, calendar: calendar))" }
    if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(next, inSameDayAs: tomorrow) {
        return "next tomorrow \(clock(next, calendar: calendar))"
    }
    return "next \(dayAndTime(next, now: now, calendar: calendar))"
}

/// A job's line: when it runs and what is wrong, "next 06:30 · failed".
func jobText(_ j: Job, now: Date) -> String {
    [whenText(schedule: j.schedule, nextAt: j.nextAt, now: now), jobProblem(j)].compactMap { $0 }
        .joined(separator: " · ")
}

/// A job's symbol: a warning when it should run and does not, else its last result.
func jobSymbol(_ j: Job) -> String {
    if j.notRunning { return "exclamationmark.triangle.fill" }
    switch j.result {
    case "failed": return "xmark.octagon.fill"
    case "running": return "arrow.triangle.2.circlepath"
    case "ok": return "checkmark.circle.fill"
    default: return "clock"
    }
}

/// A routine's line: its next run and its result unless ok; "off" when turned off.
func routineText(_ r: Routine, now: Date) -> String {
    [whenText(schedule: nil, nextAt: r.nextAt, now: now), r.enabled ? (r.result == "ok" ? nil : r.result) : "off"]
        .compactMap { $0 }.joined(separator: " · ")
}

/// A stand's line: "running · on main", "stopped".
func standText(_ s: Stand) -> String {
    ([s.running ? "running" : "stopped"] + [standFreshness(s)].compactMap { $0 }).joined(separator: " · ")
}

/// On-call's line: "running · wrote today 14:02".
func oncallText(_ o: ProjectStatus.Oncall, now: Date) -> String {
    ([o.running ? "running" : "not running"] + [o.lastMessageAt.map { "wrote \(dayAndTime($0, now: now))" }]
        .compactMap { $0 }).joined(separator: " · ")
}

/// The prod monitor's trouble in words, nil when fine or when the project is broken anyway. A server without the
/// parts reports only `ok`: then "Watchdog is off", as before.
func monitorIssue(_ p: ProjectStatus) -> String? {
    let w = p.watchdog
    guard w.installed, !w.ok, p.error == nil else { return nil }
    if w.running != true { return "Watchdog is off" }
    if w.channel == false { return "Monitor events miss the On-call: they go straight to the group" }
    return "Monitor: \(w.problems?.first ?? "a check failed")"
}

/// The channel's line: "ok · last event to the On-call today 11:27"; nil from a server without the parts.
func channelText(_ w: ProjectStatus.Watchdog, now: Date) -> String? {
    guard let channel = w.channel else { return nil }
    let delivery = w.lastDelivery.map { d -> String in
        let place = ["channel": "to the On-call", "direct": "straight to the group", "dropped": "dropped",
                     "failed": "lost"][d.to] ?? d.to
        return (["last event \(place)"] + [d.at.map { dayAndTime($0, now: now) }].compactMap { $0 }).joined(separator: " ")
    }
    return ([channel ? "ok" : "broken"] + [delivery].compactMap { $0 }).joined(separator: " · ")
}

/// A project's own failed monitor check: "support: no poll yet" → title "Support", text "no poll yet".
struct OwnCheck: Equatable, Identifiable {
    let title: String
    let text: String
    var id: String { title + text }
}

func monitorOwnProblems(_ w: ProjectStatus.Watchdog) -> [OwnCheck] {
    (w.own ?? []).map { line in
        guard let colon = line.range(of: ": ") else { return OwnCheck(title: "Check", text: line) }
        let check = String(line[..<colon.lowerBound])
        return OwnCheck(title: check.prefix(1).uppercased() + check.dropFirst(), text: String(line[colon.upperBound...]))
    }
}

/// The job's state after its schedule: "not installed", "off", "failed", "running"; nil when all is well.
func jobProblem(_ j: Job) -> String? {
    if j.installed == false { return "not installed" }
    if j.enabled == false { return "off" }
    if j.result == "failed" { return "failed" }
    if j.result == "running" { return "running" }
    return nil
}

func quotaText(_ quota: Quota?) -> String {
    guard let q = quota else { return "quota unknown" }
    return "5h \(Int(q.fiveHour.rounded()))% · 7d \(Int(q.sevenDay.rounded()))%"
}

/// HH:MM in the device's local time.
func clock(_ date: Date, calendar: Calendar = .current) -> String {
    date.formatted(Date.VerbatimFormatStyle(
        format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
        timeZone: calendar.timeZone, calendar: calendar))
}

/// "today 14:02", "yesterday 22:10", "24 Oct 06:11".
func dayAndTime(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
    if calendar.isDate(date, inSameDayAs: now) { return "today \(clock(date, calendar: calendar))" }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
        return "yesterday \(clock(date, calendar: calendar))"
    }
    return date.formatted(Date.VerbatimFormatStyle(
        format: "\(day: .defaultDigits) \(month: .abbreviated) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
        locale: Locale(identifier: "en_US_POSIX"), timeZone: calendar.timeZone, calendar: calendar))
}

/// An http(s) URL with a host, from what the owner typed. The scheme is lowercased: the iOS widget's settings
/// field capitalizes the first letter ("Http://…").
func validFeedURL(_ text: String) -> URL? {
    guard var parts = URLComponents(string: text.trimmingCharacters(in: .whitespaces)),
          let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme), parts.host != nil
    else { return nil }
    parts.scheme = scheme
    return parts.url
}

/// "Updated HH:MM · next at HH:MM": the heavy facts, which the server rebuilds every 15 minutes.
func updatedText(_ feed: Feed) -> String {
    "Updated \(clock(feed.heavyAt)) · next at \(clock(feed.heavyAt.addingTimeInterval(900)))"
}

/// The connection line: "Live · last change HH:MM" while the stream is open, else what the app is doing about it.
func connectionText(connected: Bool, everReceived: Bool, feed: Feed?) -> String {
    if connected, let feed { return "Live · last change \(clock(feed.generatedAt))" }
    if connected { return "Live" }
    return everReceived ? "Reconnecting…" : "Connecting…"
}

extension IconState {
    /// The state in one word or phrase: the phone's hero, the watch, the Lock Screen.
    var title: String {
        switch self {
        case .working: "Working"
        case .waitingQuota: "Waiting for quota"
        case .idle: "Idle"
        case .noData: "No data"
        }
    }
}

/// One quota window as the screens draw it: Claude's windows keep their bare names ("5h", "7-day") as before the
/// second agent; another agent's carry its name ("Codex", "Codex 30-day"). `blocked`: the agent says no usage is allowed.
struct QuotaGaugeItem: Equatable, Identifiable {
    let id: String
    /// "claude", "codex", …: picks the color.
    var agent = "claude"
    let short: String
    let long: String
    let pct: Double
    let resetsAt: Date?
    let blocked: Bool
}

/// "5h" → "5-hour", "7d" → "7-day", "30d" → "30-day"; anything else as it is.
func windowName(_ label: String) -> String {
    guard let unit = label.last, let n = Int(label.dropLast()) else { return label }
    switch unit {
    case "h": return "\(n)-hour"
    case "d": return "\(n)-day"
    case "w": return "\(n)-week"
    default: return label
    }
}

/// Every agent's quota windows in the feed's order: Claude first, then Codex.
func quotaGauges(_ feed: Feed) -> [QuotaGaugeItem] {
    feed.agentQuotas.flatMap { aq in
        let windows = aq.quota.displayWindows
        let blocked = aq.quota.usageAllowed == false
        return windows.map { w in
            let bare = aq.agent == "claude"
            let short = bare ? w.label : (windows.count == 1 ? aq.title : "\(aq.title) \(w.label)")
            let long = bare ? windowName(w.label) : "\(aq.title) \(windowName(w.label))"
            return QuotaGaugeItem(id: "\(aq.agent)/\(w.id)", agent: aq.agent, short: short, long: long, pct: w.pct,
                                  resetsAt: w.resetsAt, blocked: blocked)
        }
    }
}

/// One agent's quota windows under its name: the full views draw a group per agent, any number of agents.
struct QuotaGroup: Equatable, Identifiable {
    let agent: String
    let title: String
    /// Labelled by the window alone ("5h", "5-hour"): the group's header names the agent.
    let gauges: [QuotaGaugeItem]

    var id: String { agent }
}

func quotaGroups(_ feed: Feed) -> [QuotaGroup] {
    feed.agentQuotas.map { aq in
        let blocked = aq.quota.usageAllowed == false
        return QuotaGroup(agent: aq.agent, title: aq.title, gauges: aq.quota.displayWindows.map { w in
            QuotaGaugeItem(id: "\(aq.agent)/\(w.id)", agent: aq.agent, short: w.label, long: windowName(w.label),
                           pct: w.pct, resetsAt: w.resetsAt, blocked: blocked)
        })
    }
}

/// "Claude 2.1.325 · Codex 0.169.0"; nil when the feed names no CLI versions.
func agentsCliText(_ cli: AgentsCLI?) -> String? {
    let parts = [cli?.claude?.version.map { "Claude \($0)" }, cli?.codex?.version.map { "Codex \($0)" }].compactMap { $0 }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
}

/// What is wrong with the Codex CLI on the server: "daemon stopped", "not logged in"; nil when fine or not reported.
func codexProblem(_ cli: AgentsCLI?) -> String? {
    guard let codex = cli?.codex else { return nil }
    if codex.loggedIn == false { return "not logged in" }
    if let daemon = codex.daemon, daemon != "running" { return "daemon \(daemon)" }
    return nil
}

/// The project has a Codex agent at work right now.
func codexWorking(_ p: ProjectStatus) -> Bool { p.codex?.working == true }

// MARK: - Agents on a project

/// The Claude development session's line: "working", "idle · no link"; nil when the feed knows neither its state nor
/// its link.
func claudeSessionText(_ p: ProjectStatus) -> String? {
    let state = p.busySessions.map { $0 > 0 ? "working" : "idle" }
    if state == nil && p.link == nil { return nil }
    return state.map { p.link == nil ? "\($0) · no link" : $0 } ?? "open in Claude"
}

/// Codex on the project: "working"; when idle, since when — "idle · last today 03:20".
func codexText(_ c: ProjectStatus.CodexWork, now: Date) -> String {
    if c.working { return "working" }
    return (["idle"] + [c.lastWorkedAt.map { "last \(dayAndTime($0, now: now))" }].compactMap { $0 })
        .joined(separator: " · ")
}

/// A broker role's state: "free"; "Codex session · 1 waiting · 2 dead" while held.
func roleText(_ r: Broker.Role) -> String {
    ([r.held ? "\(r.agentTitle) session" : "free"]
     + [r.waiting > 0 ? "\(r.waiting) waiting" : nil, r.dead > 0 ? "\(r.dead) dead" : nil].compactMap { $0 })
        .joined(separator: " · ")
}

/// The folded Roles line: "3 · 1 held".
func rolesSummary(_ roles: [Broker.Role]) -> String {
    "\(roles.count) · \(roles.filter(\.held).count) held"
}

/// Who works on the project now, for a compact row: ["Claude", "Codex"].
func agentsAtWork(_ p: ProjectStatus) -> [String] {
    var out: [String] = []
    if (p.busySessions ?? 0) > 0 || p.agents > 0 { out.append("Claude") }
    if codexWorking(p) { out.append("Codex") }
    return out
}

/// The tags next to a project's name: who works now, but only once Codex is among them — Claude alone is the usual
/// case and says nothing a tag would add.
func agentTags(_ p: ProjectStatus) -> [String] {
    let names = agentsAtWork(p)
    return names.contains("Codex") ? names : []
}

/// One line of a project's Agents section, the same on the phone and the Mac.
struct AgentFact: Identifiable, Equatable {
    enum Tone: Equatable { case active, idle, bad }
    enum Action: Equatable {
        /// A Claude session link (claude.ai).
        case open(URL)
        /// A Codex thread: its `codex://` link where an app opens those (the ChatGPT app), else the command that
        /// resumes it on the server — Codex has no web link to one session.
        case codex(URL?, command: String)
    }

    let id: String
    let symbol: String
    let title: String
    let value: String
    var tone: Tone = .idle
    var action: Action? = nil
    /// Subagents running under the agent: a small branch icon with the count beside the value; 0 shows nothing.
    var subagents = 0
}

/// A Codex session as an action; none when the server sent a thread id that is not one.
private func codexAction(_ s: ProjectStatus.CodexSession) -> AgentFact.Action? {
    s.hasValidThread ? .codex(s.desktopLink, command: s.resumeCommand) : nil
}

/// Who works on the project: the Claude development session with its subagents' count, Codex with its newest interactive
/// session. The roles have their own folded line (`roleFacts`). Empty when the feed knows none of them.
func agentFacts(_ p: ProjectStatus, now: Date) -> [AgentFact] {
    var out: [AgentFact] = []
    if let text = claudeSessionText(p) {
        // Subagents are Claude's (Task), counted over every Claude session in the project's checkouts.
        out.append(AgentFact(id: "claude", symbol: "agent:claude", title: "Claude", value: text,
                             tone: (p.busySessions ?? 0) > 0 || p.agents > 0 ? .active : .idle,
                             action: p.link.map { .open($0) }, subagents: p.agents))
    } else if p.agents > 0 {
        out.append(AgentFact(id: "claude", symbol: "agent:claude", title: "Claude", value: "working", tone: .active,
                             subagents: p.agents))
    }
    if let codex = p.codex {
        out.append(AgentFact(id: "codex", symbol: "agent:codex", title: "Codex", value: codexText(codex, now: now),
                             tone: codex.working ? .active : .idle, action: codex.session.flatMap(codexAction)))
    }
    return out
}

/// The session a held role leads to, from the server's `holder`; nil while the role is free or the server does not
/// name its session — no guessing which session that is.
func roleSession(_ r: Broker.Role) -> AgentFact.Action? {
    guard r.held, let h = r.holder else { return nil }
    if let thread = h.threadId { return codexAction(ProjectStatus.CodexSession(threadId: thread)) }
    return claudeLink(h.sessionUrl).map { .open($0) }
}

/// Each broker role of the project: free, or which agent's session holds it and the way into that session.
func roleFacts(_ p: ProjectStatus, feed: Feed) -> [AgentFact] {
    feed.roles(of: p).map { r in
        AgentFact(id: "role-\(r.role)", symbol: "agent:\(r.agent)", title: r.name,
                  value: roleText(r), tone: r.dead > 0 ? .bad : r.held ? .active : .idle, action: roleSession(r))
    }
}
