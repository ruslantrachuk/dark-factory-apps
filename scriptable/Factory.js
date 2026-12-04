// Factory — a factory status widget for Scriptable (iOS).
// Reads the status.json that `fleet.py serve` publishes (over Tailscale or through Funnel). Read-only.
// The feed address and token live in the phone's Keychain, not in the script (the script is in git): on the first run
// in the app the script asks for them. The widget parameter (long press → "Edit Widget" → Parameter) overrides the address.
// Two layers: a project row in the widget; a tap on it opens a screen with accordions in Scriptable.

const STALE_MIN = 45 // the server's heavy update is older than this: no data

const C = {
  green: new Color("#2ea043"), orange: new Color("#d29922"), grey: Color.gray(),
  red: new Color("#da3633"), text: Color.dynamic(new Color("#1f2328"), new Color("#e6edf3")),
  dim: Color.dynamic(new Color("#656d76"), new Color("#8b949e")),
  bg: Color.dynamic(new Color("#ffffff"), new Color("#0d1117")),
}

// The feed address (…/status.json) and its token (FLEET_FEED_TOKEN on the server).
const URL_KEY = "factory-feed-url", TOKEN_KEY = "factory-feed-token"

const stored = key => (Keychain.contains(key) ? Keychain.get(key) : "")
const storedToken = () => stored(TOKEN_KEY)

function keep(key, value) {
  value ? Keychain.set(key, value) : Keychain.contains(key) && Keychain.remove(key)
}

// Ask for the address and token (in the app only: a widget has no dialogs). An empty token means no token.
async function askSettings(reason) {
  const a = new Alert()
  a.title = "Connect to the factory"
  a.message = reason + "\nAddress: …/status.json (Funnel: tailscale funnel status on the server); token: FLEET_FEED_TOKEN."
  a.addTextField("https://…/status.json", stored(URL_KEY))
  a.addSecureTextField("token", "")
  a.addAction("Save")
  a.addCancelAction("Cancel")
  if (await a.present() === -1) return false
  keep(URL_KEY, a.textFieldValue(0).trim())
  const t = a.textFieldValue(1).trim()
  if (t || !storedToken()) keep(TOKEN_KEY, t) // an empty field does not erase the saved token
  return true
}

class Unauthorized extends Error {}
class InsecureToken extends Error {}

