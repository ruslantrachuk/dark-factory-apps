import XCTest

final class FeedStateTests: XCTestCase {
    private func fixture() throws -> Feed {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "status", withExtension: "json"))
        return try Feed.decode(Data(contentsOf: url))
    }

    private func project(_ name: String = "project-x", working: Bool = false, agents: Int = 0,
                         waitingQuota: Bool = false, queueReady: Int = 0, lastWorkedAt: Date? = nil,
                         sessionUrl: String? = nil, oncallAt: Date? = nil, sessions: Int? = nil) -> ProjectStatus {
        ProjectStatus(name: name, working: working, agents: agents, waitingQuota: waitingQuota,
                      queueReady: queueReady, lastWorkedAt: lastWorkedAt, sessionUrl: sessionUrl,
                      oncall: .init(installed: true, running: true, lastMessageAt: oncallAt),
                      watchdog: .init(installed: false, ok: false), error: nil, busySessions: sessions)
    }

    private func feed(_ projects: [ProjectStatus], at generated: Date, quota: Quota? = nil) -> Feed {
        Feed(version: 1, generatedAt: generated, quota: quota, projects: projects)
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: decoding

    private func codexFixture() throws -> Feed {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "status-codex", withExtension: "json"))
        return try Feed.decode(Data(contentsOf: url))
    }

    func testCodexFeedDecodes() throws {
        let f = try codexFixture()
        XCTAssertEqual(f.agentQuotas.map(\.agent), ["claude", "codex"])
        XCTAssertEqual(f.quotas?["codex"]?.usageAllowed, true)
        XCTAssertEqual(f.quotas?["codex"]?.windows?.map(\.label), ["30d"])
        XCTAssertEqual(f.agentsCli?.codex?.daemonVersion, "0.169.0")
        XCTAssertEqual(f.projects.map(codexWorking), [true, false])
        XCTAssertNil(f.projects[1].codex)
    }

    func testQuotaGaugesNameCodexAndKeepClaudeBare() throws {
        let gauges = quotaGauges(try codexFixture())
        XCTAssertEqual(gauges.map(\.short), ["5h", "7d", "Codex"])
        XCTAssertEqual(gauges.map(\.long), ["5-hour", "7-day", "Codex 30-day"])
        XCTAssertEqual(gauges.map(\.pct), [17, 69, 44])
        XCTAssertEqual(gauges[2].resetsAt, ISO8601DateFormatter().date(from: "2026-12-13T10:04:29Z"))
        XCTAssertFalse(gauges.contains(where: \.blocked))
    }

    func testQuotaGaugesFromAnOlderServerUseTheClaudeQuota() throws {
        let gauges = quotaGauges(try fixture())
        XCTAssertEqual(gauges.map(\.short), ["5h", "7d"])
        XCTAssertEqual(gauges.map(\.pct), [28, 18])
        XCTAssertTrue(quotaGauges(feed([], at: now)).isEmpty)
    }

    func testBlockedCodexAndCliProblems() throws {
        let json = #"{"version": 2, "generated_at": "2026-11-13T22:05:20Z", "projects": [],"#
            + #""quotas": {"codex": {"five_hour": 10, "seven_day": 20, "no_new_work": false, "resets_at": null,"#
            + #""as_of": null, "usage_allowed": false}},"#
            + #""agents_cli": {"codex": {"version": "0.169.0", "daemon": "stopped", "logged_in": true}}}"#
        let f = try Feed.decode(Data(json.utf8))
        let gauges = quotaGauges(f)
        XCTAssertEqual(gauges.map(\.short), ["Codex 5h", "Codex 7d"])
        XCTAssertTrue(gauges.allSatisfy(\.blocked))
        XCTAssertEqual(codexProblem(f.agentsCli), "daemon stopped")
        XCTAssertEqual(agentsCliText(f.agentsCli), "Codex 0.169.0")
        XCTAssertNil(agentsCliText(nil))
    }

    func testWindowNames() {
        XCTAssertEqual(["5h", "7d", "30d", "2w", "month"].map(windowName), ["5-hour", "7-day", "30-day", "2-week", "month"])
    }


    func testFixtureDecodes() throws {
        let f = try fixture()
        XCTAssertEqual(f.version, 1)
        XCTAssertEqual(f.generatedAt, ISO8601DateFormatter().date(from: "2026-10-26T19:45:00Z"))
        XCTAssertEqual(f.quota?.fiveHour, 28)
        XCTAssertNil(f.quota?.resetsAt)
        XCTAssertEqual(f.projects.map(\.name), ["project-a", "project-b"])
        let a = f.projects[0], b = f.projects[1]
        XCTAssertEqual(a.agents, 3)
        XCTAssertNotNil(a.link)
        XCTAssertNotNil(a.oncall.lastMessageAt)
        XCTAssertNil(b.link)
        XCTAssertFalse(b.oncall.installed)
        XCTAssertEqual(b.error, "watchdog: state file unreadable")
    }

    func testFractionalSecondsAndNullQuotaDecode() throws {
        let json = #"{"version":1,"generated_at":"2026-10-26T19:45:00.250Z","quota":null,"projects":[]}"#
        let f = try Feed.decode(Data(json.utf8))
        XCTAssertNil(f.quota)
        XCTAssertTrue(f.projects.isEmpty)
    }

    func testVersionsDecode() throws {
        let json = #"""
        {"version":2,"generated_at":"2026-10-26T19:45:00Z","quota":null,
         "factory":{"version":"v14","latest":"v15"},
         "projects":[{"name":"a","working":false,"agents":0,"waiting_quota":false,"queue_ready":0,
                      "last_worked_at":null,"session_url":null,"error":null,
                      "oncall":{"installed":false,"running":false,"last_message_at":null},
                      "watchdog":{"installed":false,"ok":false},
                      "template":{"version":"v13","current":false}},
                     {"name":"b","working":false,"agents":0,"waiting_quota":false,"queue_ready":0,
                      "last_worked_at":null,"session_url":null,"error":null,
                      "oncall":{"installed":false,"running":false,"last_message_at":null},
                      "watchdog":{"installed":false,"ok":false},
                      "template":null}]}
        """#
        let f = try Feed.decode(Data(json.utf8))
        XCTAssertEqual(f.factory, FactoryVersion(version: "v14", latest: "v15"))
        XCTAssertEqual(f.projects[0].template, TemplateVersion(version: "v13", current: false))
        XCTAssertNil(f.projects[1].template)
    }

    // MARK: prod monitor

    private func monitored(_ w: ProjectStatus.Watchdog, error: String? = nil) -> ProjectStatus {
        ProjectStatus(name: "p", working: false, agents: 0, waitingQuota: false, queueReady: 0, lastWorkedAt: nil,
                      sessionUrl: nil, oncall: .init(installed: true, running: true, lastMessageAt: nil),
                      watchdog: w, error: error)
    }

    func testMonitorPartsDecode() throws {
        let json = #"""
        {"version":2,"generated_at":"2026-11-26T11:30:00Z","quota":null,
         "projects":[{"name":"a","working":false,"agents":0,"waiting_quota":false,"queue_ready":0,
                      "last_worked_at":null,"session_url":null,"error":null,
                      "oncall":{"installed":true,"running":true,"last_message_at":null},
                      "watchdog":{"installed":true,"ok":false,"running":true,"channel":false,
                                  "problems":["monitor channel listening on http://127.0.0.1:8790"],
                                  "last_delivery":{"to":"direct","at":"2026-11-26T10:36:02+00:00"}}}]}
        """#
        let w = try Feed.decode(Data(json.utf8)).projects[0].watchdog
        XCTAssertEqual(w.running, true)
        XCTAssertEqual(w.channel, false)
        XCTAssertEqual(w.lastDelivery?.to, "direct")
        XCTAssertNotNil(w.lastDelivery?.at)
    }

    func testOlderServerWithoutPartsStillSaysWatchdogOff() {
        let p = monitored(.init(installed: true, ok: false))
        XCTAssertEqual(monitorIssue(p), "Watchdog is off")
        XCTAssertFalse(p.watchdog.isRunning)
        XCTAssertNil(channelText(p.watchdog, now: now))
    }

    func testDeadChannelIsNotADeadWatchdog() {
        let w = ProjectStatus.Watchdog(installed: true, ok: false, running: true, channel: false,
                                       problems: ["monitor channel listening on http://127.0.0.1:8790"],
                                       lastDelivery: .init(to: "direct", at: nil))
        XCTAssertEqual(monitorIssue(monitored(w)), "Monitor events miss the On-call: they go straight to the group")
        XCTAssertTrue(w.isRunning)
        XCTAssertEqual(channelText(w, now: now), "broken · last event straight to the group")
    }

    func testProjectCheckGetsItsOwnRow() {
        let w = ProjectStatus.Watchdog(installed: true, ok: false, running: true, channel: true,
                                       problems: ["support: no poll yet"], own: ["support: no poll yet"],
                                       lastDelivery: nil)
        XCTAssertEqual(monitorIssue(monitored(w)), "Monitor: support: no poll yet")
        XCTAssertEqual(monitorOwnProblems(w), [OwnCheck(title: "Support", text: "no poll yet")])
        XCTAssertEqual(channelText(w, now: now), "ok")
    }

    func testOlderServerHasNoProjectCheckRows() {
        let w = ProjectStatus.Watchdog(installed: true, ok: false, running: true, channel: true,
                                       problems: ["support: no poll yet"])
        XCTAssertEqual(monitorOwnProblems(w), [])
    }

    func testFineOrBrokenProjectRaisesNoMonitorIssue() {
        XCTAssertNil(monitorIssue(monitored(.init(installed: true, ok: true, running: true, channel: true))))
        XCTAssertNil(monitorIssue(monitored(.init(installed: true, ok: false), error: "checkout missing")))
        XCTAssertNil(monitorIssue(monitored(.init(installed: false, ok: false))))
    }

    func testNullFactoryVersionsDecode() throws {
        let json = #"{"version":2,"generated_at":"2026-10-26T19:45:00Z","quota":null,"projects":[],"factory":{"version":null,"latest":null}}"#
        XCTAssertEqual(try Feed.decode(Data(json.utf8)).factory, FactoryVersion())
    }

    func testFeedWithoutVersionsDecodes() throws {
        let f = try fixture()
        XCTAssertNil(f.factory)
        XCTAssertTrue(f.projects.allSatisfy { $0.template == nil })
    }

    func testOnlyClaudeLinksAreClickable() {
        XCTAssertNotNil(project(sessionUrl: "https://claude.ai/code/session_01").link)
        XCTAssertNil(project(sessionUrl: "file:///etc/passwd").link)
        XCTAssertNil(project(sessionUrl: "https://example.com/code").link)
    }

    // MARK: icon state

    func testWorkingWithAgents() {
        let f = feed([project(working: true, agents: 3), project()], at: now)
        XCTAssertEqual(iconState(feed: .success(f), now: now, lastGood: nil), .working(agents: 3))
    }

    func testAgentsAreTotalledAcrossProjects() {
        let f = feed([project(working: true, agents: 3), project(working: true, agents: 2)], at: now)
        XCTAssertEqual(iconState(feed: .success(f), now: now, lastGood: nil), .working(agents: 5))
    }

    func testWorkingWithoutAgentsShowsNoNumber() {
        let f = feed([project(working: true)], at: now)
        XCTAssertEqual(iconState(feed: .success(f), now: now, lastGood: nil), .working(agents: 0))
    }

    func testOnlyWaitingForQuotaIsWaitingQuota() {
        let f = feed([project(waitingQuota: true, queueReady: 4), project()], at: now)
        XCTAssertEqual(iconState(feed: .success(f), now: now, lastGood: nil), .waitingQuota)
    }

    func testWorkingWinsOverWaitingForQuota() {
        let f = feed([project(waitingQuota: true), project(working: true, agents: 2)], at: now)
        XCTAssertEqual(iconState(feed: .success(f), now: now, lastGood: nil), .working(agents: 2))
    }

    func testWaitingForQuotaIsAFilledOrangeFactoryWithoutBadge() {
        XCTAssertTrue(IconState.waitingQuota.isFilled)
        XCTAssertTrue(IconState.working(agents: 1).isFilled)
        XCTAssertFalse(IconState.idle.isFilled)
        XCTAssertEqual(IconState.waitingQuota.platformColor, Palette.quota)
        XCTAssertNil(IconState.waitingQuota.badge)
    }

    func testFetchErrorIsNoData() {
        let last = now.addingTimeInterval(-600)
        guard case let .noData(reason, lastGood) = iconState(feed: .failure(FeedError.notWrittenYet), now: now,
                                                            lastGood: last) else { return XCTFail() }
        XCTAssertEqual(reason, "feed not written yet")
        XCTAssertEqual(lastGood, last)
    }

    func testStaleFeedIsNoData() {
        let generated = now.addingTimeInterval(-2701)
        guard case let .noData(_, lastGood) = iconState(feed: .success(feed([project(working: true)], at: generated)),
                                                        now: now, lastGood: nil) else { return XCTFail() }
        XCTAssertEqual(lastGood, generated)
    }

    func testFeedAtTheThresholdIsFresh() {
        let f = feed([project()], at: now.addingTimeInterval(-2700))
        XCTAssertEqual(iconState(feed: .success(f), now: now, lastGood: nil), .idle)
    }

    func testFeedFromTheFutureIsFresh() {
        let f = feed([project()], at: now.addingTimeInterval(300))
        XCTAssertEqual(iconState(feed: .success(f), now: now, lastGood: nil), .idle)
    }

    func testBlinkOnlyWhenWorkStarts() {
        XCTAssertTrue(shouldBlink(from: .idle, to: .working(agents: 0)))
        XCTAssertTrue(shouldBlink(from: .noData(reason: "x", lastGood: now), to: .working(agents: 2)))
        XCTAssertFalse(shouldBlink(from: .working(agents: 1), to: .working(agents: 3)))
        XCTAssertFalse(shouldBlink(from: .noData(reason: "feed URL not set", lastGood: nil), to: .working(agents: 1)))
        XCTAssertFalse(shouldBlink(from: .working(agents: 1), to: .idle))
        XCTAssertTrue(shouldBlink(from: .waitingQuota, to: .working(agents: 1)))
        XCTAssertFalse(shouldBlink(from: .idle, to: .waitingQuota))
    }

    // MARK: rows

    func testRowBuilding() {
        XCTAssertEqual(rowStatus(project(working: true, agents: 2, sessions: 1), quota: nil),
                       .building(sessions: 1, agents: 2))
        XCTAssertEqual(statusText(.building(sessions: 1, agents: 3), now: now), "Building · 1 session · 3 agents")
        XCTAssertEqual(statusText(.building(sessions: 2, agents: 0), now: now), "Building · 2 sessions")
        XCTAssertEqual(statusText(.building(sessions: nil, agents: 1), now: now), "Building · 1 agent")
        XCTAssertEqual(statusText(.building(sessions: 0, agents: 0), now: now), "Building")
    }

    func testRowWaitingForQuota() {
        let resets = now.addingTimeInterval(3600)
        let q = Quota(fiveHour: 96, sevenDay: 40, noNewWork: true, resetsAt: resets, asOf: now)
        let p = project(waitingQuota: true, queueReady: 4)
        XCTAssertEqual(rowStatus(p, quota: q), .waitingQuota(until: resets, queued: 4))
        XCTAssertEqual(statusText(.waitingQuota(until: resets, queued: 4), now: now),
                       "Waiting for quota until \(clock(resets)) · 4 queued")
        XCTAssertEqual(statusText(.waitingQuota(until: nil, queued: 4), now: now), "Waiting for quota · 4 queued")
    }

    func testRowLastWorked() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let now = ISO8601DateFormatter().date(from: "2026-10-26T19:45:00Z")!
        let at = { ISO8601DateFormatter().date(from: $0)! }
        XCTAssertEqual(rowStatus(project(lastWorkedAt: at("2026-10-26T14:02:00Z")), quota: nil),
                       .lastWorked(at("2026-10-26T14:02:00Z")))
        XCTAssertEqual(statusText(.lastWorked(at("2026-10-26T14:02:00Z")), now: now, calendar: utc), "Last worked today 14:02")
        XCTAssertEqual(statusText(.lastWorked(at("2026-10-25T22:10:00Z")), now: now, calendar: utc),
                       "Last worked yesterday 22:10")
        XCTAssertEqual(statusText(.lastWorked(at("2026-10-24T06:11:00Z")), now: now, calendar: utc),
                       "Last worked 24 Oct 06:11")
        XCTAssertEqual(statusText(.lastWorked(nil), now: now), "Not worked yet")
    }

    func testWaitingForQuotaTailIsSeparate() {
        let (main, tail) = statusParts(.waitingQuota(until: nil, queued: 5), now: now)
        XCTAssertEqual(main, "Waiting for quota")
        XCTAssertEqual(tail, "5 queued")
    }

    func testWorkingNowSection() {
        XCTAssertTrue(isWorkingNow(project(working: true)))
        XCTAssertTrue(isWorkingNow(project(waitingQuota: true)))
        XCTAssertFalse(isWorkingNow(project()))
    }

    func testSummaryText() {
        let busy = feed([project(working: true, agents: 3), project(working: true), project()], at: now)
        XCTAssertEqual(summaryText(state: .working(agents: 3), feed: busy), "2 working · 3 agents")
        let withSessions = feed([project(working: true, agents: 3, sessions: 1), project(working: true, sessions: 1)], at: now)
        XCTAssertEqual(summaryText(state: .working(agents: 3), feed: withSessions), "2 working · 2 sessions · 3 agents")
        XCTAssertEqual(summaryText(state: .working(agents: 0), feed: feed([project(working: true)], at: now)), "1 working")
        XCTAssertEqual(summaryText(state: .idle, feed: feed([project(waitingQuota: true)], at: now)), "Waiting for quota")
        XCTAssertEqual(summaryText(state: .idle, feed: feed([project()], at: now)), "Idle")
        XCTAssertEqual(summaryText(state: .noData(reason: "feed not written yet", lastGood: nil), feed: nil),
                       "feed not written yet")
    }

    func testConnectionText() {
        let f = feed([project()], at: now)
        XCTAssertEqual(connectionText(connected: true, everReceived: true, feed: f), "Live · last change \(clock(now))")
        XCTAssertEqual(connectionText(connected: false, everReceived: true, feed: f), "Reconnecting…")
        XCTAssertEqual(connectionText(connected: false, everReceived: false, feed: nil), "Connecting…")
    }

    // MARK: stands

    func testStandsDecode() throws {
        let json = #"{"version":2,"generated_at":"2026-10-26T19:45:00Z","quota":null,"projects":[{"name":"project-b","working":false,"agents":0,"waiting_quota":false,"queue_ready":0,"last_worked_at":null,"session_url":null,"oncall":{"installed":false,"running":false,"last_message_at":null},"watchdog":{"installed":false,"ok":false},"stands":[{"name":"main","state":"running","url":"https://a.trycloudflare.com","ref":"main","sha":"8f6569a4","behind":0,"ahead":0,"at":"2026-10-26T19:44:00Z"},{"name":"fast","state":"stopped","url":"http://127.0.0.1:8101"}]}]}"#
        let stands = try XCTUnwrap(Feed.decode(Data(json.utf8)).projects[0].stands)
        XCTAssertEqual(stands.map(\.running), [true, false])
        XCTAssertEqual(stands[0].link, URL(string: "https://a.trycloudflare.com"))
        XCTAssertNil(stands[1].link)
        XCTAssertNil(try fixture().projects[0].stands)
    }

    func testUntilText() {
        XCTAssertEqual(untilText(now.addingTimeInterval(45 * 60), now: now), "45m")
        XCTAssertEqual(untilText(now.addingTimeInterval(130 * 60), now: now), "2h 10m")
        XCTAssertEqual(untilText(now.addingTimeInterval(3 * 3600), now: now), "3h")
        XCTAssertEqual(untilText(now.addingTimeInterval(76 * 3600), now: now), "3d 4h")
        XCTAssertNil(untilText(now.addingTimeInterval(-60), now: now))
    }

    func testLevelTexts() {
        let l = Level(level: 3, name: "client modules", fence: "standard",
                      modules: [.init(name: "feedback-desk", installed: true), .init(name: "release-tag", installed: true),
                                .init(name: "feature-pipeline", installed: false)])
        XCTAssertEqual(levelText(l), "3 · client modules · fence standard")
        XCTAssertEqual(modulesText(l), "2 of 3 installed")
        XCTAssertNil(modulesText(Level(level: 0, name: "bare")))
    }

    func testFeedV3FieldsDecode() throws {
        let json = #"{"version":2,"generated_at":"2026-10-26T19:45:00Z","quota":{"five_hour":8,"seven_day":33,"no_new_work":false,"resets_at":null,"as_of":null,"resets":{"five_hour":"2026-10-26T16:50:00Z","seven_day":"2026-11-01T22:00:00Z"}},"projects":[{"name":"p","working":false,"agents":0,"waiting_quota":false,"queue_ready":0,"last_worked_at":null,"session_url":null,"oncall":{"installed":true,"running":true,"last_message_at":null,"session_url":"https://claude.ai/code/session_01x"},"watchdog":{"installed":false,"ok":false},"level":{"level":3,"name":"client modules","fence":"standard","modules":[{"name":"feature-pipeline","installed":false}],"next":null}}]}"#
        let f = try Feed.decode(Data(json.utf8))
        XCTAssertEqual(f.quota?.resets?.sevenDay, ISO8601DateFormatter().date(from: "2026-11-01T22:00:00Z"))
        XCTAssertEqual(f.projects[0].oncall.link, URL(string: "https://claude.ai/code/session_01x"))
        XCTAssertEqual(f.projects[0].level?.modules.first?.installed, false)
    }

    func testScheduledDecodes() throws {
        let json = #"{"version":2,"generated_at":"2026-10-27T07:00:00Z","quota":null,"scheduled":{"server":[{"name":"janitor","title":"the daily janitor","installed":true,"enabled":true,"schedule":"*-*-* 06:30:00 UTC","next_at":"2026-10-28T06:30:00Z","last_at":"2026-10-27T06:30:00Z","result":"ok"},{"name":"routines","title":null,"installed":false,"enabled":false,"schedule":null,"next_at":null,"last_at":null,"result":null}],"cloud":{"checked_at":"2026-10-27T07:00:00Z","routines":[{"id":"trig_1","name":"Morning digest","enabled":true,"schedule":"0 6 * * *","next_at":null,"last_at":null,"result":"ok","session_url":"https://claude.ai/code/cse_01x"}]}},"projects":[{"name":"p","working":false,"agents":0,"waiting_quota":false,"queue_ready":0,"last_worked_at":null,"session_url":null,"oncall":{"installed":false,"running":false,"last_message_at":null},"watchdog":{"installed":false,"ok":false},"scheduled":[{"name":"stand","installed":true,"enabled":true,"schedule":"every 1min","result":"ok"}]}]}"#
        let f = try Feed.decode(Data(json.utf8))
        XCTAssertEqual(f.scheduled?.server?.map(\.name), ["janitor", "routines"])
        XCTAssertEqual(f.scheduled?.cloud?.routines.first?.link, URL(string: "https://claude.ai/code/cse_01x"))
        XCTAssertEqual(f.projects[0].scheduled?.first?.schedule, "every 1min")
        XCTAssertTrue(scheduledNeedsAttention(f.scheduled))  // routines is not installed
        XCTAssertNil(try fixture().scheduled)
    }

    func testScheduledAttention() {
        let ok = Job(name: "janitor", installed: true, enabled: true, result: "ok")
        let off = Routine(id: "t", name: "old scout", enabled: false, result: "failed")
        XCTAssertFalse(scheduledNeedsAttention(Scheduled(server: [ok], cloud: .init(checkedAt: nil, routines: [off]))))
        XCTAssertTrue(scheduledNeedsAttention(Scheduled(server: [Job(name: "feed", result: "failed")], cloud: nil)))
        XCTAssertTrue(scheduledNeedsAttention(Scheduled(server: [Job(name: "watch", enabled: false)], cloud: nil)))
        XCTAssertTrue(scheduledNeedsAttention(Scheduled(server: [], cloud: .init(checkedAt: nil,
            routines: [Routine(id: "t", name: "scout", enabled: true, result: "failed")]))))
        XCTAssertFalse(scheduledNeedsAttention(nil))
    }

    func testJobTexts() {
        let utc = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
        XCTAssertEqual(jobLabel(Job(name: "desk-watch")), "On-call guard")
        XCTAssertEqual(jobLabel(Job(name: "backup", title: "the nightly backup")), "the nightly backup")
        XCTAssertEqual(whenText(schedule: "every 15min", nextAt: now, now: now), "every 15min")
        XCTAssertEqual(whenText(schedule: "*-*-* 06:30:00 UTC", nextAt: now.addingTimeInterval(60), now: now, calendar: utc),
                       "next \(clock(now.addingTimeInterval(60), calendar: utc))")
        XCTAssertEqual(jobProblem(Job(name: "x", installed: false)), "not installed")
        XCTAssertEqual(jobProblem(Job(name: "x", enabled: false)), "off")
        XCTAssertNil(jobProblem(Job(name: "x", installed: true, enabled: true, result: "ok")))
    }

    func testFactoryVersionText() {
        XCTAssertNil(factoryVersionText(nil))
        XCTAssertNil(factoryVersionText(FactoryVersion(version: nil, latest: "v15")))
        XCTAssertEqual(factoryVersionText(FactoryVersion(version: "v14", latest: nil))?.text, "v14")
        XCTAssertEqual(factoryVersionText(FactoryVersion(version: "v14", latest: nil))?.behind, false)
        XCTAssertEqual(factoryVersionText(FactoryVersion(version: "v15", latest: "v15"))?.behind, false)
        let behind = factoryVersionText(FactoryVersion(version: "v14", latest: "v15"))
        XCTAssertEqual(behind?.text, "v14 → v15")
        XCTAssertEqual(behind?.behind, true)
    }

    func testTemplateTextOnlyWhenBehind() {
        XCTAssertEqual(templateText(TemplateVersion(version: "v13", current: false)), "template v13")
        XCTAssertNil(templateText(TemplateVersion(version: "v15", current: true)))
        XCTAssertNil(templateText(TemplateVersion(version: "v13", current: nil)))
        XCTAssertNil(templateText(nil))
    }

    func testStandFreshness() {
        func stand(_ ref: String?, behind: Int = 0, ahead: Int = 0) -> Stand {
            Stand(name: "s", state: "running", url: nil, ref: ref, behind: behind, ahead: ahead)
        }
        XCTAssertEqual(standFreshness(stand("main")), "on main")
        XCTAssertEqual(standFreshness(stand("main", behind: 3)), "3 behind main")
        XCTAssertEqual(standFreshness(stand("dev-session", behind: 1, ahead: 2)), "dev-session · +2 to main · 1 behind")
        XCTAssertNil(standFreshness(stand(nil)))
    }
    func testOrderedProjects() {
        let old = project("old", lastWorkedAt: now.addingTimeInterval(-7200))
        let never = project("never")
        let recent = project("recent", lastWorkedAt: now.addingTimeInterval(-60))
        let busy = project("busy", working: true)
        let waiting = project("waiting", waitingQuota: true)
        let f = feed([old, never, waiting, recent, busy], at: now)
        XCTAssertEqual(orderedProjects(f).map(\.name), ["waiting", "busy", "recent", "old", "never"])
    }

    func testScheduledLines() {
        let failed = Job(name: "feed", schedule: "every 15min", result: "failed")
        let off = Job(name: "watch", enabled: false)
        let ok = Job(name: "janitor", installed: true, enabled: true, result: "ok")
        let s = Scheduled(server: [failed, off, ok], cloud: .init(checkedAt: nil, routines: [
            Routine(id: "a", name: "scout", enabled: true, result: "failed"),
            Routine(id: "b", name: "digest", enabled: false, result: "failed"),
        ]))
        XCTAssertEqual(failingJobs(s).map(\.name), ["feed", "watch"])
        XCTAssertEqual(failingRoutines(s).map(\.name), ["scout"])
        XCTAssertEqual(jobText(failed, now: now), "every 15min · failed")
        XCTAssertEqual(jobSymbol(off), "exclamationmark.triangle.fill")
        XCTAssertEqual(jobSymbol(ok), "checkmark.circle.fill")
        XCTAssertEqual(routineText(Routine(id: "b", name: "digest", enabled: false), now: now), "off")
        XCTAssertEqual(routineText(Routine(id: "c", name: "ok one", enabled: true, result: "ok"), now: now), "")
    }
    func testBrokerAndCodexSessionDecode() throws {
        let json = #"{"version":2,"generated_at":"2026-11-14T10:00:00Z","quota":null,"broker":{"dead":1,"roles":[{"role":"dark-factory/dev","agent":"codex","held":true,"waiting":1,"not_done":2,"dead":1,"holder":{"thread_id":"019b-held"}},{"role":"dark-factory/desk","agent":"claude","held":false,"waiting":0},{"role":"shop/dev","agent":"claude","held":true,"waiting":0}]},"projects":[{"name":"dark.factory","working":true,"agents":2,"waiting_quota":false,"queue_ready":0,"last_worked_at":null,"session_url":"https://claude.ai/code/session_01x","busy_sessions":1,"oncall":{"installed":false,"running":false,"last_message_at":null},"watchdog":{"installed":false,"ok":false},"codex":{"working":true,"last_worked_at":"2026-11-14T09:58:00Z","session":{"thread_id":"019a-thread","cwd":"/srv/df","working":true,"last_at":"2026-11-14T09:58:00Z"}}},{"name":"shop","slug":"shop","working":false,"agents":0,"waiting_quota":false,"queue_ready":0,"last_worked_at":null,"session_url":null,"oncall":{"installed":false,"running":false,"last_message_at":null},"watchdog":{"installed":false,"ok":false},"codex":{"working":false,"session":null}}]}"#
        let f = try Feed.decode(Data(json.utf8))
        let df = f.projects[0], shop = f.projects[1]
        XCTAssertEqual(df.roleSlug, "dark-factory")
        XCTAssertEqual(f.roles(of: df).map(\.name), ["dev", "desk"])
        XCTAssertEqual(f.roles(of: shop).map(\.role), ["shop/dev"])
        let dev = f.roles(of: df)[0]
        XCTAssertEqual(dev.notDone, 2)
        XCTAssertEqual(roleText(dev), "Codex session · 1 waiting · 1 dead")
        XCTAssertEqual(roleText(f.roles(of: df)[1]), "free")
        XCTAssertEqual(df.codex?.session?.resumeCommand, "codex resume 019a-thread")
        XCTAssertEqual(df.codex?.session?.desktopLink, URL(string: "codex://threads/019a-thread"))
        XCTAssertNil(shop.codex?.session)
        XCTAssertEqual(agentTags(df), ["Claude", "Codex"])
        XCTAssertEqual(agentTags(shop), [])

        let facts = agentFacts(df, now: f.generatedAt)
        XCTAssertEqual(facts.map(\.id), ["claude", "codex"])
        XCTAssertEqual(facts[0].subagents, 2)
        XCTAssertEqual(facts[0].value, "working")
        XCTAssertEqual(facts[0].action, .open(URL(string: "https://claude.ai/code/session_01x")!))
        XCTAssertEqual(facts[1].action, .codex(URL(string: "codex://threads/019a-thread"), command: "codex resume 019a-thread"))
        XCTAssertEqual(agentFacts(shop, now: f.generatedAt).map(\.id), ["codex"])
        XCTAssertNil(agentFacts(shop, now: f.generatedAt)[0].action)

        let roles = roleFacts(df, feed: f)
        XCTAssertEqual(roles.map(\.title), ["dev", "desk"])
        XCTAssertEqual(roles[0].action, .codex(URL(string: "codex://threads/019b-held"), command: "codex resume 019b-held"))
        XCTAssertEqual(roles[0].tone, .bad)
        XCTAssertNil(roles[1].action)  // free
        XCTAssertNil(roleFacts(shop, feed: f)[0].action)  // held, but the server names no session: no guess
        XCTAssertEqual(rolesSummary(f.roles(of: df)), "2 · 1 held")
    }

    func testQuotaGroupsAndAgentColors() throws {
        let f = try Feed.decode(Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: "status-codex",
                                                                                         withExtension: "json"))))
        let groups = quotaGroups(f)
        XCTAssertEqual(groups.map(\.title), ["Claude", "Codex"])
        XCTAssertEqual(groups[0].gauges.map(\.short), ["5h", "7d"])
        XCTAssertEqual(groups[1].gauges.map(\.long), ["30-day"])
        XCTAssertEqual(groups[1].gauges.map(\.agent), ["codex"])
        XCTAssertEqual(agentTint("Claude"), agentTint("claude"))
        XCTAssertEqual(agentTint("kimi"), agentTint("Kimi"))  // stable for a new agent
        XCTAssertNotEqual(agentTint("kimi"), .red)
        XCTAssertEqual(agentGlyph("Claude"), "sparkle")
        XCTAssertEqual(agentGlyph("codex"), "chevron.left.forwardslash.chevron.right")
        XCTAssertNil(agentGlyph("kimi"))  // a new agent gets its letter
        XCTAssertEqual(quotaTint(agent: "codex", pct: 85, blocked: false), .red)
        XCTAssertEqual(quotaTint(agent: "codex", pct: 10, blocked: false), .teal)
    }

    func testRoleSlug() {
        XCTAssertEqual(project("dark.factory").roleSlug, "dark-factory")
        XCTAssertEqual(project("My Shop_2").roleSlug, "my-shop-2")
        XCTAssertEqual(project("...").roleSlug, "project")
    }

    func testClaudeSessionText() {
        XCTAssertNil(claudeSessionText(project()))
        XCTAssertEqual(claudeSessionText(project(sessions: 0)), "idle · no link")
        XCTAssertEqual(claudeSessionText(project(sessionUrl: "https://claude.ai/code/session_1")), "open in Claude")
        XCTAssertEqual(claudeSessionText(project(sessionUrl: "https://claude.ai/code/session_1", sessions: 2)), "working")
    }

}

final class OpenTargetTests: XCTestCase {
    func testProjectLinkRoundTrips() {
        XCTAssertEqual(projectLink("dark.factory").absoluteString, "factorybar://project/dark.factory")
        XCTAssertEqual(projectName(in: projectLink("my project")), "my project")
        XCTAssertNil(projectName(in: URL(string: "factorybar://project")!))
        XCTAssertNil(projectName(in: URL(string: "https://claude.ai/code/session_01x")!))
    }

    func testSessionLinkOpensInTheDesktopApp() {
        let link = URL(string: "https://claude.ai/code/session_01AbC")!
        XCTAssertEqual(openTarget(link, desktopAppInstalled: true), URL(string: "claude://code/session_01AbC"))
        XCTAssertEqual(openTarget(URL(string: "https://claude.ai/code/cse_01x")!, desktopAppInstalled: true),
                       URL(string: "claude://code/cse_01x"))
    }

    func testWithoutTheDesktopAppTheLinkStaysHttps() {
        let link = URL(string: "https://claude.ai/code/session_01AbC")!
        XCTAssertEqual(openTarget(link, desktopAppInstalled: false), link)
    }

    func testEnvironmentLinkStaysHttps() {
        let link = URL(string: "https://claude.ai/code?environment=env_01x")!
        XCTAssertEqual(openTarget(link, desktopAppInstalled: true), link)
    }

    func testACodexThreadIdThatIsNotOneLeadsNowhere() {
        let good = ProjectStatus.CodexSession(threadId: "019a-thread_2")
        XCTAssertTrue(good.hasValidThread)
        for bad in ["", "019a; rm -rf ~", "a b", "../x", "x?y=1", "тред", String(repeating: "a", count: 129)] {
            XCTAssertFalse(ProjectStatus.CodexSession(threadId: bad).hasValidThread, bad)
        }
        let role = Broker.Role(role: "p/dev", agent: "codex", held: true, waiting: 0, holder: .init(threadId: "x; reboot"))
        XCTAssertNil(roleSession(role))
    }

    func testFeedURLTakesACapitalizedScheme() {
        XCTAssertEqual(validFeedURL("Http://100.1.2.3:8765/status.json")?.absoluteString, "http://100.1.2.3:8765/status.json")
        XCTAssertEqual(validFeedURL(" https://h.ts.net:8443/status.json ")?.absoluteString, "https://h.ts.net:8443/status.json")
        XCTAssertNil(validFeedURL("ftp://h/status.json"))
        XCTAssertNil(validFeedURL("status.json"))
    }

    func testAWidgetsOwnFeedWinsOverTheBuilds() {
        let mine = chooseFeed(url: "https://mine.ts.net/status.json", token: " t1 ",
                              builtInURL: "https://built.ts.net/status.json", builtInToken: "t2")
        XCTAssertEqual(mine?.url.host, "mine.ts.net")
        XCTAssertEqual(mine?.token, "t1")
    }

    func testThePlaceholderFallsBackToTheBuildsFeed() {
        let built = chooseFeed(url: "http://100.x.y.z:8765/status.json", token: "",
                               builtInURL: "https://built.ts.net/status.json", builtInToken: "t2")
        XCTAssertEqual(built?.url.host, "built.ts.net")
        XCTAssertEqual(built?.token, "t2")
        XCTAssertNil(chooseFeed(url: "http://100.x.y.z:8765/status.json", token: "", builtInURL: nil, builtInToken: nil))
    }

}
