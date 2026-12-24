//
//  SessionRowView.swift
//  Brow
//
//  One row in the v8 session list: a state dot, what the session is about
//  (`AgentSession.rowTitle`), where it stands (`rowProject`, `rowDetail`), and
//  how long ago it last moved.
//
//  "Jump-first, spatial-split" semantics: the row body is one button that
//  invokes `onJump` (`ContentView` wires it to `TerminalJumpService`). The
//  chevron next to it only toggles this row's own detail and never jumps.
//

import SwiftUI

struct SessionRowView: View {
    var session: AgentSession
    var now = Date()
    /// Only worth the space when the list mixes agents.
    var showsAgent = false
    var onJump: (AgentSession) -> Void = { _ in }

    @State private var isExpanded = false
    @State private var isHovering = false

    /// A session that finished a while ago is as quiet as an idle one, which
    /// leaves color to the rows that are working or need the user.
    private var tint: Color {
        if session.isStaleCompleted(now: now) { return IslandStatus.idle }
        if session.failure != nil, session.phase == .completed { return IslandStatus.waitingForApproval }
        return IslandStatus.tint(for: session.phase)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button { onJump(session) } label: { summaryLine }
                    .buttonStyle(.plain)
                    .help("Open this session in its terminal")
                chevronButton
            }

            if isExpanded {
                detail
                    .padding(.leading, 18)
            }
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 16)
        .background(V6Palette.paper.opacity(isHovering ? 0.06 : 0))
        .onHover { isHovering = $0 }
    }

    private var summaryLine: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(tint)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 2) {
                Text(session.rowTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(V6Palette.paper)
                    .lineLimit(1)
                    .truncationMode(.tail)

                subtitle
                    .font(.system(size: 11))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 8)

            if !session.work.agents.isEmpty { agentCount }
            if showsAgent { agentChip }
            ageLabel
        }
        .contentShape(Rectangle())
    }

    private var subtitle: Text {
        let detail = Text(session.rowDetail).foregroundStyle(V6Palette.paper.opacity(0.6))
        guard let project = session.rowProject else { return detail }
        let name = Text(project).fontWeight(.medium).foregroundStyle(V6Palette.paper.opacity(0.85))
        return session.rowDetail.isEmpty ? name : name + Text("  ") + detail
    }

    private var agentChip: some View {
        Text(session.tool.shortName)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(session.tool.brandColor)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(session.tool.brandColor.opacity(0.16), in: Capsule())
    }

    private var agentCount: some View {
        Label("\(session.work.agents.count)", systemImage: "person.2.fill")
            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
            .foregroundStyle(V6Palette.paper.opacity(0.7))
            .fixedSize()
            .help(session.work.agents.map(\.name).joined(separator: ", "))
            .accessibilityLabel("\(session.work.agents.count) agents running")
    }

    private var ageLabel: some View {
        Text(session.rowAge(now: now))
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(V6Palette.paper.opacity(0.6))
            .fixedSize()
            .accessibilityLabel(Text(session.updatedAt, format: .relative(presentation: .named)))
    }

    private var chevronButton: some View {
        Button {
            withAnimation(.smooth(duration: 0.2)) { isExpanded.toggle() }
        } label: {
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(V6Palette.paper.opacity(0.5))
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .frame(width: 16, height: 16)
        }
        .buttonStyle(.plain)
        .help(isExpanded ? "Hide details" : "Show details")
    }

    private var detail: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(session.work.tasks) { task in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: symbol(for: task.status))
                        .font(.system(size: 9.5))
                        .foregroundStyle(task.status == .inProgress ? IslandStatus.running : V6Palette.paper.opacity(0.5))
                        .accessibilityLabel(task.status.rawValue)
                    detailLine(task.subject, dim: task.status == .completed)
                }
            }
            ForEach(session.work.agents) { agent in
                detailLine("\(agent.name): \(agent.activity ?? "working")")
            }
            ForEach(Array(session.work.commands.enumerated()), id: \.offset) { _, command in
                detailLine("In the background: \(command)")
            }
            if let prompt = session.latestUserPromptText {
                detailLine("You: \(prompt)")
            }
            if let dir = session.jumpTarget?.workingDirectory, !dir.isEmpty {
                detailLine((dir as NSString).abbreviatingWithTildeInPath, mono: true)
            }
            detailLine(session.id, mono: true, dim: true)
        }
    }

    private func symbol(for status: LiveWork.WorkItem.Status) -> String {
        switch status {
        case .pending: "circle"
        case .inProgress: "circle.dotted.circle"
        case .completed: "checkmark.circle.fill"
        }
    }

    private func detailLine(_ text: String, mono: Bool = false, dim: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 11, design: mono ? .monospaced : .default))
            .foregroundStyle(V6Palette.paper.opacity(dim ? 0.5 : 0.75))
            .lineLimit(mono ? 1 : 2)
            .truncationMode(mono ? .middle : .tail)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Previews

#Preview("SessionRowView — states") {
    let now = Date()
    return VStack(spacing: 1) {
        SessionRowView(session: AgentSession(
            id: "1", title: "Brow · feature/open-island-parity", tool: .claudeCode,
            phase: .waitingForApproval,
            summary: "Wants to run rm -rf build/",
            updatedAt: now.addingTimeInterval(-30),
            permissionRequest: PermissionRequest(id: "p1", title: "Run command", summary: "Wants to run rm -rf build/", affectedPath: "build/"),
            jumpTarget: JumpTarget(terminalApp: "com.googlecode.iterm2", workspaceName: "Brow", paneTitle: "zsh")
        )) { print("jump to \($0.id)") }

        SessionRowView(session: AgentSession(
            id: "2", title: "vibe-island · main", tool: .codex,
            phase: .running,
            summary: "Running pytest",
            updatedAt: now.addingTimeInterval(-120),
            jumpTarget: JumpTarget(terminalApp: "com.apple.Terminal", workspaceName: "vibe-island", paneTitle: "zsh")
        )) { print("jump to \($0.id)") }

        SessionRowView(session: AgentSession(
            id: "3", title: "dotfiles · chore/cleanup", tool: .claudeCode,
            phase: .completed,
            summary: "Finished refactor",
            updatedAt: now.addingTimeInterval(-1_800)
        )) { print("jump to \($0.id)") }
    }
    .background(V6Palette.ink)
    .frame(width: 320)
}
