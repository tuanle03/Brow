import Foundation

/// Hook events Brow subscribes to. The hook posts JSON to the local HTTP server,
/// which decodes into one of these. Anything else becomes `.unknown`, so it can
/// still be shown in Settings.
enum ClaudeCodeEvent: Equatable {
    case sessionStart(SessionStartPayload)
    case sessionEnd(SessionEndPayload)
    case userPromptSubmit(UserPromptSubmitPayload)
    /// Fires when Claude Code would show its own permission dialog.
    case permissionRequest(PermissionRequestPayload)
    case notification(NotificationPayload)
    case toolStarted(ToolUsePayload)
    /// Successful or not: either way the call is no longer waiting for anyone.
    case toolFinished(ToolUsePayload)
    case subagentStarted(SubagentPayload)
    case subagentStopped(SubagentPayload)
    case stop(StopPayload)
    /// An API error or a limit ended the turn. Fires instead of `Stop`.
    case stopFailed(StopFailurePayload)
    /// The user pressed Esc. Fires instead of `Stop`.
    case interrupted(SubagentPayload)
    case unknown(name: String, rawJSON: String)
}

/// `PreToolUse`, `PostToolUse` and `PostToolUseFailure`.
struct ToolUsePayload: Codable, Equatable {
    let sessionID: String?
    let toolName: String
    let toolInput: [String: AnyJSON]?
    /// `BrowAgentHook` forwards this for `TaskCreate` only: it can be megabytes.
    let toolResponse: AnyJSON?
    let cwd: String?
    /// Set when a subagent makes the call.
    let agentID: String?
    let agentType: String?

    enum CodingKeys: String, CodingKey {
        case sessionID    = "session_id"
        case toolName     = "tool_name"
        case toolInput    = "tool_input"
        case toolResponse = "tool_response"
        case cwd
        case agentID      = "agent_id"
        case agentType    = "agent_type"
    }
}

/// `SubagentStart`, `SubagentStop` and `Interrupt`, which carry nothing else Brow needs.
struct SubagentPayload: Codable, Equatable {
    let sessionID: String?
    let agentID: String?
    let agentType: String?

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case agentID   = "agent_id"
        case agentType = "agent_type"
    }
}

struct StopFailurePayload: Codable, Equatable {
    let sessionID: String?
    /// "rate_limit", "server_error", "authentication_failed", …
    let error: String?
    let errorDetails: String?
    let lastAssistantMessage: String?

    enum CodingKeys: String, CodingKey {
        case sessionID            = "session_id"
        case error
        case errorDetails         = "error_details"
        case lastAssistantMessage = "last_assistant_message"
    }
}

struct PermissionRequestPayload: Codable, Equatable {
    let sessionID: String?
    let toolName: String
    let toolInput: [String: AnyJSON]?
    let toolUseID: String?
    let projectDirectory: String?
    let cwd: String?
    let permissionMode: String?
    /// Claude Code's "Yes, allow X / Switch to acceptEdits / …" entries. Each
    /// suggestion maps to one extra button between "Allow" and "Deny", so
    /// the notch UI can mirror the CLI prompt exactly. Optional because not
    /// every PermissionRequest carries them.
    let permissionSuggestions: [PermissionSuggestion]?
    /// Set when a subagent asks.
    var agentID: String? = nil

    enum CodingKeys: String, CodingKey {
        case sessionID             = "session_id"
        case toolName              = "tool_name"
        case toolInput             = "tool_input"
        case toolUseID             = "tool_use_id"
        case projectDirectory      = "project_dir"
        case cwd
        case permissionMode        = "permission_mode"
        case permissionSuggestions = "permission_suggestions"
        case agentID               = "agent_id"
    }
}

/// One row from Claude Code's `permission_suggestions`: a lasting permission it
/// would offer in its own dialog. Goes back unchanged in `updatedPermissions`
/// when the user picks it.
struct PermissionSuggestion: Codable, Equatable, Identifiable, Sendable {
    var id: String {
        "\(type)|\(destination ?? "")|\(behavior ?? "")|\(mode ?? "")|\(rulesSignature)|\(directories?.joined(separator: ",") ?? "")"
    }

