//
//  CompletionCardView.swift
//  Brow
//
//  A finished turn: how it ended, Claude's answer, what still runs, and a reply
//  field where Brow can type into the session's terminal.
//

import SwiftUI

struct CompletionCardView: View {
    var session: AgentSession
    var model: AIAppModel = .shared
    /// Returns whether the reply was delivered.
    var onReply: (String) async -> Bool = { _ in false }

    @State private var reply = ""
    @State private var isSending = false

    private var answer: String? {
        let text = session.claudeMetadata?.lastAssistantMessage?.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Label(headline, systemImage: session.failure == nil ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(session.failure == nil ? IslandStatus.completed : IslandStatus.waitingForApproval)
                if let stillRunning {
                    Text(stillRunning)
                        .font(.system(size: 11.5))
                        .foregroundStyle(V6Palette.paper.opacity(0.6))
                        .lineLimit(1)
                }
            }

            if let answer {
                AutoHeightScrollView(maxHeight: 280) { MarkdownText(markdown: answer) }
            }

            if TerminalReply.isPossible(for: session.jumpTarget) {
                HStack(spacing: 8) {
                    IslandTextField(placeholder: "Reply to Claude", text: $reply, model: model, onSubmit: send)
                    Button("Send", action: send)
                        .buttonStyle(IslandActionButtonStyle(kind: .primary))
                        .disabled(isSending || reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var headline: String {
        if let failure = session.failure { return failure }
        guard let time = session.work.lastTurn, time >= 1 else { return String(localized: "Done") }
        return String(localized: "Done in \(AgentSession.shortDuration(time))")
    }

    private var stillRunning: String? {
        guard let first = session.work.commands.first else { return nil }
        let more = session.work.commands.count - 1
        return more > 0 ? String(localized: "Still running: \(first) and \(more) more") : String(localized: "Still running: \(first)")
    }

    private func send() {
        let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isSending else { return }
        isSending = true
        Task {
            // Kept on failure: the panel says why, and the text can go elsewhere.
            if await onReply(text) { reply = "" }
            isSending = false
        }
    }
}

// MARK: - Previews

#Preview("Done") {
    CompletionCardView(session: AgentSession(
        id: "s1", title: "Brow", tool: .claudeCode, phase: .completed,
        jumpTarget: JumpTarget(terminalApp: "", workspaceName: "Brow", paneTitle: "", tmuxTarget: "%1", tmuxSocketPath: "/tmp/t"),
        claudeMetadata: ClaudeSessionMetadata(
            lastAssistantMessage: "## Fixed\n\nThe race in `resolve` is gone.\n\n- 212 tests pass\n- No API change"
        )
    ))
    .frame(width: 560)
    .background(V6Palette.ink)
}
