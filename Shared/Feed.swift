import Foundation
#if os(macOS)
import AppKit
#endif

/// `status.json` as written by `fleet.py feed` (schema version 1).
struct Feed: Decodable, Equatable {
    let version: Int
    let generatedAt: Date
    let quota: Quota?
    let projects: [ProjectStatus]
    /// Version 2: when the heavy facts (On-call, watchdog, queue) were built; `generatedAt` moves on every push.
    var fullAt: Date? = nil
    /// The factory's own scheduled work: the server's timers and the account's cloud routines.
    var scheduled: Scheduled? = nil
    /// The release the server runs and the canon's newest; nil from a server that does not report them.
    var factory: FactoryVersion? = nil
    /// Each agent's subscription quota by name ("claude", "codex"); nil from a server that reports only `quota`.
    var quotas: [String: Quota]? = nil
    /// The agents' command-line tools on the server (full feed only); nil from a server that does not report them.
    var agentsCli: AgentsCLI? = nil
    /// The role broker: messages between the factory's roles; nil where the server runs none.
    var broker: Broker? = nil

    /// The broker's roles of one project: "<slug>/<role>".
    func roles(of project: ProjectStatus) -> [Broker.Role] {
        let prefix = project.roleSlug + "/"
        return (broker?.roles ?? []).filter { $0.role.hasPrefix(prefix) }
    }

    /// Each agent's quota, Claude first, then Codex, then any other: the `quotas` map, else `quota` as Claude's.
    var agentQuotas: [AgentQuota] {
        guard let quotas, !quotas.isEmpty else { return quota.map { [AgentQuota(agent: "claude", quota: $0)] } ?? [] }
        let order = ["claude", "codex"]
        return quotas.keys.sorted { a, b in
            let ia = order.firstIndex(of: a) ?? order.count, ib = order.firstIndex(of: b) ?? order.count
            return ia == ib ? a < b : ia < ib
        }.map { AgentQuota(agent: $0, quota: quotas[$0]!) }
    }

    /// The age that matters for "no data": the heavy facts' time, or the whole document's in version 1.
    var heavyAt: Date { fullAt ?? generatedAt }

    static func decode(_ data: Data) throws -> Feed {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { d in
            let text = try d.singleValueContainer().decode(String.self)
            guard let date = parseISO(text) else {
                throw DecodingError.dataCorrupted(.init(codingPath: d.codingPath, debugDescription: "not ISO 8601: \(text)"))
            }
            return date
        }
        return try decoder.decode(Feed.self, from: data)
    }
}

struct Quota: Decodable, Equatable {
    let fiveHour: Double
    let sevenDay: Double
    let noNewWork: Bool
    let resetsAt: Date?
    let asOf: Date?
    /// When each window resets; nil from a server that does not report them.
    var resets: Resets? = nil
    /// The plan's real windows (Claude: 5h and 7d; Codex: by plan, a free plan has one "30d"); nil from an older server.
    var windows: [Window]? = nil
    /// Codex's own "work is allowed" from its server: false means no new work whatever the percent; nil for Claude.
    var usageAllowed: Bool? = nil

    struct Resets: Decodable, Equatable {
        let fiveHour: Date?
        let sevenDay: Date?
    }

    struct Window: Decodable, Equatable, Identifiable {
        /// "five_hour" or "seven_day": which threshold the server applies to it.
        let key: String
        /// "5h", "7d", "30d": the window's real length.
        let label: String
        let pct: Double
        var resetsAt: Date? = nil

        var id: String { key + label }
    }

    /// The windows to draw: the server's own, else the two fixed ones an older server reports.
    var displayWindows: [Window] {
        if let windows, !windows.isEmpty { return windows }
        return [Window(key: "five_hour", label: "5h", pct: fiveHour, resetsAt: resets?.fiveHour),
                Window(key: "seven_day", label: "7d", pct: sevenDay, resetsAt: resets?.sevenDay)]
    }
}

/// One agent's quota with its display name.
struct AgentQuota: Equatable, Identifiable {
    let agent: String
    let quota: Quota

    var id: String { agent }
    var title: String {
        switch agent {
        case "claude": "Claude"
        case "codex": "Codex"
        default: agent.capitalized
        }
    }
}

