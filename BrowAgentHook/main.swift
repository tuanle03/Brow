import Foundation

// Fail-open: any failure logs to stderr and exits 0 so the agent is never blocked.
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("[BrowAgentHook] \(message)\n".utf8))
    exit(0)
}

let args = Array(CommandLine.arguments.dropFirst())

// `brow run|show|done|fail|clear …`, see ActivityCommand.
if args.first?.hasPrefix("--") == false || CommandLine.arguments[0].hasSuffix("/brow") || CommandLine.arguments[0] == "brow" {
    exit(ActivityCommand.run(args.isEmpty ? ["help"] : args))
}

func flag(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

let input = FileHandle.standardInput.readDataToEndOfFile()
guard let payload = try? JSONSerialization.jsonObject(with: input) as? [String: Any] else {
    fail("The hook input is not a JSON object.")
}

// A copy of what Claude Code tells the user's status line, see StatusLineTap.
if args.contains("--limits") {
    if let limits = HookPayload.limits(payload, account: ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"]) {
        BridgePost.post(limits, to: "/limits", timeout: 5)
    }
    exit(0)
}

let event = payload["hook_event_name"] as? String

// A permission request waits for the user; everything else only reports.
let timeout: TimeInterval = event == "PermissionRequest" ? 24 * 60 * 60 : 10
if let response = BridgePost.sendEvent(
    source: flag("--source") ?? "claude",
    payload: HookPayload.trimmed(payload),
    context: HookRuntimeContext.capture(),
    timeout: timeout
) {
    FileHandle.standardOutput.write(response)
}
exit(0)
