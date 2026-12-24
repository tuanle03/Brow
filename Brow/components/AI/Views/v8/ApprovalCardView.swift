//
//  ApprovalCardView.swift
//  Brow
//
//  A permission request: everything it would do, and the answers to it. Each
//  answer names the request on this card, so a request that arrives or goes away
//  meanwhile cannot get it by mistake.
//

import KeyboardShortcuts
import SwiftUI

struct ApprovalCardView: View {
    var request: PermissionRequest
    /// The subagent that asks, if it is one.
    var agentName: String?
    var model: AIAppModel = .shared
    var onDecide: (ApprovalDecision) -> Void

    @State private var message = ""
    @State private var showsMessage = false

    private var isPlan: Bool { request.toolName == "ExitPlanMode" }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(IslandStatus.waitingForApproval)
                    .lineLimit(1)
                if let agentName {
                    Text(agentName)
                        .font(.system(size: 11))
                        .foregroundStyle(V6Palette.paper.opacity(0.55))
                        .lineLimit(1)
                }
            }

            RequestPreviewView(preview: RequestPreview(request), maxHeight: isPlan ? 320 : 230)

            if isPlan || showsMessage {
                IslandTextField(
                    placeholder: isPlan ? "What should change? (optional)" : "What should Claude do instead?",
                    text: $message, model: model, takesFocus: showsMessage, onSubmit: deny
                )
            }

            HStack(spacing: 8) {
                Button(isPlan ? "Keep planning" : "Deny", action: deny)
                    .buttonStyle(IslandActionButtonStyle(kind: .secondary, expands: true))
                    .shortcutHint(.aiApprovalDeny)
                if !isPlan {
                    Button { showsMessage.toggle() } label: {
                        Image(systemName: "text.bubble")
                    }
                    .buttonStyle(IslandActionButtonStyle(kind: .secondary))
                    .help("Deny and tell Claude what to do instead")
                    .accessibilityLabel("Write what Claude should do instead")
                }
                Button(isPlan ? "Approve plan" : "Allow once") { onDecide(.allow) }
                    .buttonStyle(IslandActionButtonStyle(kind: .primary, expands: true))
                    .shortcutHint(.aiApprovalAllow)
            }

            if !request.suggestions.isEmpty {
                HStack(spacing: 8) {
                    ForEach(request.suggestions.prefix(3)) { suggestion in
                        Button(suggestion.displayLabel) { onDecide(.allowWith(suggestion)) }
                            .buttonStyle(IslandActionButtonStyle(kind: .quiet, expands: true))
                            .help(suggestion.displayLabel)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var title: String {
        let file = request.toolInput?["file_path"].map { ($0.asDisplayString as NSString).lastPathComponent }
        switch request.toolName {
        case "Bash": return String(localized: "Wants to run a command")
        case "Edit", "MultiEdit": return String(localized: "Wants to edit \(file ?? "a file")")
        case "Write": return String(localized: "Wants to write \(file ?? "a file")")
        case "Read": return String(localized: "Wants to read \(file ?? "a file")")
        case "WebFetch": return String(localized: "Wants to open a page")
        case "ExitPlanMode": return String(localized: "Has a plan for you to review")
        case let tool?: return String(localized: "Wants to use \(ClaudeEventMapping.activityDescription(toolName: tool, toolInput: [:]))")
        case nil: return String(localized: "Wants permission")
        }
    }

    private func deny() {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        onDecide(.deny(message: text.isEmpty ? nil : text))
    }
}

private extension View {
    /// Shows the shortcut the user has set for a button, if any.
    func shortcutHint(_ name: KeyboardShortcuts.Name) -> some View {
        help(KeyboardShortcuts.getShortcut(for: name)?.description ?? "")
    }
}

// MARK: - Previews

#Preview("Command") {
    ApprovalCardView(
        request: PermissionRequest(
            id: "p1", title: "", summary: "", affectedPath: "", toolName: "Bash",
            toolInput: ["command": .string("rm -rf build/ && swift build"), "description": .string("Clean build")],
            suggestions: [PermissionSuggestion(
                type: "addRules", destination: "localSettings", behavior: "allow",
                rules: [.init(toolName: "Bash", ruleContent: "swift build:*")], mode: nil
            )]
        ),
        onDecide: { _ in }
    )
    .frame(width: 560)
    .background(V6Palette.ink)
}

#Preview("Edit") {
    ApprovalCardView(
        request: PermissionRequest(
            id: "p2", title: "", summary: "", affectedPath: "", toolName: "Edit",
            toolInput: [
                "file_path": .string("/repo/Sources/Auth.swift"),
                "old_string": .string("let ttl = 60\nreturn token"), "new_string": .string("let ttl = 3_600\nreturn token"),
            ]
        ),
        agentName: "Explore",
        onDecide: { _ in }
    )
    .frame(width: 560)
    .background(V6Palette.ink)
}
