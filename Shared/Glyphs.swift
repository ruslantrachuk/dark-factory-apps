import SwiftUI
#if os(macOS)
import AppKit
typealias PlatformColor = NSColor
#else
import UIKit
typealias PlatformColor = UIColor
#endif

/// Colors of the agreed sketch, light and dark.
enum Palette {
    static let ok = dynamic(0x2F9E5B, 0x45C27A)
    static let warn = dynamic(0xC98A12, 0xE2A93A)
    static let quota = dynamic(0xE06A1B, 0xF5893A)
    static let off = dynamic(0xB9C0C9, 0x4A5361)
    static let bad = dynamic(0xC94A3A, 0xE46B5B)
    static let accent = dynamic(0x3B6FD8, 0x7AA2F0)
    static let mute = dynamic(0x6A7686, 0x98A3B2)
    static let faint = dynamic(0xA4ADB8, 0x5F6A78)
    static let line = dynamic(PlatformColor(red: 30 / 255, green: 40 / 255, blue: 55 / 255, alpha: 0.09),
                              PlatformColor.white.withAlphaComponent(0.08))

    private static func dynamic(_ light: Int, _ dark: Int) -> PlatformColor {
        dynamic(rgb(light), rgb(dark))
    }

    private static func dynamic(_ light: PlatformColor, _ dark: PlatformColor) -> PlatformColor {
        #if os(macOS)
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
        #elseif os(watchOS)
        dark  // the watch is always dark
        #else
        UIColor { traits in traits.userInterfaceStyle == .dark ? dark : light }
        #endif
    }

    private static func rgb(_ hex: Int) -> PlatformColor {
        PlatformColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                      blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension IconState {
    var isNoData: Bool {
        if case .noData = self { return true }
        return false
    }

    /// Filled like the app icon while work runs or waits for quota; outlined otherwise.
    var isFilled: Bool {
        switch self {
        case .working, .waitingQuota: true
        case .idle, .noData: false
        }
    }

    var platformColor: PlatformColor {
        switch self {
        case .working: Palette.ok
        case .waitingQuota: Palette.quota
        case .idle: Palette.mute
        case .noData: Palette.bad
        }
    }

    /// Next to the glyph: the agent count when > 0, "?" in no data, else nothing.
    var color: Color { Color(platformColor) }

    var badge: String? {
        switch self {
        case let .working(agents) where agents > 0: "\(agents)"
        case .noData: "?"
        default: nil
        }
    }
}

/// The factory glyph of the sketch (two sheds and a chimney) in a 24×24 box, y down: filled when work is running or
/// waits for quota, outlined otherwise.
enum FactoryGlyph {
    static func path(filled: Bool) -> CGPath {
        let p = CGMutablePath()
        if filled {
            p.addLines(between: [(2, 21), (2, 10), (7, 13), (7, 10), (12, 13), (12, 10), (17, 13), (17, 4), (21, 4),
                                 (21, 21)].map { CGPoint(x: $0.0, y: $0.1) })
        } else {
            p.addLines(between: [(2.9, 20.1), (2.9, 11.6), (7.9, 14.6), (7.9, 11.6), (12.9, 14.6), (12.9, 11.6),
                                 (17.9, 14.6), (17.9, 4.9), (20.1, 4.9), (20.1, 20.1)].map { CGPoint(x: $0.0, y: $0.1) })
        }
        p.closeSubpath()
        return p
    }

    static func draw(in ctx: CGContext, rect: CGRect, filled: Bool, color: PlatformColor) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.minY)
        ctx.scaleBy(x: rect.width / 24, y: rect.height / 24)
        ctx.addPath(path(filled: filled))
        if filled {
            ctx.setFillColor(color.cgColor)
            ctx.fillPath()
        } else {
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(1.8)
            ctx.setLineJoin(.round)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }
}

#if os(macOS)
/// The menu bar draws SwiftUI images and text as templates (monochrome); one non-template NSImage keeps the glyph
/// and its badge in the state's color. `dim` is the low point of the slow pulse while work is running.
func menuBarImage(_ state: IconState, dim: Bool = false) -> NSImage {
    menuBarImage(state, dim: dim, showBadge: true)
}

func menuBarImage(_ state: IconState, dim: Bool, showBadge: Bool) -> NSImage {
    let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .semibold)
    let badge = (showBadge ? state.badge : nil).map { NSAttributedString(string: $0, attributes: [.font: font]) }
    let glyph: CGFloat = 19, gap: CGFloat = 3, height: CGFloat = 22
    let width = glyph + (badge.map { gap + ceil($0.size().width) } ?? 0)
    let image = NSImage(size: NSSize(width: width, height: height), flipped: true) { _ in
        guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
        // Drawn at display time, so the dynamic color resolves against the menu bar's own appearance.
        let color = state.platformColor.withAlphaComponent(dim ? 0.35 : 1)
        FactoryGlyph.draw(in: ctx, rect: CGRect(x: 0, y: (height - glyph) / 2, width: glyph, height: glyph),
                          filled: state.isFilled, color: color)
        if let badge {
            let text = NSAttributedString(string: badge.string, attributes: [.font: font, .foregroundColor: color])
            text.draw(at: NSPoint(x: glyph + gap, y: (height - text.size().height) / 2))
        }
        return true
    }
    image.isTemplate = false
    image.accessibilityDescription = "Factory"
    return image
}
#endif

