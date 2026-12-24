import Combine
import Foundation
import SwiftUI

/// Holds the hook connections that wait for the user, and the rules that answer
/// some of them without asking.
///
/// The bridge calls `handlePermissionRequest` and suspends in it. The UI answers
/// with `decide`, naming the request it shows. A request can also go away by
/// itself, see `withdraw`. There is deliberately no timer: a request stays for as
/// long as Claude Code waits for it.
@MainActor
final class ClaudeCodeStore: ObservableObject {
    static let shared = ClaudeCodeStore()

    /// Oldest first. The first one is on screen.
    @Published private(set) var pending: [PendingApproval] = []
    /// Newest first, capped.
    @Published private(set) var recentlyResolved: [ResolvedApproval] = []
    @Published private(set) var rules: [PermissionRule] = []
    @Published private(set) var lastRuleError: String?

    private static let recentlyResolvedCap = 30

    /// Keyed by `PendingApproval.id`. Each is resumed exactly once, by whoever
    /// removes it.
    private var continuations: [UUID: CheckedContinuation<ApprovalDecision, Never>] = [:]

    init(rules: [PermissionRule]? = nil) {
        self.rules = rules ?? (try? PermissionRule.loadAll()) ?? []
    }

    // MARK: - Bridge entry point

    /// The decision a saved rule makes for this request, if one does.
    func savedDecision(for payload: PermissionRequestPayload) -> ApprovalDecision? {
        // Only the user can answer a question or approve a plan.
        guard !["AskUserQuestion", "ExitPlanMode"].contains(payload.toolName) else { return nil }
        return rules.first { $0.matches(payload) }.map { $0.decision == .allow ? .allow : .deny() }
    }

    /// Suspends until the user decides or the request is withdrawn. Returns the
    /// hook's output.
    func handlePermissionRequest(_ payload: PermissionRequestPayload, rawJSON: String, id: UUID = UUID()) async -> String {
        let approval = PendingApproval(
            id: id,
            receivedAt: Date(),
            sessionID: payload.sessionID,
            agentID: payload.agentID,
            toolName: payload.toolName,
            toolInput: payload.toolInput ?? [:],
            projectDirectory: payload.projectDirectory ?? payload.cwd,
            suggestions: payload.permissionSuggestions ?? [],
            rawJSON: rawJSON
        )
        if let decision = savedDecision(for: payload) { return decision.hookOutputJSON(for: approval) }

        let decision = await withCheckedContinuation { cont in
            continuations[id] = cont
            pending.append(approval)
        }
        return decision.hookOutputJSON(for: approval)
    }

    // MARK: - Answers

    func decide(_ id: UUID, as decision: ApprovalDecision) {
        settle(id, outcome: .decided(decision), answer: decision)
    }

    /// The answer of a shortcut. "Yes" is no answer to a question.
    func decideByShortcut(_ id: UUID, as decision: ApprovalDecision) {
        guard let approval = pending.first(where: { $0.id == id }) else { return }
        if approval.toolName == "AskUserQuestion", decision != .deny() { return }
        decide(id, as: decision)
    }

    /// Allows with the first lasting rule Claude Code suggests, or just this once
    /// if it suggests none.
    func allowLastinglyByShortcut(_ id: UUID) {
        let rule = pending.first { $0.id == id }?.suggestions
            .first { $0.type == "addRules" || $0.type == "addDirectories" }
        decideByShortcut(id, as: rule.map(ApprovalDecision.allowWith) ?? .allow)
    }

    /// Claude Code takes the answers as an edited tool input: the original one
    /// plus an `answers` map from question to answer.
    func answerQuestion(_ id: UUID, answers: [String: String]) {
        guard let approval = pending.first(where: { $0.id == id }) else { return }
        var updatedInput = approval.toolInput
        updatedInput["answers"] = .object(answers.mapValues { AnyJSON.string($0) })
        decide(id, as: .allowWithInput(updatedInput))
    }

    // MARK: - Requests that settle themselves

    /// The hook is gone: Esc was pressed or Claude Code quit.
    func withdraw(_ id: UUID) {
        settle(id, outcome: .withdrawn, answer: .ask)
    }

