import SwiftUI

// The cards the phone and the Mac drop-down share: the factory's state set large, the connection pill, the quota.

/// The factory at a glance: glyph and state on a wash of the state's color, the agent count set large, the summary
/// line and the connection pill.
struct HeroCard: View {
    let state: IconState
    let feed: Feed?
    let connection: ConnectionPill.Kind
    /// 1 on the phone; the Mac's drop-down sets it smaller.
    var scale: CGFloat = 1

    /// While working, the summary sits on the right of the count (or of the word, with no agent counted).
    private var isCounting: Bool {
        if case let .working(agents) = state { return agents > 0 }
        return false
    }

    private var isWorking: Bool {
        if case .working = state { return feed != nil }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                HStack(spacing: 8) {
                    FactoryIcon(state: state, size: 22)
                    if let v = factoryVersionText(feed?.factory) {
                        Text(v.text).font(.caption.weight(.medium).monospacedDigit()).lineLimit(1).fixedSize()
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(v.behind ? Color.orange.opacity(0.18) : Color.primary.opacity(0.07)))
                            .foregroundStyle(v.behind ? Color.orange : Color.secondary)
                    }
                }
                Spacer()
                ConnectionPill(kind: connection)
            }
            let subtitle = heroSubtitle(state: state, feed: feed, now: Date())
            // On the count's baseline beside the big number; centered on the word, which is shorter than two lines.
            HStack(alignment: isCounting ? .lastTextBaseline : .center, spacing: 10) {
                if case let .working(agents) = state, agents > 0 {
                    Text("\(agents)").font(.system(size: 64 * scale, weight: .bold, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText())
                    VStack(alignment: .leading, spacing: 0) {
                        Text(agents == 1 ? "agent" : "agents").font(.title3.weight(.semibold))
                        Text(state.title).font(.subheadline).foregroundStyle(state.color)
                    }
                } else {
                    Text(heroTitle(state: state, feed: feed)).font(.system(size: 34 * scale, weight: .bold, design: .rounded))
                        .foregroundStyle(state.isNoData ? state.color : feed == nil ? .secondary : .primary)
                }
                if isWorking {
                    // Beside the count rather than under it, the numbers set like the count: read before the words.
                    Spacer(minLength: 8)
                    // Two columns: the numbers end on one line, the words start on one.
                    Grid(alignment: .leading, horizontalSpacing: 5, verticalSpacing: 2) {
                        ForEach(heroFacts(feed: feed), id: \.label) { fact in
                            GridRow(alignment: .firstTextBaseline) {
                                Text(fact.value).font(.title3.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.primary).gridColumnAlignment(.trailing)
                                Text(fact.label).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .fixedSize()
                }
            }
            if !subtitle.isEmpty, !isWorking {
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(18 * scale)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 24 * scale, style: .continuous)
                .fill(LinearGradient(colors: [state.color.opacity(0.22), state.color.opacity(0.04)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .background(RoundedRectangle(cornerRadius: 24 * scale, style: .continuous).fill(Color.cardFill))
        }
        .animation(.snappy, value: state)
    }
}

/// "Live" with a breathing dot while the stream is open; otherwise what the app is doing about it.
struct ConnectionPill: View {
    enum Kind: Equatable { case live, connecting, reconnecting, rejected, needsHttps }
    let kind: Kind
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
                .opacity(kind == .live && pulse ? 0.35 : 1)
            Text(text).font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(Capsule().fill(color.opacity(0.14)))
        .foregroundStyle(color)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.2).repeatForever()) { pulse = true }
        }
    }

    private var text: String {
        switch kind {
        case .live: "Live"
        case .connecting: "Connecting"
        case .reconnecting: "Reconnecting"
        case .rejected: "Token rejected"
        case .needsHttps: "Token needs https"
        }
    }

    private var color: Color {
        switch kind {
        case .live: .green
        case .connecting, .reconnecting: .secondary
        case .rejected, .needsHttps: .red
        }
    }
}

/// Every agent's quota as a group under its name, the windows as rings two to a row; each in its agent's color, red
/// from 80 %, where the factory stops taking new work.
struct QuotaCard: View {
    let groups: [QuotaGroup]
    let now: Date
    var ringSize: CGFloat = 46
    /// The folded line's bars; the Mac's narrow drop-down makes them shorter so three agents fit.
    var barWidth: CGFloat = 40
    /// Folded by default: one line, each agent's fullest window; a tap unfolds the rings.
    @AppStorage("quotaExpanded") private var expanded = false

    var body: some View {
        if groups.isEmpty {
            Label("Quota unknown", systemImage: "gauge.with.dots.needle.0percent")
                .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Button { withAnimation(.snappy) { expanded.toggle() } } label: { summary }
                    .buttonStyle(.plain)
                if expanded {
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            AgentLabel(title: group.title, agent: group.agent)
                            let rows = stride(from: 0, to: group.gauges.count, by: 2)
                                .map { Array(group.gauges[$0..<min($0 + 2, group.gauges.count)]) }
                            ForEach(rows, id: \.first!.id) { row in
                                HStack(spacing: 0) {
                                    ForEach(Array(row.enumerated()), id: \.element.id) { i, g in
                                        if i > 0 { Divider().padding(.vertical, 6) }
                                        QuotaRing(label: g.long, value: g.pct, resets: g.resetsAt, now: now, size: ringSize,
                                                  blocked: g.blocked, agent: g.agent)
                                    }
                                    if row.count == 1 { Spacer().frame(maxWidth: .infinity) }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// Folded, each agent in its color: a thin bar per window (5h over 7d, or one 30d), and the fullest window's
    /// percent, red near the limit — enough to see at a glance which window is filling up.
    private var summary: some View {
        HStack(spacing: barWidth < 40 ? 10 : 16) {
            ForEach(groups) { group in
                let worst = group.gauges.max { $0.pct < $1.pct }
                let pct = worst?.pct ?? 0
                let near = quotaTint(agent: group.agent, pct: pct, blocked: worst?.blocked == true) == .red
                HStack(spacing: 6) {
                    AgentIcon(agent: group.agent, size: 14)
                    VStack(spacing: 3) {
                        ForEach(group.gauges) { g in
                            let tint = quotaTint(agent: g.agent, pct: g.pct, blocked: g.blocked)
                            Capsule().fill(tint.opacity(0.18)).frame(width: barWidth, height: 4)
                                .overlay(alignment: .leading) {
                                    Capsule().fill(tint).frame(width: max(3, barWidth * min(max(g.pct, 0), 100) / 100))
                                }
                        }
                    }
                    Text("\(Int(pct.rounded()))").font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(near ? Color.red : Color.primary).fixedSize()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(group.title) " + group.gauges
                    .map { "\($0.long) \(Int($0.pct.rounded())) percent" }.joined(separator: ", "))
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                .rotationEffect(.degrees(expanded ? 90 : 0))
        }
        .contentShape(Rectangle())
    }
}