/// The glyph as a SwiftUI shape, for the widget's no-data line.
struct FactoryShape: Shape {
    let filled: Bool

    func path(in rect: CGRect) -> Path {
        Path(FactoryGlyph.path(filled: filled))
            .applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24))
    }
}

/// The glyph in the state's color without its badge, as the factory tile shows it: the menu bar's own image on the
/// Mac, the shape on iOS.
struct FactoryIcon: View {
    let state: IconState
    var size: CGFloat = 19

    var body: some View {
        #if os(macOS)
        Image(nsImage: menuBarImage(state, dim: false, showBadge: false))
        #else
        Group {
            if state.isFilled {
                FactoryShape(filled: true).fill(state.color)
            } else {
                FactoryShape(filled: false).stroke(state.color, style: StrokeStyle(lineWidth: 1.8 * size / 24, lineJoin: .round))
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Factory")
        #endif
    }
}

/// Person-bubble for the On-call, check-shield for the watchdog, display for the dev stands: green when on (a stand:
/// at least one running), grey when off, absent when not installed or no stand is declared.
struct ModuleIcons: View {
    let project: ProjectStatus

    var body: some View {
        HStack(spacing: 4) {
            if project.oncall.installed {
                Image(systemName: "person.bubble")
                    .foregroundStyle(project.oncall.running ? Color.green : Color.secondary.opacity(0.5))
                    .help(project.oncall.running ? "On-call running" : "On-call not running")
            }
            if project.watchdog.installed {
                Image(systemName: "checkmark.shield.fill")
                    .foregroundStyle(project.watchdog.ok ? Color.green
                                     : project.watchdog.isRunning ? Color.orange : Color.secondary.opacity(0.5))
                    .help(monitorIssue(project) ?? (project.watchdog.ok ? "Watchdog on" : "Watchdog off"))
            }
            if let stands = project.stands, !stands.isEmpty {
                let running = stands.filter(\.running).count
                Image(systemName: "display")
                    .foregroundStyle(running > 0 ? Color.green : Color.secondary.opacity(0.5))
                    .help("Stands: \(running) of \(stands.count) running")
            }
        }
        .font(.system(size: 12))
    }
}

/// A job's color: orange when it should run and does not, red on failure, green after a good run; nil before one.
func jobTint(_ j: Job) -> Color? {
    if j.notRunning { return .orange }
    switch j.result {
    case "failed": return .red
    case "running": return .accentColor
    case "ok": return .green
    default: return nil
    }
}

extension Color {
    /// A card on the screen's background: the grouped list's cell color on the phone, a faint wash in the Mac's
    /// drop-down (it sits on the menu's material), a light wash on the watch.
    static var cardFill: Color {
        #if os(macOS)
        Color.primary.opacity(0.05)
        #elseif os(watchOS)
        Color.white.opacity(0.08)
        #else
        Color(.secondarySystemGroupedBackground)
        #endif
    }
}

/// An agent's mark in a circle of its color: a white sparkle for Claude, a white `</>` for Codex (our own glyphs, not
/// the vendors' logos), the first letter for any other agent, so a new one has a mark at once.
struct AgentIcon: View {
    let agent: String
    var size: CGFloat = 16

    var body: some View {
        Group {
            if let glyph = agentGlyph(agent) {
                ZStack {
                    Circle().fill(agentTint(agent))
                    Image(systemName: glyph)
                        .font(.system(size: size * 0.52, weight: .bold))
                        .foregroundStyle(.white)
                }
            } else {
                Image(systemName: "\(agent.lowercased().first.map(String.init) ?? "questionmark").circle.fill")
                    .resizable().scaledToFit().foregroundStyle(agentTint(agent))
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(agent)
    }
}

/// The SF Symbol inside the mark of an agent that has its own glyph; nil for the others.
func agentGlyph(_ name: String) -> String? {
    switch name.lowercased() {
    case "claude": "sparkle"
    case "codex": "chevron.left.forwardslash.chevron.right"
    default: nil
    }
}

/// A detail line's icon: "agent:<name>" draws that agent's mark, anything else is an SF Symbol.
struct FactIcon: View {
    let symbol: String
    var tint: Color = .secondary
    var size: CGFloat = 16

    var body: some View {
        if symbol.hasPrefix("agent:") {
            AgentIcon(agent: String(symbol.dropFirst(6)), size: size)
        } else {
            Image(systemName: symbol).foregroundStyle(tint)
        }
    }
}

/// An agent's color, the same in tags and quota: Claude orange, Codex teal; any other agent (Kimi, …) a stable color
/// from the spare ones. Red is never an agent's: it means a quota is running out.
func agentTint(_ name: String) -> Color {
    switch name.lowercased() {
    case "claude": return .orange
    case "codex": return .teal
    default:
        let spare: [Color] = [.indigo, .pink, .purple, .cyan, .brown, .mint]
        let hash = name.lowercased().unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return spare[hash % spare.count]
    }
}

/// A quota window's color: its agent's, red from 80 % (where the factory stops taking new work) or when usage is
/// blocked.
func quotaTint(agent: String, pct: Double, blocked: Bool) -> Color {
    blocked || pct >= 80 ? .red : agentTint(agent)
}

/// An agent's name as a small capsule in its color: quota groups' headers.
struct AgentLabel: View {
    let title: String
    var agent: String? = nil
    var font: Font = .caption.weight(.semibold)

    var body: some View {
        let tint = agentTint(agent ?? title)
        HStack(spacing: 4) { AgentIcon(agent: agent ?? title, size: 12); Text(title) }
            .font(font).foregroundStyle(tint)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Capsule().fill(tint.opacity(0.15)))
            .fixedSize()
    }
}

/// The tags of `agentTags` next to a project's name; nothing when Claude works alone.
struct AgentTags: View {
    let project: ProjectStatus
    var font: Font = .caption2.weight(.medium)

    var body: some View {
        ForEach(agentTags(project), id: \.self) { name in
            HStack(spacing: 3) { AgentIcon(agent: name, size: 10); Text(name) }
                .font(font).foregroundStyle(agentTint(name))
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(Capsule().fill(agentTint(name).opacity(0.15)))
                .fixedSize()
        }
    }
}

/// "⑂ 2": an agent's running subagents, beside its name — the icon in the agent's color, the count in full color.
struct SubagentsBadge: View {
    let count: Int
    var agent = "claude"
    var font: Font = .subheadline.weight(.semibold)

    var body: some View {
        if count > 0 {
            HStack(spacing: 4) {
                Image(systemName: "arrow.triangle.branch").foregroundStyle(agentTint(agent))
                Text("\(count)").foregroundStyle(Color.primary).monospacedDigit()
            }
            .font(font)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(Capsule().fill(agentTint(agent).opacity(0.15)))
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(count) subagent\(count == 1 ? "" : "s")")
        }
    }
}

extension AgentFact.Tone {
    var color: Color {
        switch self {
        case .active: .green
        case .idle: .secondary
        case .bad: .red
        }
    }
}

/// Where an Agents line leads: a link to open, or a command to copy when no app opens the Codex thread.
enum AgentTarget {
    case open(URL)
    case copy(String)
}

extension AgentFact.Action {
    /// `opens`: whether an installed app opens a link (`codex://` needs the ChatGPT app); each app asks its own way,
    /// and a widget may not ask at all.
    func target(opens: (URL) -> Bool) -> AgentTarget {
        switch self {
        case let .open(url): .open(openTarget(url))
        case let .codex(url, command): url.map { opens($0) ? .open($0) : .copy(command) } ?? .copy(command)
        }
    }
}

/// Puts text on the clipboard; the watch has none.
func copyToPasteboard(_ text: String) {
    #if os(macOS)
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    #elseif os(iOS)
    UIPasteboard.general.string = text
    #endif
}

/// The pointing-hand cursor over a clickable row; iOS has no cursor to change.
func pointingHand(_ inside: Bool) {
    #if os(macOS)
    if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
    #endif
}

/// The round icon of a project tile: hammer on the accent color while building, hourglass while waiting for quota,
/// moon when idle.
struct StatusBadge: View {
    let status: RowStatus
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(background)
            Image(systemName: symbol).font(.system(size: size * 0.43, weight: .semibold)).foregroundStyle(foreground)
        }
        .frame(width: size, height: size)
    }

    private var symbol: String {
        switch status {
        case .building: "hammer.fill"
        case .waitingQuota: "hourglass"
        case .lastWorked: "moon.zzz.fill"
        }
    }

    private var background: Color {
        if case .building = status { return .accentColor }
        return Color.primary.opacity(0.1)
    }

    private var foreground: Color {
        switch status {
        case .building: .white
        case .waitingQuota: .orange
        case .lastWorked: .secondary
        }
    }
}

/// An agent's quota windows as rings in rings: the first window (5h) outside and solid, each next one a ring further
/// in and fainter; the first window's percent in the middle, the agent's logo under it. Each ring in the agent's
/// color, red from 80 %.
struct QuotaRings: View {
    let group: QuotaGroup
    let size: CGFloat