    /// "addRules" | "replaceRules" | "removeRules" | "setMode" | "addDirectories" | "removeDirectories"
    let type: String
    /// "session" | "localSettings" | "projectSettings" | "userSettings"
    let destination: String?
    let behavior: String?         // "allow" (for addRules)
    let rules: [Rule]?
    let mode: String?             // e.g. "acceptEdits" (for setMode)
    var directories: [String]? = nil

    struct Rule: Codable, Equatable, Hashable, Sendable {
        let toolName: String?
        let ruleContent: String?
    }

    private var rulesSignature: String {
        guard let rules else { return "" }
        return rules.map { "\($0.toolName ?? "")=\($0.ruleContent ?? "")" }.joined(separator: ",")
    }

    /// What the button says. The scope is part of it: "always" alone would hide
    /// how far the permission reaches.
    var displayLabel: String {
        switch type {
        case "addRules":
            let rule = rules?.first
            let tool = Self.friendlyTool(rule?.toolName ?? "this tool")
            guard let content = rule?.ruleContent, !content.isEmpty else { return "Allow \(tool) \(scope)" }
            if content.hasSuffix("/**") {
                return "Allow \(tool) in \((String(content.dropLast(3)) as NSString).lastPathComponent)/ \(scope)"
            }
            let more = (rules?.count ?? 1) - 1
            return "Allow \(Self.trimmed(content))\(more > 0 ? " +\(more)" : "") \(scope)"
        case "addDirectories":
            let name = directories?.first.map { ($0 as NSString).lastPathComponent } ?? "this folder"
            return "Allow \(name)/ \(scope)"
        case "setMode":
            switch mode {
            case "acceptEdits": return "Accept all edits \(scope)"
            case "plan":        return "Switch to plan mode"
            case "auto":        return "Switch to auto mode"
            case "default":     return "Ask every time"
            default:            return mode.map { "Switch to \($0)" } ?? "Switch mode"
            }
        default:
            return "Update permissions"
        }
    }

    private var scope: String {
        switch destination {
        case "localSettings", "projectSettings": "in this project"
        case "userSettings": "everywhere"
        default: "for this session"
        }
    }

    private static func friendlyTool(_ name: String) -> String {
        let parts = name.components(separatedBy: "__")
        return parts.count >= 3 && parts[0] == "mcp" ? parts[2...].joined(separator: " ") : name
    }

    private static func trimmed(_ content: String) -> String {
        let line = content.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > 28 ? String(line.prefix(27)) + "…" : line
    }

    /// Re-encode back to the dict shape Claude Code expects in the
    /// `updatedPermissions` response field.
    var asResponseDict: [String: Any] {
        var d: [String: Any] = ["type": type]
        if let destination { d["destination"] = destination }
        if let behavior    { d["behavior"]    = behavior }
        if let mode        { d["mode"]        = mode }
        if let directories { d["directories"] = directories }
        if let rules {
            d["rules"] = rules.map { rule -> [String: String] in
                var r: [String: String] = [:]
                if let t = rule.toolName    { r["toolName"]    = t }
                if let c = rule.ruleContent { r["ruleContent"] = c }
                return r
            }
        }
        return d
    }
}

struct NotificationPayload: Codable, Equatable {
    let sessionID: String?
    let message: String
    let projectDirectory: String?

    enum CodingKeys: String, CodingKey {
        case sessionID        = "session_id"
        case message
        case projectDirectory = "project_dir"
    }
}

/// Fires when a Claude Code session begins (new, resumed, or post-compact).
/// Brow uses this to populate the Sessions list the instant a CLI session
/// starts, instead of waiting for the first permission/notification event.
struct SessionStartPayload: Codable, Equatable {
    let sessionID: String?
    let cwd: String?
    let projectDirectory: String?
    /// "startup" | "resume" | "clear" | "compact"
    let source: String?
    let model: String?
    /// The name the user gave the session, if any.
    let sessionTitle: String?

    enum CodingKeys: String, CodingKey {
        case sessionID         = "session_id"
        case cwd
        case projectDirectory  = "project_dir"
        case source
        case model
        case sessionTitle      = "session_title"
    }
}

