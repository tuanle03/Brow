import Foundation

// MARK: - PermissionRequest

/// A pending "may I run this tool" ask attached to an `AgentSession` while
/// its phase is `.waitingForApproval`. `title`/`summary`/`affectedPath`/
/// `primaryActionTitle`/`secondaryActionTitle` are pre-formatted for direct
/// display in the approval card (ported from Open Island's
/// `AgentSession.PermissionRequest`).
struct PermissionRequest: Codable, Sendable, Equatable, Identifiable {
    var id: String
    var title: String
    var summary: String
    var affectedPath: String
    var primaryActionTitle: String
    var secondaryActionTitle: String
    var toolName: String?
    var toolInput: [String: AnyJSON]?
    var toolUseID: String?
    /// The lasting permissions Claude Code offers with this request.
    var suggestions: [PermissionSuggestion]

    init(
        id: String,
        title: String,
        summary: String,
        affectedPath: String,
        primaryActionTitle: String = "Allow",
        secondaryActionTitle: String = "Deny",
        toolName: String? = nil,
        toolInput: [String: AnyJSON]? = nil,
        toolUseID: String? = nil,
        suggestions: [PermissionSuggestion] = []
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.affectedPath = affectedPath
        self.primaryActionTitle = primaryActionTitle
        self.secondaryActionTitle = secondaryActionTitle
        self.toolName = toolName
        self.toolInput = toolInput
        self.toolUseID = toolUseID
        self.suggestions = suggestions
    }
}