    var body: some View {
        let width = size * 0.11
        let lead = group.gauges[0]
        VStack(spacing: 3) {
            ZStack {
                ForEach(Array(group.gauges.enumerated()), id: \.element.id) { i, g in
                    let tint = quotaTint(agent: g.agent, pct: g.pct, blocked: g.blocked)
                    ZStack {
                        Circle().stroke(tint.opacity(0.22), lineWidth: width)
                        Circle().trim(from: 0, to: min(max(g.pct, 0), 100) / 100)
                            .stroke(tint.opacity(i == 0 || tint == .red ? 1 : 0.7),
                                    style: StrokeStyle(lineWidth: width, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: max(width, size - CGFloat(i) * (2 * width + 4)), height: max(width, size - CGFloat(i) * (2 * width + 4)))
                }
                Text("\(Int(lead.pct.rounded()))")
                    .font(.system(size: size * 0.26, weight: .bold).monospacedDigit())
                    .foregroundStyle(lead.blocked || lead.pct >= 80 ? .red : .primary)
            }
            .frame(width: size, height: size)
            AgentIcon(agent: group.agent, size: 13)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(group.title): " + group.gauges.map { "\($0.short) \(Int($0.pct.rounded())) %" }.joined(separator: ", "))
    }
}

/// Every agent's rings side by side, as on the watch's home and in the medium and large widgets: `size` for up to
/// two agents, smaller as more are added so they keep to one row.
struct QuotaRingsRow: View {
    let groups: [QuotaGroup]
    var size: CGFloat = 52
    var spacing: CGFloat = 16

    var body: some View {
        let shown = groups.filter { !$0.gauges.isEmpty }
        let scale: CGFloat = shown.count <= 2 ? 1 : (shown.count == 3 ? 0.85 : 0.7)
        HStack(spacing: shown.count <= 2 ? spacing : 8) {
            ForEach(shown) { QuotaRings(group: $0, size: size * scale) }
        }
    }
}
