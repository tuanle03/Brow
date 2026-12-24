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

    /// The limits of the account, out of what Claude Code tells its status line. Nil
    /// if there are none: with an API key, and before the first answer.
    static func limits(_ statusLine: [String: Any], account: String?) -> [String: Any]? {
        let limits = statusLine["rate_limits"] as? [String: Any] ?? [:]
        var body = limits.filter { ["five_hour", "seven_day"].contains($0.key) }
        guard !body.isEmpty else { return nil }
        body["account"] = account
        body["session"] = statusLine["session_id"]
        body["api_time"] = (statusLine["cost"] as? [String: Any])?["total_api_duration_ms"]
        return body
    }
}