/// Fires when a session terminates (logout, /clear, exit, …). Brow removes
/// it from the Sessions list so the notch shows current state.
struct SessionEndPayload: Codable, Equatable {
    let sessionID: String?
    let cwd: String?
    let projectDirectory: String?
    /// "clear" | "resume" | "logout" | "prompt_input_exit" | "bypass_permissions_disabled" | "other"
    let reason: String?

    enum CodingKeys: String, CodingKey {
        case sessionID         = "session_id"
        case cwd
        case projectDirectory  = "project_dir"
        case reason
    }
}

/// Fires every time a prompt is submitted to Claude Code. Brow uses
/// the latest prompt as the "You: …" subtitle in the Monitor row so the
/// task list reads like a TODO list of asks. Only the text is meaningful
/// for us; we don't echo anything back to Claude.
struct UserPromptSubmitPayload: Codable, Equatable {
    let sessionID: String?
    let prompt: String
    let cwd: String?
    /// The name the user gave the session, if any.
    let sessionTitle: String?

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case prompt
        case cwd
        case sessionTitle = "session_title"
    }

    /// The hook also fires for turns Claude Code starts on its own (a finished
    /// background task, a subagent reporting back). Nothing in the payload says
    /// so except how the text begins.
    var isFromUser: Bool {
        let text = prompt.drop(while: \.isWhitespace)
        return !Self.injectedOpenings.contains { text.hasPrefix($0) }
    }

    private static let injectedOpenings = [
        "<task-notification", "<agent-message", "<teammate-message", "<cross-session-message",
        "<system-reminder", "<local-command-", "<command-name", "<command-message", "<bash-",
        "[MESSAGE FROM NON-USER SOURCE", "[SYSTEM NOTIFICATION - NOT USER INPUT",
        "[Your previous response had no visible output",
    ]
}

/// Fires when Claude finishes its response and yields back to the user.
/// `cwd` labels it with the project the response came from.
struct StopPayload: Codable, Equatable {
    let sessionID: String?
    let cwd: String?
    let projectDirectory: String?
    /// Text of Claude's final response. Older Claude Code versions leave it out.
    let lastAssistantMessage: String?
    /// What goes on after the turn. Older Claude Code versions leave it out.
    let backgroundTasks: [BackgroundTask]?

    enum CodingKeys: String, CodingKey {
        case sessionID            = "session_id"
        case cwd
        case projectDirectory     = "project_dir"
        case lastAssistantMessage = "last_assistant_message"
        case backgroundTasks      = "background_tasks"
    }

    struct BackgroundTask: Codable, Equatable {
        let id: String
        let type: String?
        let status: String?
        let description: String?
        let command: String?
        let agentType: String?

        enum CodingKeys: String, CodingKey {
            case id, type, status, description, command
            case agentType = "agent_type"
        }

        /// Agents report back and start a new turn when they finish.
        var isAgent: Bool { type == "subagent" || type == "workflow" }

        var name: String {
            [description, command, agentType, type].compactMap { $0 }.first { !$0.isEmpty } ?? "Background task"
        }
    }
}