    /// A tool call that was waiting has run or failed, so it was answered in the
    /// terminal. Claude Code leaves the hook running in that case.
    func withdraw(finished call: ToolUsePayload) {
        // A question comes back with its answers and a plan without its text. An
        // agent asks only one of them at a time.
        let changesInput = ["AskUserQuestion", "ExitPlanMode"].contains(call.toolName)
        let match = pending.first {
            $0.sessionID == call.sessionID && $0.agentID == call.agentID && $0.toolName == call.toolName
                && (changesInput || $0.toolInput == (call.toolInput ?? [:]))
        }
        if let match { withdraw(match.id) }
    }

    /// Claude Code runs tools that change something one after another. When an agent
    /// starts the next one, the user has turned the earlier request down in the
    /// terminal. The reports come in no strict order, so a fresh request is safe.
    func withdraw(overtakenBy call: ToolUsePayload, now: Date = Date()) {
        let oneByOne = ["Bash", "Edit", "MultiEdit", "Write", "NotebookEdit", "AskUserQuestion", "ExitPlanMode"]
        for approval in pending where approval.sessionID == call.sessionID && approval.agentID == call.agentID
            && oneByOne.contains(approval.toolName) && now.timeIntervalSince(approval.receivedAt) > 2
            && (approval.toolName != call.toolName || approval.toolInput != (call.toolInput ?? [:])) {
            withdraw(approval.id)
        }
    }

    /// The main agent's turn (nil) or a subagent is over, and with it whatever
    /// that agent was still asking.
    func withdrawAll(sessionID: String?, agentID: String?) {
        for approval in pending where approval.sessionID == sessionID && approval.agentID == agentID {
            withdraw(approval.id)
        }
    }

    func withdrawAll(sessionID: String?) {
        for approval in pending where approval.sessionID == sessionID { withdraw(approval.id) }
    }

    private func settle(_ id: UUID, outcome: ResolvedApproval.Outcome, answer: ApprovalDecision) {
        guard let cont = continuations.removeValue(forKey: id) else { return }
        if let index = pending.firstIndex(where: { $0.id == id }) {
            let approval = pending.remove(at: index)
            recentlyResolved.insert(ResolvedApproval(approval: approval, outcome: outcome, resolvedAt: Date()), at: 0)
            recentlyResolved = Array(recentlyResolved.prefix(Self.recentlyResolvedCap))
        }
        cont.resume(returning: answer)
    }

    func clearRecentlyResolved() {
        recentlyResolved.removeAll()
    }

    // MARK: - Rules

    // Written by earlier versions. New lasting permissions go to Claude Code,
    // which can scope them; these are only read and removed.

    func removeRule(_ rule: PermissionRule) {
        rules.removeAll { $0 == rule }
        try? PermissionRule.saveAll(rules)
    }
}

// MARK: - Models

struct ResolvedApproval: Identifiable, Equatable {
    enum Outcome: Equatable {
        case decided(ApprovalDecision)
        /// Answered in the terminal, interrupted, or its turn ended.
        case withdrawn
    }

    var id: UUID { approval.id }
    let approval: PendingApproval
    let outcome: Outcome
    let resolvedAt: Date

    var statusLabel: String {
        switch outcome {
        case .decided(.allow):                       return "Allowed"
        case .decided(.allowWith(let suggestion)):   return suggestion.displayLabel
        case .decided(.allowWithInput):              return "Answered"
        case .decided(.deny):                        return "Denied"
        case .decided(.ask):                         return "Deferred to CLI"
        case .withdrawn:                             return "Handled in the terminal"
        }
    }

    var statusTint: Color {
        switch outcome {
        case .decided(.allow), .decided(.allowWith), .decided(.allowWithInput): return .green
        case .decided(.deny):     return .red
        case .decided(.ask):      return .secondary
        case .withdrawn:          return .secondary
        }
    }
}

struct PendingApproval: Identifiable, Equatable {
    let id: UUID
    let receivedAt: Date
    let sessionID: String?
    /// The subagent that asks, nil for the main agent.
    var agentID: String? = nil
    let toolName: String
    let toolInput: [String: AnyJSON]
    let projectDirectory: String?
    /// Claude Code's per-request suggestions — one row per "Yes, allow X" /
    /// "Switch to acceptEdits" entry. Empty means the CLI is offering the
    /// minimal 2-option Yes/No prompt.
    let suggestions: [PermissionSuggestion]
    let rawJSON: String