/// The role broker's state per role.
struct Broker: Decodable, Equatable {
    struct Role: Decodable, Equatable, Identifiable {
        /// "<project slug>/<role>", e.g. "shop/dev".
        let role: String
        /// "claude" or "codex".
        let agent: String
        /// A session holds the role now.
        let held: Bool
        let waiting: Int
        var notDone: Int = 0
        var dead: Int = 0

        /// The session holding the role; nil while it is free or from a server that does not say.
        var holder: Holder? = nil

        /// A Claude session's link or a Codex thread.
        struct Holder: Decodable, Equatable {
            var sessionUrl: String? = nil
            var threadId: String? = nil
        }

        var id: String { role }

        // The counters may be missing from an older broker; synthesized decoding would require them.
        private enum CodingKeys: String, CodingKey { case role, agent, held, waiting, notDone, dead, holder }

        init(role: String, agent: String, held: Bool, waiting: Int, notDone: Int = 0, dead: Int = 0,
             holder: Holder? = nil) {
            (self.role, self.agent, self.held, self.waiting, self.notDone, self.dead, self.holder) =
                (role, agent, held, waiting, notDone, dead, holder)
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            role = try c.decode(String.self, forKey: .role)
            agent = try c.decode(String.self, forKey: .agent)
            held = try c.decodeIfPresent(Bool.self, forKey: .held) ?? false
            waiting = try c.decodeIfPresent(Int.self, forKey: .waiting) ?? 0
            notDone = try c.decodeIfPresent(Int.self, forKey: .notDone) ?? 0
            dead = try c.decodeIfPresent(Int.self, forKey: .dead) ?? 0
            holder = try c.decodeIfPresent(Holder.self, forKey: .holder)
        }

        /// The part after the project: "dev", "desk".
        var name: String { role.split(separator: "/", maxSplits: 1).last.map(String.init) ?? role }
        var agentTitle: String { agent == "codex" ? "Codex" : "Claude" }
    }

    let roles: [Role]
    /// Dead letters across the broker; nil when not reported.
    var dead: Int? = nil
}

/// The agents' command-line tools on the server.
struct AgentsCLI: Decodable, Equatable {
    struct Claude: Decodable, Equatable {
        var version: String? = nil
    }

    struct Codex: Decodable, Equatable {
        var version: String? = nil
        /// "running" or "stopped": the Codex app-server daemon the sessions share.
        var daemon: String? = nil
        var daemonVersion: String? = nil
        var loggedIn: Bool? = nil
    }

    var claude: Claude? = nil
    var codex: Codex? = nil
}

struct ProjectStatus: Decodable, Equatable, Identifiable {
    struct Oncall: Decodable, Equatable {
        let installed: Bool
        let running: Bool
        let lastMessageAt: Date?
        /// The On-call's own Claude session; nil from a server that does not report it.
        var sessionUrl: String? = nil

        var link: URL? { claudeLink(sessionUrl) }
    }

    /// The prod monitor. `ok` — all of it is fine; the parts come from a server that reports them (nil otherwise):
    /// `running` — the watchdog itself, `channel` — its events reach the On-call (not straight to the group),
    /// `problems` — the failed lines, `lastDelivery` — where the last event went and when.
    struct Watchdog: Decodable, Equatable {
        let installed: Bool
        let ok: Bool
        var running: Bool? = nil
        var channel: Bool? = nil
        var problems: [String]? = nil
        /// The project's own checks that failed, "<check>: <text>" (`status.d/<check>.sh` on the server).
        var own: [String]? = nil
        var lastDelivery: Delivery? = nil

        struct Delivery: Decodable, Equatable {
            /// channel / direct / dropped / failed
            let to: String
            let at: Date?
        }

        /// The watchdog itself runs; from a server without the parts, the whole `ok`.
        var isRunning: Bool { running ?? ok }
    }