/// Bridges arbitrary JSON values from hook payloads — Claude Code's
/// `tool_input` can hold strings, numbers, bools, nested objects, arrays.
/// We don't need to interpret most of it yet; we just need to preserve and
/// echo it back. AnyJSON keeps decode/encode round-tripping safe.
enum AnyJSON: Codable, Equatable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case object([String: AnyJSON])
    case array([AnyJSON])
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let v = try? c.decode(Bool.self)              { self = .bool(v); return }
        if let v = try? c.decode(Int.self)               { self = .int(v); return }
        if let v = try? c.decode(Double.self)            { self = .double(v); return }
        if let v = try? c.decode(String.self)            { self = .string(v); return }
        if let v = try? c.decode([String: AnyJSON].self) { self = .object(v); return }
        if let v = try? c.decode([AnyJSON].self)         { self = .array(v); return }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported JSON value")
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null:           try c.encodeNil()
        case .bool(let v):    try c.encode(v)
        case .int(let v):     try c.encode(v)
        case .double(let v):  try c.encode(v)
        case .string(let v):  try c.encode(v)
        case .object(let v):  try c.encode(v)
        case .array(let v):   try c.encode(v)
        }
    }

    /// Best-effort short rendering for UI / logs (e.g. "Bash" tool's command
    /// argument). Falls back to JSON for non-string values.
    var asDisplayString: String {
        switch self {
        case .string(let s): return s
        case .int(let i):    return "\(i)"
        case .double(let d): return "\(d)"
        case .bool(let b):   return "\(b)"
        case .null:          return "null"
        case .array, .object:
            let enc = JSONEncoder()
            enc.outputFormatting = []
            return (try? String(data: enc.encode(self), encoding: .utf8)) ?? "?"
        }
    }

    /// Plain Foundation value (`String`/`Int`/`[String: Any]`/…) suitable for
    /// `JSONSerialization`. Used to fold a decoded `tool_input` back into the
    /// `updatedInput` hook response for answered `AskUserQuestion` prompts.
    var foundationObject: Any {
        switch self {
        case .string(let v): return v
        case .int(let v):    return v
        case .double(let v): return v
        case .bool(let v):   return v
        case .null:          return NSNull()
        case .array(let v):  return v.map(\.foundationObject)
        case .object(let v): return v.mapValues(\.foundationObject)
        }
    }
}

/// Decoded shell wrapper around an incoming event. Carries the raw JSON
/// string so the debug Settings panel can echo it verbatim for diagnosing
/// hook-script issues.
struct ClaudeCodeIncomingEvent {
    let receivedAt: Date
    let hookName: String
    let event: ClaudeCodeEvent
    let rawJSON: String

    /// Every hook names its session and that session's transcript file.
    var transcript: (sessionID: String, path: String)? {
        struct Common: Decodable { let session_id: String; let transcript_path: String }
        guard let common = try? JSONDecoder().decode(Common.self, from: Data(rawJSON.utf8)) else { return nil }
        return (common.session_id, common.transcript_path)
    }

    static func decode(from data: Data) -> ClaudeCodeIncomingEvent? {
        guard let rawString = String(data: data, encoding: .utf8) else { return nil }
        let decoder = JSONDecoder()
        struct Envelope: Decodable { let hook_event_name: String? }
        guard let envelope = try? decoder.decode(Envelope.self, from: data) else {
            return ClaudeCodeIncomingEvent(
                receivedAt: Date(),
                hookName: "unknown",
                event: .unknown(name: "unknown", rawJSON: rawString),
                rawJSON: rawString
            )
        }
        let name = envelope.hook_event_name ?? "unknown"
        func payload<P: Decodable>(_ make: (P) -> ClaudeCodeEvent) -> ClaudeCodeEvent {
            (try? decoder.decode(P.self, from: data)).map(make) ?? .unknown(name: name, rawJSON: rawString)
        }
        let event: ClaudeCodeEvent = switch name {
        case "SessionStart":      payload(ClaudeCodeEvent.sessionStart)
        case "SessionEnd":        payload(ClaudeCodeEvent.sessionEnd)
        case "UserPromptSubmit":  payload(ClaudeCodeEvent.userPromptSubmit)
        case "PermissionRequest": payload(ClaudeCodeEvent.permissionRequest)
        case "Notification":      payload(ClaudeCodeEvent.notification)
        case "PreToolUse":        payload(ClaudeCodeEvent.toolStarted)
        case "PostToolUse",
             "PostToolUseFailure": payload(ClaudeCodeEvent.toolFinished)
        case "SubagentStart":     payload(ClaudeCodeEvent.subagentStarted)
        case "SubagentStop":      payload(ClaudeCodeEvent.subagentStopped)
        case "Stop":              payload(ClaudeCodeEvent.stop)
        case "StopFailure":       payload(ClaudeCodeEvent.stopFailed)
        case "Interrupt":         payload(ClaudeCodeEvent.interrupted)
        default:                  .unknown(name: name, rawJSON: rawString)
        }
        return ClaudeCodeIncomingEvent(
            receivedAt: Date(),
            hookName: name,
            event: event,
            rawJSON: rawString
        )
    }
}
