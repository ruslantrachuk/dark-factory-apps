import Foundation

/// What the widget gallery shows before the widget has a feed URL: a factory at work, so the preview shows the
/// widget's real layout rather than "No data".
func sampleFeed(now: Date) -> Feed? {
    let iso = ISO8601DateFormatter()
    func at(_ minutes: Double) -> String { iso.string(from: now.addingTimeInterval(minutes * 60)) }
    let json = """
    {"version": 2, "generated_at": "\(at(0))", "full_at": "\(at(-2))",
     "quota": {"five_hour": 42, "seven_day": 27, "no_new_work": false, "resets_at": null, "as_of": "\(at(-1))",
               "resets": {"five_hour": "\(at(134))", "seven_day": "\(at(4500))"}},
     "projects": [
      {"name": "storefront", "working": true, "agents": 2, "waiting_quota": false, "queue_ready": 4,
       "last_worked_at": "\(at(0))", "session_url": null, "busy_sessions": 1,
       "oncall": {"installed": true, "running": true, "last_message_at": null}, "watchdog": {"installed": true, "ok": true}},
      {"name": "billing-api", "working": true, "agents": 1, "waiting_quota": false, "queue_ready": 1,
       "last_worked_at": "\(at(0))", "session_url": null, "busy_sessions": 1,
       "oncall": {"installed": false, "running": false, "last_message_at": null}, "watchdog": {"installed": true, "ok": true}},
      {"name": "docs-site", "working": false, "agents": 0, "waiting_quota": false, "queue_ready": 0,
       "last_worked_at": "\(at(-95))", "session_url": null,
       "oncall": {"installed": false, "running": false, "last_message_at": null}, "watchdog": {"installed": true, "ok": true}},
      {"name": "mobile-app", "working": false, "agents": 0, "waiting_quota": false, "queue_ready": 0,
       "last_worked_at": "\(at(-1500))", "session_url": null,
       "oncall": {"installed": false, "running": false, "last_message_at": null}, "watchdog": {"installed": false, "ok": false}}
     ]}
    """
    return try? Feed.decode(Data(json.utf8))
}
