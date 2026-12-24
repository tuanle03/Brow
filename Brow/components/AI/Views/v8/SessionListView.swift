//
//  SessionListView.swift
//  Brow
//
//  The v8 expanded-notch session list: `SessionRowView`s in titled groups.
//  Ranking, grouping and staleness live in
//  `AIAppModel.islandSessionSections`; this file only renders them.
//

import SwiftUI

struct SessionListView: View {
    var model: AIAppModel = .shared
    var group: IslandSessionGroup = .state
    var sort: IslandSessionSort = .attention
    var onJump: (AgentSession) -> Void = { _ in }

    var body: some View {
        // Ages and the "Just done" group depend on the clock, and nothing else
        // redraws an open list while its sessions are quiet.
        TimelineView(.periodic(from: .now, by: 15)) { context in
            // The event that triggered a redraw can be newer than the last tick.
            list(now: max(context.date, Date()))
        }
    }

    // No inner ScrollView: the surrounding `AutoHeightScrollView`
    // (in `IslandSurfaceView`) measures this content's natural height and
    // owns the cap + scroll. A nested ScrollView would report a greedy /
    // bounded height and defeat that measurement.
    private func list(now: Date) -> some View {
        let sections = model.islandSessionSections(group: group, sort: sort, now: now)
            .filter { !$0.sessions.isEmpty }
        let accounts = model.usage.current(at: now)
        let showsAgent = Set(sections.flatMap { $0.sessions.map(\.tool) }).count > 1

        return VStack(alignment: .leading, spacing: 0) {
            if !model.activities.items.isEmpty {
                sectionHeader(String(localized: "Activities"), count: model.activities.items.count)
                    .padding(.top, 4)
                ForEach(model.activities.items) { activity in
                    ActivityRowView(activity: activity, now: now) { model.activities.remove(activity.id) }
                }
            }
            if sections.isEmpty, model.activities.items.isEmpty {
                Text("No Claude Code session is open.")
                    .font(.system(size: 12))
                    .foregroundStyle(V6Palette.paper.opacity(0.6))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
            }
            ForEach(sections) { section in
                sectionHeader(section.title, count: section.sessions.count)
                    .padding(.top, section.id == sections.first?.id && model.activities.items.isEmpty ? 4 : 12)
                ForEach(section.sessions) { session in
                    SessionRowView(session: session, now: now, showsAgent: showsAgent, onJump: onJump)
                }
            }
            if !accounts.isEmpty {
                sectionHeader(String(localized: "Usage limits")).padding(.top, 12)
                UsageLimitsView(accounts: accounts)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 6)
    }

    private func sectionHeader(_ title: String, count: Int? = nil) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .fontWeight(.semibold)
            if let count {
                Text("\(count)")
                    .monospacedDigit()
                    .opacity(0.75)
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(V6Palette.paper.opacity(0.65))
        .padding(.horizontal, 16)
        .padding(.bottom, 3)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Previews

#Preview("SessionListView — grouped by state") {
    let now = Date()
    let model = AIAppModel()
    for session in SessionListView.previewSessions(now: now) {
        model.state.sessionsByID[session.id] = session
    }
    return SessionListView(model: model, group: .state, sort: .attention) { print("jump to \($0.id)") }
        .frame(width: 340, height: 480)
}

#Preview("SessionListView — ungrouped, last-update sort") {
    let now = Date()
    let model = AIAppModel()
    for session in SessionListView.previewSessions(now: now) {
        model.state.sessionsByID[session.id] = session
    }
    return SessionListView(model: model, group: .none, sort: .lastUpdate) { print("jump to \($0.id)") }
        .frame(width: 340, height: 480)
}

extension SessionListView {
    /// Hand-built demo sessions spanning every phase, for previews only.
    fileprivate static func previewSessions(now: Date) -> [AgentSession] {
        [
            AgentSession(
                id: "approval", title: "Brow · feature/open-island-parity", tool: .claudeCode,
                phase: .waitingForApproval,
                summary: "Wants to run rm -rf build/",
                updatedAt: now.addingTimeInterval(-30),
                permissionRequest: PermissionRequest(id: "p1", title: "Run command", summary: "Wants to run rm -rf build/", affectedPath: "build/"),
                jumpTarget: JumpTarget(terminalApp: "com.googlecode.iterm2", workspaceName: "Brow", paneTitle: "zsh"),
                isProcessAlive: true
            ),
            AgentSession(
                id: "answer", title: "docs-site · main", tool: .codex,
                phase: .waitingForAnswer,
                summary: "Which package manager should I use?",
                updatedAt: now.addingTimeInterval(-90),
                questionPrompt: QuestionPrompt(title: "Which package manager?", questions: []),
                jumpTarget: JumpTarget(terminalApp: "com.apple.Terminal", workspaceName: "docs-site", paneTitle: "zsh"),
                isProcessAlive: true
            ),
            AgentSession(
                id: "running", title: "vibe-island · main", tool: .codex,
                phase: .running,
                summary: "Running pytest",
                updatedAt: now.addingTimeInterval(-120),
                jumpTarget: JumpTarget(terminalApp: "com.apple.Terminal", workspaceName: "vibe-island", paneTitle: "zsh"),
                isProcessAlive: true
            ),
            AgentSession(
                id: "done", title: "dotfiles · chore/cleanup", tool: .claudeCode,
                phase: .completed,
                summary: "Finished refactor",
                updatedAt: now.addingTimeInterval(-60)
            ),
            AgentSession(
                id: "idle", title: "notes · main", tool: .claudeCode,
                phase: .completed,
                summary: "Wrote weekly notes",
                updatedAt: now.addingTimeInterval(-3_600)
            ),
        ]
    }
}
