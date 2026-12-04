import SwiftUI

// The phone's own pieces: a hero card for the factory's state, quota rings, project rows and detail lines. Texts and
// rules come from Shared, so the phone and the Mac never disagree about what a state means.

/// A project in the list: its badge, name and status line, the module icons.
struct ProjectListRow: View {
    let project: ProjectStatus
    let quota: Quota?
    let now: Date

    var body: some View {
        let status = rowStatus(project, quota: quota)
        HStack(spacing: 12) {
            StatusBadge(status: status, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(project.name).font(.body.weight(.semibold)).lineLimit(1)
                    if let template = templateText(project.template) {
                        Text(template).font(.caption2.weight(.medium)).foregroundStyle(.orange)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(Color.orange.opacity(0.15)))
                            .fixedSize()
                    }
                    AgentTags(project: project)
                }
                Text(statusText(status, now: now)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                if let error = project.error {
                    Label(error, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }
}

/// An Agents line on the project screen: a session opens (Claude in Claude, a Codex thread in the ChatGPT app);
/// without an app for the Codex thread a tap copies `codex resume <id>` to run on the server.
struct AgentFactRow: View {
    let fact: AgentFact
    @State private var copied = false

    var body: some View {
        switch fact.action?.target(opens: { UIApplication.shared.canOpenURL($0) }) {
        case let .open(url):
            FactRow(symbol: fact.symbol, title: fact.title, value: fact.value, tint: fact.tone.color, url: url,
                    subagents: fact.subagents)
        case let .copy(command):
            Button {
                copyToPasteboard(command)
                copied = true
                Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
            } label: {
                HStack(spacing: 12) {
                    FactIcon(symbol: fact.symbol, tint: fact.tone.color, size: 20).font(.body).frame(width: 26)
                    Text(fact.title).foregroundStyle(Color.primary)
                    Spacer(minLength: 8)
                    Text(copied ? "copied — run on the server" : fact.value).foregroundStyle(Color.secondary)
                        .lineLimit(1)
                    Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.footnote.weight(.semibold))
                        .foregroundStyle(copied ? Color.green : Color.accentColor)
                }
            }
            .accessibilityHint("Copies \(command)")
        case nil:
            FactRow(symbol: fact.symbol, title: fact.title, value: fact.value, tint: fact.tone.color,
                    subagents: fact.subagents)
        }
    }
}

/// One fact on a detail screen: icon, title, value; with `url` the row opens it.
struct FactRow: View {
    let symbol: String
    let title: String
    var value: String? = nil
    var tint: Color = .secondary
    var url: URL? = nil
    var subagents = 0

    var body: some View {
        if let url {
            Link(destination: url) { content(linked: true) }
        } else {
            content(linked: false)
        }
    }

    private func content(linked: Bool) -> some View {
        HStack(spacing: 12) {
            FactIcon(symbol: symbol, tint: tint, size: 20).font(.body).frame(width: 26)
            // Explicit colors: inside a Link the hierarchical styles turn into the accent.
            Text(title).foregroundStyle(Color.primary)
            SubagentsBadge(count: subagents)
            Spacer(minLength: 8)
            if let value {
                Text(value).foregroundStyle(Color.secondary).multilineTextAlignment(.trailing).lineLimit(2)
            }
            if linked {
                Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
    }
}