    let name: String
    let working: Bool
    let agents: Int
    let waitingQuota: Bool
    let queueReady: Int
    let lastWorkedAt: Date?
    let sessionUrl: String?
    let oncall: Oncall
    let watchdog: Watchdog
    let error: String?
    /// Version 2: live sessions of the project that are mid-turn; nil without the server's session registry.
    var busySessions: Int? = nil
    /// The project's dev stands on the server, from `.claude/factory/stands.json`; nil from a server that does not report them.
    var stands: [Stand]? = nil
    /// The project's own timers (stand update, On-call guard); nil from a server that does not report them.
    var scheduled: [Job]? = nil
    /// Where the project stands on the level ladder (`level.py status`); nil from a server that does not report it.
    var level: Level? = nil
    /// The canon template the project was made from; nil from a server that does not report it or a project without one.
    var template: TemplateVersion? = nil
    /// Codex sessions in the project and its worktrees; nil from a server that does not report them.
    var codex: CodexWork? = nil
    /// The project's slug, the first part of its broker roles; nil from a server that does not report it.
    var slug: String? = nil

    struct CodexWork: Decodable, Equatable {
        let working: Bool
        var lastWorkedAt: Date? = nil
        /// The newest interactive Codex session (the TUI, not an unattended run); nil when there is none.
        var session: CodexSession? = nil
    }

    /// A Codex CLI session. Codex has no web link to one: it is resumed on the server by its thread id, or opened in
    /// the ChatGPT app's Remote list when the server's remote control is on.
    struct CodexSession: Decodable, Equatable {
        let threadId: String
        var cwd: String? = nil
        var working: Bool? = nil
        var lastAt: Date? = nil

        /// A thread id goes into a shell command and a link, so only letters, digits, `-` and `_` count as one.
        var hasValidThread: Bool {
            !threadId.isEmpty && threadId.count <= 128
                && threadId.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "-" || $0 == "_" }
        }

        var resumeCommand: String { "codex resume \(threadId)" }
        /// The Codex desktop app's link to the thread (Mac): it opens only threads that app holds.
        var desktopLink: URL? { URL(string: "codex://threads/\(threadId)") }
    }

    var id: String { name }

    /// The slug the broker names roles by: the server's, else the same rule as fleet.py's slugify.
    var roleSlug: String {
        if let slug, !slug.isEmpty { return slug }
        let parts = name.lowercased().split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) })
        let joined = parts.joined(separator: "-")
        return joined.isEmpty ? "project" : joined
    }

    /// The link a click opens.
    var link: URL? { claudeLink(sessionUrl) }
}

/// Only Claude's own https links: the app never opens whatever else a feed may carry.
func claudeLink(_ text: String?) -> URL? {
    guard let text, let url = URL(string: text), url.scheme == "https", url.host == "claude.ai" else { return nil }
    return url
}

struct Scheduled: Decodable, Equatable {
    struct Cloud: Decodable, Equatable {
        let checkedAt: Date?
        let routines: [Routine]
    }

    /// Nil on a server without systemd.
    let server: [Job]?
    /// Nil until the server has checked the account's routines.
    let cloud: Cloud?
}

/// A systemd timer on the server: "janitor", "stand", …
struct Job: Decodable, Equatable, Identifiable {
    let name: String
    var title: String? = nil
    var installed: Bool? = nil
    var enabled: Bool? = nil
    /// `*-*-* 06:30:00 UTC` for a calendar timer, `every 15min` for an interval one.
    var schedule: String? = nil
    var nextAt: Date? = nil
    var lastAt: Date? = nil
    /// "ok", "failed" or "running".
    var result: String? = nil

    var id: String { name }
    /// Not installed or turned off: the server should run it and does not.
    var notRunning: Bool { installed == false || enabled == false }
}

/// A scheduled Claude routine of the account, run in the cloud.
struct Routine: Decodable, Equatable, Identifiable {
    let id: String
    let name: String
    let enabled: Bool
    var schedule: String? = nil
    var nextAt: Date? = nil
    var lastAt: Date? = nil
    var result: String? = nil
    /// The last run's session.
    var sessionUrl: String? = nil

    var link: URL? { claudeLink(sessionUrl) }
}

/// "v14": the release the server runs; `latest`, the canon's newest release tag. Either is nil when unknown.
struct FactoryVersion: Decodable, Equatable {
    var version: String? = nil
    var latest: String? = nil
}

/// The template release a project is on and whether it is the newest.
struct TemplateVersion: Decodable, Equatable {
    var version: String? = nil
    var current: Bool? = nil
}

