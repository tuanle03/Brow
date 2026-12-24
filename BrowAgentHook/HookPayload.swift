import Foundation

enum HookPayload {
    /// Leaves out what tools returned. It can be megabytes, it may be private, and
    /// Brow only needs the id Claude Code gives a new task.
    static func trimmed(_ payload: [String: Any]) -> [String: Any] {
        guard payload["tool_name"] as? String != "TaskCreate" else { return payload }
        var payload = payload
        payload.removeValue(forKey: "tool_response")
        return payload
    }
}
