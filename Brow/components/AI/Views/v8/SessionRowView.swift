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
        session.isStaleCompleted(now: now) ? IslandStatus.idle : IslandStatus.tint(for: session.phase)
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
        .background(V6Palette.ink)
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

    private var ageLabel: some View {
        Text(session.shortAge(now: now))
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

    /// Expanded detail. The earlier duplicate-line fix left this returning
    /// nil for any running/completed session, so the chevron toggled an empty
    /// view — nothing happened. Now it shows real per-session context, each
    /// line omitted when its field is empty (the session id always renders, so
    /// expand is never blank). The row already names the project, so the
    /// working directory here is the full path.
    @ViewBuilder
    private var detail: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let request = session.permissionRequest {
                detailLine(request.summary)
            } else if let prompt = session.questionPrompt {
                detailLine(prompt.title)
            }
            if let dir = session.jumpTarget?.workingDirectory, !dir.isEmpty {
                detailLine(dir, mono: true)
            }
            if let prompt = session.latestUserPromptText {
                detailLine("You: \(prompt)")
            }
            if let activity = session.currentActivityText {
                detailLine(activity)
            }
            detailLine(session.id, mono: true, dim: true)
        }
    }

    private func detailLine(_ text: String, mono: Bool = false, dim: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 11, design: mono ? .monospaced : .default))
            .foregroundStyle(V6Palette.paper.opacity(dim ? 0.4 : 0.7))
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