// The token goes over https anywhere, and over plain http only to this device, a private LAN, a .local name or a
// Tailscale address (100.64/10); the same rule as the native apps.
function tokenTravelsSafely(url) {
  const m = /^(https?):\/\/(\[[^\]]+\]|[^/:?#]+)/i.exec(url)
  if (!m) return false
  if (m[1].toLowerCase() === "https") return true
  const host = m[2].toLowerCase().replace(/^\[|\]$/g, "")
  if (host === "localhost" || host.endsWith(".local") || host === "::1") return true
  const o = host.split(".")
  if (o.length !== 4 || !o.every(x => /^\d{1,3}$/.test(x) && +x <= 255)) return false
  const [a, b] = o.map(Number)
  return a === 127 || a === 10 || (a === 192 && b === 168) || (a === 169 && b === 254) ||
    (a === 172 && b >= 16 && b <= 31) || (a === 100 && b >= 64 && b <= 127)
}

async function load(url) {
  const r = new Request(url)
  r.timeoutInterval = 10
  const token = storedToken()
  if (token && !tokenTravelsSafely(url)) throw new InsecureToken()
  if (token) r.headers = { Authorization: "Bearer " + token }
  const text = await r.loadString()
  if (r.response && r.response.statusCode === 401) throw new Unauthorized()
  return JSON.parse(text)
}

function hhmm(iso) {
  if (!iso) return "—"
  const d = new Date(iso), now = new Date()
  const f = new DateFormatter()
  f.dateFormat = d.toDateString() === now.toDateString() ? "HH:mm" : "d MMM HH:mm"
  return f.string(d)
}

function minutesAgo(iso) { return iso ? (Date.now() - new Date(iso).getTime()) / 60000 : Infinity }

// "1h 20m", "5d 6h": time until the quota window resets.
function resetIn(iso) {
  if (!iso) return "—"
  const m = Math.max(0, Math.round(-minutesAgo(iso)))
  if (m >= 1440) return `${Math.floor(m / 1440)}d ${Math.floor(m % 1440 / 60)}h`
  return m >= 60 ? `${Math.floor(m / 60)}h ${m % 60}m` : `${m}m`
}

// 1 task, 2 tasks.
function plural(n, one, many) {
  return `${n} ${n === 1 ? one : many}`
}
const tasks = n => plural(n, "task", "tasks")

// "1 session · 3 agents": what is working in the project; zero counts are left out.
function crew(p) {
  const parts = []
  if (p.busy_sessions) parts.push(plural(p.busy_sessions, "session", "sessions"))
  if (p.agents) parts.push(plural(p.agents, "agent", "agents"))
  return parts.join(" · ")
}

// How current a stand is: "on main", "3 behind main", "ui/x · +13 ahead of main".
function freshness(s) {
  if (s.ref === "main" && !s.ahead) return s.behind ? `${s.behind} behind main` : "on main"
  if (!s.ref) return "—"
  return [s.ref, s.ahead ? `+${s.ahead} ahead of main` : "", s.behind ? `${s.behind} behind` : ""].filter(x => x).join(" · ")
}

// A row's state: dot color and text.
function row(p) {
  const ready = p.queue_ready || 0
  const tail = ready ? ` · ${ready} queued` : ""
  if (p.error) return { color: C.red, text: "error: " + p.error }
  if (p.working) {
    const c = crew(p)
    return { color: C.green, text: "Working" + (c ? " · " + c : "") + tail }
  }
  if (p.waiting_quota) return { color: C.orange, text: "Waiting for quota" + tail }
  if (ready) return { color: C.orange, text: `Idle, ${ready} queued` }
  return { color: C.grey, text: "Idle · last worked " + hhmm(p.last_worked_at) }
}

// Larger on big widgets; a long line shrinks instead of being cut off.
const SCALE = { small: 1.3, medium: 1.25, large: 1.5, extraLarge: 1.75 }[config.widgetFamily || "large"] || 1

function addText(stack, s, size, color, weight) {
  const t = stack.addText(s)
  const px = size * SCALE
  t.font = weight === "bold" ? Font.semiboldSystemFont(px) : Font.systemFont(px)
  t.textColor = color
  t.lineLimit = 1
  t.minimumScaleFactor = 0.7
  return t
}

// An SF Symbols icon in the state's color.
function addIcon(stack, name, color, size) {
  const sym = SFSymbol.named(name)
  if (!sym) return
  sym.applyFont(Font.systemFont(size * SCALE))
  const img = stack.addImage(sym.image)
  img.tintColor = color
  img.imageSize = new Size(size * SCALE, size * SCALE)
}

// Icons on the right: stand, On-call, watchdog. Green: running, pale: stopped, no icon: the project does not have the module.
function moduleIcons(stack, p) {
  const stands = p.stands || []
  const icons = []
  if (stands.length) icons.push(["display", stands.some(s => s.state === "running") ? C.green : C.dim])
  if (p.oncall && p.oncall.installed) icons.push(["person.bubble", p.oncall.running ? C.green : C.dim])
  // The watchdog runs but its channel to the On-call or its own check is in trouble: orange.
  if (p.watchdog && p.watchdog.installed) icons.push(["checkmark.shield.fill",
    p.watchdog.ok ? C.green : (p.watchdog.running ? C.orange : C.dim)])
  icons.forEach(([name, color], i) => {
    if (i) stack.addSpacer(4)
    addIcon(stack, name, color, 12)
  })
}

// A tap on a row: this same script in the app, on the project's screen; a tap on "Factory": on the factory screen.
function detailsUrl(p) {
  return URLScheme.forRunningScript() + "?project=" + encodeURIComponent(p.name)
}
const factoryUrl = () => URLScheme.forRunningScript() + "?factory=1"

// ---------- scheduled jobs ----------

const JOB_NAMES = {
  janitor: "Janitor", watch: "Watcher", feed: "Feed", routines: "Cloud check",
  stand: "Stand", "desk-watch": "On-call guard",
}
const DAYS = { Mon: "Mon", Tue: "Tue", Wed: "Wed", Thu: "Thu", Fri: "Fri", Sat: "Sat", Sun: "Sun" }

// "daily", "Mon", "every 15 min": how often, without the time; the "next" label shows the time in local time.
function cadence(schedule) {
  if (!schedule) return ""
  const every = schedule.match(/^every (\S+)/)
  if (every) return every[1] === "1min" ? "every minute" : "every " + every[1].replace("min", " min")
  const cron = schedule.replace(/^CRON_TZ=\S+\s+/, "").split(/\s+/)
  if (cron.length === 5) return cron[4] === "*" ? "daily" : cron[4] === "1" ? "Mon" : "scheduled"
  const day = schedule.split(" ")[0]
  return day.startsWith("*-") ? "daily" : DAYS[day] || "scheduled"
}

// A job row: title, caption and color. For a cloud job: ☁️ and a link to the last run's session.
function jobRow(j, cloud) {
  const title = cloud ? j.name : JOB_NAMES[j.name] || j.title || j.name
  if (!cloud && !j.installed) return { title, text: "not installed", color: C.red }
  if (!j.enabled) return { title, text: "off", color: C.dim }
  // Short, as in the Mac menu: the mark on the left shows the outcome; here, how often or when next.
  const frequent = (j.schedule || "").startsWith("every")
  const parts = [frequent || !j.next_at ? cadence(j.schedule) : "next " + hhmm(j.next_at)]
  if (j.result === "running") parts.push("running")
  else if (j.result === "failed") parts.push("failed " + hhmm(j.last_at))
  return { title, text: parts.filter(x => x).join(" · "), color: j.result === "failed" ? C.red : j.result === "ok" ? C.green : C.dim,
    url: cloud && isClaude(j.session_url) ? j.session_url : null }
}

// What in the factory's schedule needs attention: failed or not installed. A disabled cloud routine is not a problem (it was turned off).
function troubles(feed) {
  const s = feed.scheduled || {}
  const server = (s.server || []).filter(j => !j.installed || !j.enabled || j.result === "failed")
  const cloud = ((s.cloud || {}).routines || []).filter(r => r.enabled && r.result === "failed")
  return server.length + cloud.length
}

function header(w, feed, family) {
  const h = w.addStack()
  h.centerAlignContent()
  h.url = factoryUrl()
  const working = feed.projects.filter(p => p.working).length
  addText(h, "Factory", 16, C.text, "bold")
  if (troubles(feed)) {
    h.addSpacer(6)
    addIcon(h, "exclamationmark.triangle.fill", C.orange, 13)
  }
  h.addSpacer()
  const q = feed.quota
  if (q) {
    const hot = q.no_new_work || q.five_hour >= 80 || q.seven_day >= 90
    addText(h, family === "small" ? `${q.five_hour}% · ${q.seven_day}%` : `5h ${q.five_hour}% · 7d ${q.seven_day}%`,
      13, hot ? C.orange : C.dim)
    const r = q.resets || {}
    if (family !== "small" && (r.five_hour || r.seven_day)) {
      const line = w.addStack()
      line.addSpacer()
      addText(line, `resets: 5h in ${resetIn(r.five_hour)} · 7d in ${resetIn(r.seven_day)}`, 10, C.dim)
    }
  }
  return working
}

// Lock screen: one or two lines, no color.
function buildAccessory(feed, family) {
  const w = new ListWidget()
  const working = feed.projects.filter(p => p.working).map(p => p.name)
  const idle = feed.projects.filter(p => !p.working && !p.waiting_quota && p.queue_ready).length
  const q = feed.quota ? `${feed.quota.five_hour}%·${feed.quota.seven_day}%` : ""
  if (family === "accessoryCircular") {
    addText(w, String(working.length), 22, Color.white(), "bold").centerAlignText()
    addText(w, q.split("·")[0], 10, Color.white()).centerAlignText()
  } else if (family === "accessoryInline") {
    addText(w, `⚙︎ ${working.length} working · ${q}`, 12, Color.white())
  } else {
    addText(w, `Factory · ${q}`, 13, Color.white(), "bold")
    addText(w, working.length ? "Working: " + working.join(", ") : "Nobody working", 12, Color.white())
    if (idle) addText(w, `Idle with queued tasks: ${idle}`, 12, Color.white())
  }
  w.refreshAfterDate = new Date(Date.now() + 15 * 60000)
  return w
}

function build(feed, family) {
  if (family.startsWith("accessory")) return buildAccessory(feed, family)
  const w = new ListWidget()
  w.backgroundColor = C.bg
  w.setPadding(14, 16, 14, 16)
  w.refreshAfterDate = new Date(Date.now() + 15 * 60000)

  const working = header(w, feed, family)
  w.addSpacer(10)

  const order = p => (p.working ? 0 : p.waiting_quota || p.queue_ready ? 1 : 2)
  const projects = [...feed.projects].sort((a, b) => order(a) - order(b))

  if (family === "small") {
    w.url = factoryUrl() // a small widget has a single tap area: the whole widget
    const agents = projects.reduce((n, p) => n + (p.agents || 0), 0)
    addText(w, working ? `Working: ${working}` + (agents ? ` · agents ${agents}` : "") : "Nobody working", 18,
      working ? C.green : C.dim, "bold")
    const idle = projects.filter(p => !p.working && !p.waiting_quota && p.queue_ready)
    if (idle.length) addText(w, `Idle with queued tasks: ${idle.length}`, 13, C.orange)
    w.addSpacer()
  } else {
    // Medium: one line per project; large and iPad: the name big, the status on the line below.
    const twoLine = family !== "medium"
    const max = family === "medium" ? 3 : family === "large" ? 5 : 8
    for (const p of projects.slice(0, max)) {
      const r = row(p)
      const s = w.addStack()
      s.centerAlignContent()
      s.url = detailsUrl(p)
      const dot = s.addText("●")
      dot.font = Font.systemFont(14 * SCALE)
      dot.textColor = r.color
      s.addSpacer(8)
      const body = twoLine ? s.addStack() : s
      if (twoLine) body.layoutVertically()
      addText(body, p.name, 15, C.text, "bold")
      if (!twoLine) body.addSpacer(8)
      addText(body, r.text, 13, twoLine ? r.color === C.grey ? C.dim : r.color : C.dim)
      s.addSpacer()
      moduleIcons(s, p)
      w.addSpacer(twoLine ? 8 : 5)
    }
    if (projects.length > max) addText(w, `${projects.length - max} more`, 11, C.dim)
    w.addSpacer()
  }
  addText(w, "Updated " + hhmm(feed.generated_at), 10, C.dim)
  return w
}

function noData(reason) {
  const w = new ListWidget()
  w.backgroundColor = C.bg
  w.refreshAfterDate = new Date(Date.now() + 15 * 60000)
  addText(w, "Factory ?", 15, C.red, "bold")
  w.addSpacer(4)
  addText(w, reason, 11, C.dim)
  return w
}

// ---------- second layer: accordion contents ----------

const isClaude = u => typeof u === "string" && u.startsWith("https://claude.ai/")
const isHttps = u => typeof u === "string" && u.startsWith("https://")

const CARD = Color.dynamic(new Color("#f6f8fa"), new Color("#161b22")) // background of the unfolded content

const BLUE = new Color("#2f81f7")

// A mark cell: colored text. SF Symbols icons in a table are not recolored (in the dark theme they are black on black).
function markCell(r, text, color, weight, size) {
  const c = r.addText(text)
  c.widthWeight = weight
  c.centerAligned()
  c.titleFont = Font.systemFont(size || 13)
  c.titleColor = color || C.dim
  return c
}

// A state mark by the caption's color: ✓ ok, ✕ failed, ! attention, · plain info. An explicit mark (up to 2 characters) is used as is.
function mark(color, given) {
  if (given && given.length <= 2) return given
  return color === C.green ? "✓" : color === C.red ? "✕" : color === C.orange ? "!" : "·"
}

// A row of the unfolded content, as in the Mac menu: mark · name · small caption on the same line · ↗ for a link.
function detailRow(table, title, subtitle, url, color, icon) {
  const r = new UITableRow()
  r.backgroundColor = CARD
  r.height = 34
  r.cellSpacing = 6
  markCell(r, mark(color, icon), color, 7)
  const name = r.addText(title)
  name.widthWeight = 33
  name.titleFont = Font.mediumSystemFont(14)
  name.titleColor = C.text
  const sub = r.addText(subtitle || "")
  sub.widthWeight = 53
  sub.titleFont = Font.systemFont(12)
  sub.titleColor = color === C.green ? C.dim : color || C.dim
  markCell(r, url ? "↗" : "", BLUE, 7)
  if (url) {
    r.onSelect = () => Safari.open(url)
    r.dismissOnSelect = false
  }
  table.addRow(r)
}

// A group heading inside the unfolded content: small, pale, indented to clear the mark.
function section(table, title) {
  const r = new UITableRow()
  r.backgroundColor = CARD
  r.height = 24
  r.cellSpacing = 6
  markCell(r, "", null, 7)
  const c = r.addText(title)
  c.widthWeight = 93
  c.titleFont = Font.semiboldSystemFont(10)
  c.titleColor = C.dim
  table.addRow(r)
}

// A job's mark: ✓ passed, ✕ failed, ↻ running, ◷ not run yet, ○ off or not installed; a cloud job: ☁︎.
function jobMark(j, cloud) {
  if (!cloud && !j.installed) return "✕"
  if (!j.enabled) return "○"
  if (j.result === "failed") return "✕"
  if (j.result === "running") return "↻"
  if (cloud) return "☁︎"
  return j.result === "ok" ? "✓" : "◷"
}

// An unfolded project: session, stands, modules, timers.
function projectRows(t, p) {
  detailRow(t, "Session", isClaude(p.session_url) ? "open in Claude" : "no live session",
    isClaude(p.session_url) ? p.session_url : null, null, "terminal")

  const stands = p.stands || []
  if (stands.length) {
    section(t, "STANDS")
    for (const s of stands) {
      const up = s.state === "running"
      detailRow(t, `${s.name} · ${up ? "running" : "stopped"}`,
        freshness(s) + (s.sha ? ` · ${s.sha.slice(0, 8)}` : ""), up && isHttps(s.url) ? s.url : null,
        up ? C.green : C.dim, "display")
    }
  }

  section(t, "MODULES")
  const oc = p.oncall || {}
  if (oc.installed) {
    const said = oc.last_message_at ? ` · last message ${hhmm(oc.last_message_at)}` : ""
    detailRow(t, "On-call", (oc.running ? "running" : "not running") + said,
      isClaude(oc.session_url) ? oc.session_url : null, oc.running ? C.green : C.dim, "person.bubble")
  } else detailRow(t, "On-call", "not installed", null, null, "person.bubble")
  const wd = p.watchdog || {}
  // An old server sends only ok; a new one also sends running (the watchdog itself), channel (events reach the On-call),
  // problems and last_delivery (where the last event went).
  const wdRunning = wd.running ?? wd.ok
  detailRow(t, "Watchdog", wd.installed ? (wdRunning ? "on" : "silent") : "not installed", null,
    wd.installed && wdRunning ? C.green : C.dim, "checkmark.shield")
  if (wd.installed && wd.channel !== undefined) {
    const where = { channel: "to the On-call", direct: "straight to the group", dropped: "lost", failed: "lost" }
    const last = wd.last_delivery
      ? ` · last ${where[wd.last_delivery.to] || wd.last_delivery.to}${wd.last_delivery.at ? " at " + hhmm(wd.last_delivery.at) : ""}`
      : ""
    detailRow(t, "Channel to the On-call", (wd.channel ? "ok" : "broken") + last, null,
      wd.channel ? C.green : C.orange, "arrow.right.circle")
  }
  // The project's own checks (status.d/<name>.sh on the server): "support: no poll yet" becomes a "Support" row.
  for (const line of wd.own || []) {
    const [check, ...rest] = line.split(": ")
    detailRow(t, check.charAt(0).toUpperCase() + check.slice(1), rest.join(": ") || line, null, C.orange,
      "exclamationmark.circle")
  }
  detailRow(t, "Queue", p.queue_ready ? `${tasks(p.queue_ready)} ready` : "empty",
    null, p.queue_ready ? C.orange : null, "tray")

  const jobs = p.scheduled || []
  if (jobs.length) {
    section(t, "SCHEDULED")
    for (const j of jobs) {
      const r = jobRow(j, false)
      detailRow(t, r.title, r.text, null, r.color, jobMark(j, false))
    }
  }
}

// The unfolded factory: scheduled jobs, cloud jobs, quota.
function factoryRows(t, feed) {
  const s = feed.scheduled || {}
  section(t, "SCHEDULED")
  if (!s.server) detailRow(t, "Server jobs", "the server does not report them; update the factory on the server", null, null, "clock")
  for (const j of s.server || []) {
    const r = jobRow(j, false)
    detailRow(t, r.title, r.text, null, r.color, jobMark(j, false))
  }
  const cloud = s.cloud
  section(t, "IN THE CLOUD")
  if (!cloud) detailRow(t, "Cloud jobs", "not checked yet", null, null, "cloud")
  else {
    for (const j of cloud.routines) {
      const r = jobRow(j, true)
      detailRow(t, r.title, r.text, r.url, r.color, jobMark(j, true))
    }
    detailRow(t, "Checked", hhmm(cloud.checked_at), null, null, "arrow.clockwise")
  }

  const q = feed.quota
  section(t, "QUOTA")
  if (!q) detailRow(t, "Quota", "no fresh data", null, null, "gauge")
  else {
    const r = q.resets || {}
    const hot = v => (v ? C.orange : C.dim)
    detailRow(t, `5h ${q.five_hour}%`, `resets in ${resetIn(r.five_hour)}`, null, hot(q.five_hour >= 80), "gauge")
    detailRow(t, `7d ${q.seven_day}%`, `resets in ${resetIn(r.seven_day)}`, null, hot(q.seven_day >= 90), "calendar")
    if (q.no_new_work) detailRow(t, "New work paused", "quota near the limit", null, C.orange, "pause.circle")
  }
}

// ---------- second layer: one screen with accordions ----------

const FACTORY_KEY = "\u0000factory" // the factory accordion's key: cannot match a project name

// An accordion row: colored dot · name and state · chevron (down: unfolded); a tap toggles it
// and the screen redraws in place.
function foldRow(t, key, title, subtitle, color, open, redraw) {
  const r = new UITableRow()
  r.height = 40
  r.cellSpacing = 6
  markCell(r, "●", color || C.grey, 7, 11)
  const name = r.addText(title)
  name.widthWeight = 33
  name.titleFont = Font.semiboldSystemFont(15)
  name.titleColor = C.text
  const sub = r.addText(subtitle || "")
  sub.widthWeight = 53
  sub.titleFont = Font.systemFont(12)
  sub.titleColor = color === C.grey || color === C.green ? C.dim : color || C.dim
  markCell(r, open.has(key) ? "⌄" : "›", C.dim, 7, 15)
  r.onSelect = () => {
    open.has(key) ? open.delete(key) : open.add(key)
    redraw()
  }
  r.dismissOnSelect = false
  t.addRow(r)
}

// The factory and each project are accordions; `first` is unfolded at once (the one tapped in the widget).
async function presentAll(feed, first) {
  const t = new UITable()
  t.showSeparators = true
  const open = new Set(first ? [first] : [])
  const redraw = () => {
    t.removeAllRows()
    const bad = troubles(feed)
    const q = feed.quota ? `5h ${feed.quota.five_hour}% · 7d ${feed.quota.seven_day}%` : ""
    foldRow(t, FACTORY_KEY, "Factory", [bad ? `⚠ ${bad}` : "", q].filter(x => x).join(" · "),
      bad ? C.orange : C.green, open, redraw)
    if (open.has(FACTORY_KEY)) factoryRows(t, feed)
    for (const p of feed.projects) {
      const r = row(p)
      foldRow(t, p.name, p.name, r.text, r.color, open, redraw)
      if (open.has(p.name)) projectRows(t, p)
    }
    t.reload()
  }
  redraw()
  await t.present()
}

const feedUrl = () => (args.widgetParameter || "").trim() || stored(URL_KEY)
const project = (args.queryParameters || {}).project
const factory = (args.queryParameters || {}).factory
let feed = null, widget
for (let attempt = 0; attempt < 2 && !feed; attempt++) {
  // in the app: ask and try again; in the widget: say to run the script
  const ask = async reason => !config.runsInWidget && attempt === 0 && await askSettings(reason)
  const url = feedUrl()
  if (!url) {
    widget = noData("no feed address; run the script in Scriptable")
    if (await ask("The feed address is not set yet.")) continue
    break
  }
  try {
    feed = await load(url)
  } catch (e) {
    const denied = e instanceof Unauthorized, insecure = e instanceof InsecureToken
    widget = noData(insecure ? "token needs https; run the script in Scriptable"
      : !denied ? "no connection to the server"
      : storedToken() ? "token rejected; run the script in Scriptable" : "token needed; run the script in Scriptable")
    if (await ask(insecure ? "The token is sent only over https, or over http to a private or Tailscale IP."
      : !denied ? "No connection at this address." : storedToken() ? "The server rejected the token." : "The server asks for a token.")) continue
    break
  }
}
if (feed) widget = minutesAgo(feed.full_at) > STALE_MIN
  ? noData("server not updated since " + hhmm(feed.full_at))
  : build(feed, config.widgetFamily || "large")

if (config.runsInWidget) Script.setWidget(widget)
else if (feed) await presentAll(feed, project || (factory ? FACTORY_KEY : null))
else await widget.presentLarge()
Script.complete()
