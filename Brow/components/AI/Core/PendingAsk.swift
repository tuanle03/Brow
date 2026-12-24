import Foundation

/// Something the user has to answer before a session can go on.
///
/// `id` is also the id of the waiting hook connection in `ClaudeCodeStore`, so
/// answering what is on screen always answers that connection and no other.
struct PendingAsk: Codable, Sendable, Equatable, Identifiable {
    enum Content: Codable, Sendable, Equatable {
        case permission(PermissionRequest)
        case question(QuestionPrompt)
    }

    var content: Content
    var askedAt: Date
    /// The subagent that asks. Nil for the session's main agent, whose requests
    /// cannot outlive its turn.
    var agentID: String?

    var id: String {
        switch content {
        case let .permission(request): request.id
        case let .question(prompt): prompt.id
        }
    }

    var phase: SessionPhase {
        switch content {
        case .permission: .waitingForApproval
        case .question: .waitingForAnswer
        }
    }
}