/// The project's rung on the level ladder, its fence and which canon modules it has.
struct Level: Decodable, Equatable {
    struct Module: Decodable, Equatable {
        let name: String
        let installed: Bool
    }

    let level: Int
    let name: String
    /// FENCE_LEVEL: solo, standard or team.
    var fence: String? = nil
    var modules: [Module] = []
    /// What the next rung lacks, in a few words.
    var next: String? = nil
}

/// A dev stand: whether it answers its health check, its address and how its checkout relates to origin/main.
struct Stand: Decodable, Equatable, Identifiable {
    let name: String
    /// "running" or "stopped".
    let state: String
    let url: String?
    /// The checkout's branch; "main" when it follows origin/main.
    var ref: String? = nil
    var sha: String? = nil
    /// Commits origin/main has that the checkout lacks, and the other way round.
    var behind: Int? = nil
    var ahead: Int? = nil
    var at: Date? = nil

    var id: String { name }
    var running: Bool { state == "running" }

    /// Only https addresses, like session links.
    var link: URL? {
        guard let text = url, let url = URL(string: text), url.scheme == "https", url.host != nil else { return nil }
        return url
    }
}

/// Built once: a feed carries dozens of dates and arrives on every push. ISO8601DateFormatter is thread-safe.
private let plainISO = ISO8601DateFormatter()
private let fractionalISO: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
}()

private func parseISO(_ text: String) -> Date? {
    plainISO.date(from: text) ?? fractionalISO.date(from: text)
}

/// The widget's link to a project: the app opens its drop-down with the project unfolded.
func projectLink(_ name: String) -> URL {
    var c = URLComponents()
    c.scheme = "factorybar"
    c.host = "project"
    c.path = "/" + name
    return c.url ?? URL(string: "factorybar://project")!
}

/// The project a `projectLink` names; nil for any other URL.
func projectName(in url: URL) -> String? {
    guard url.scheme == "factorybar", url.host == "project" else { return nil }
    let name = String(url.path.dropFirst())
    return name.isEmpty ? nil : name
}

/// Where a click goes. A session link opens in the Claude desktop app through its `claude://code/<id>` scheme when
/// the app is installed; https links to claude.ai open in the default browser, which is the fallback.
func openTarget(_ link: URL, desktopAppInstalled: Bool = desktopAppHandlesClaudeLinks()) -> URL {
    let parts = link.pathComponents  // ["/", "code", "<id>"]
    guard desktopAppInstalled, link.host == "claude.ai", parts.count == 3, parts[1] == "code",
          parts[2].hasPrefix("session_") || parts[2].hasPrefix("cse_")
    else { return link }
    return URL(string: "claude://code/\(parts[2])") ?? link
}

/// On iOS the https link itself opens the Claude app when it is installed (a universal link).
func desktopAppHandlesClaudeLinks() -> Bool {
    #if os(macOS)
    guard let probe = URL(string: "claude://code") else { return false }
    return NSWorkspace.shared.urlForApplication(toOpen: probe) != nil
    #else
    return false
    #endif
}

/// The feed a build carries (FactoryFeedURL and FactoryFeedToken in its Info.plist, from Local.xcconfig): what the
/// apps, widgets and the watch complication use when their own settings name none. Nil in a build without it.
enum BuiltInFeed {
    static var url: String? { value("FactoryFeedURL") }
    static var token: String? { value("FactoryFeedToken") }

    private static func value(_ key: String) -> String? {
        guard let text = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return nil }
        let value = text.trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }
}

/// The feed to read: a widget's own URL when it is a real one (not the placeholder it starts with), with its own
/// token; otherwise the build's feed and token. Nil when neither names a feed.
func chooseFeed(url: String, token: String, builtInURL: String?, builtInToken: String?) -> (url: URL, token: String?)? {
    let own = token.trimmingCharacters(in: .whitespacesAndNewlines)
    if !url.contains("x.y.z"), let mine = validFeedURL(url) { return (mine, own.isEmpty ? nil : own) }
    guard let text = builtInURL, let built = validFeedURL(text) else { return nil }
    return (built, builtInToken)
}