    /// One line about the call, for the log in Settings.
    var targetDescription: String {
        if let command = toolInput["command"]?.asDisplayString {
            return command
        }
        if let filePath = toolInput["file_path"]?.asDisplayString {
            return filePath
        }
        if let path = toolInput["path"]?.asDisplayString {
            return path
        }
        return toolInput.keys.sorted().joined(separator: ", ")
    }
}

enum ApprovalDecision: Equatable {
    case allow
    /// Allow + apply exactly one of Claude Code's suggestions, e.g. "Always
    /// allow Bash in /project/" or "Switch to acceptEdits".
    case allowWith(PermissionSuggestion)
    /// Allow + hand Claude Code a rewritten `tool_input` — the mechanism
    /// Open Island uses to answer an `AskUserQuestion` (the original tool
    /// input with an `answers` map merged in). Serializes to
    /// `decision.{behavior:"allow", updatedInput:<input>}`.
    case allowWithInput([String: AnyJSON])
    /// The message, if any, tells Claude what to do instead.
    case deny(message: String? = nil)
    /// No answer from Brow: Claude Code's own dialog decides.
    case ask

    /// Hook response body. `PermissionRequest` uses
    /// `hookSpecificOutput.decision.{behavior, updatedPermissions}`. `.ask`
    /// returns an empty body so Claude Code falls back to its native dialog.
    func hookOutputJSON(for approval: PendingApproval) -> String {
        var allowing: [String: Any] = ["behavior": "allow"]
        // Without its input an approved plan goes on waiting in the terminal.
        if approval.toolName == "ExitPlanMode" {
            allowing["updatedInput"] = approval.toolInput.mapValues(\.foundationObject)
        }
        switch self {
        case .allow:
            return Self.responseJSON(decision: allowing)
        case .allowWith(let suggestion):
            allowing["updatedPermissions"] = [suggestion.asResponseDict]
            return Self.responseJSON(decision: allowing)
        case .allowWithInput(let updatedInput):
            return Self.responseJSON(decision: [
                "behavior": "allow",
                "updatedInput": updatedInput.mapValues(\.foundationObject),
            ])
        case .deny(let message):
            var decision: [String: Any] = ["behavior": "deny"]
            // Claude reads this as the result of the tool. Without saying whose
            // words they are it takes them for odd output and ignores them.
            if let message { decision["message"] = "The user denied this request and said: \(message)" }
            return Self.responseJSON(decision: decision)
        case .ask:
            return "{}"
        }
    }

    private static func responseJSON(decision: [String: Any]) -> String {
        let envelope: [String: Any] = [
            "hookSpecificOutput": [
                "hookEventName": "PermissionRequest",
                "decision": decision,
            ]
        ]
        if let data = try? JSONSerialization.data(withJSONObject: envelope,
                                                  options: [.withoutEscapingSlashes]),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny"}}}"#
    }
}

// MARK: - Rules file

struct PermissionRule: Codable, Equatable, Identifiable {
    var id: String { "\(toolName)|\(argMatcher ?? "*")" }

    let toolName: String
    /// Optional matcher against `tool_input.command` (Bash) or
    /// `tool_input.file_path` / `tool_input.path` (Edit / Write / Read).
    /// Matches as a substring; nil matches any call of the tool.
    let argMatcher: String?
    let decision: Decision

    enum Decision: String, Codable {
        case allow
        case deny
    }

    func matches(_ payload: PermissionRequestPayload) -> Bool {
        guard toolName == payload.toolName else { return false }
        guard let matcher = argMatcher, !matcher.isEmpty else { return true }
        let target = payload.toolInput?["command"]?.asDisplayString
            ?? payload.toolInput?["file_path"]?.asDisplayString
            ?? payload.toolInput?["path"]?.asDisplayString
            ?? ""
        return target.contains(matcher)
    }

    static var rulesPath: String {
        (ClaudeCodeHookInstaller.realHomeDirectory as NSString).appendingPathComponent(".brow/rules.json")
    }

    private struct Envelope: Codable {
        let version: Int
        let rules: [PermissionRule]
    }

    static func loadAll() throws -> [PermissionRule] {
        let path = rulesPath
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return [] }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        guard !data.isEmpty else { return [] }
        let env = try JSONDecoder().decode(Envelope.self, from: data)
        return env.rules
    }

    static func saveAll(_ rules: [PermissionRule]) throws {
        let url = URL(fileURLWithPath: rulesPath)
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let env = Envelope(version: 1, rules: rules)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(env)
        try data.write(to: url, options: [.atomic])
    }
}
