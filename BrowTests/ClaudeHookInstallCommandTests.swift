import XCTest
@testable import Brow

final class ClaudeHookInstallCommandTests: XCTestCase {
    func testHookCommandWrapsBinaryPathWithSourceFlag() {
        let command = ClaudeCodeHookInstaller.hookCommand(binaryPath: "/tmp/x/BrowAgentHook")
        XCTAssertEqual(command, "'/tmp/x/BrowAgentHook' --source claude")
    }

    /// Every currently-installed Brow user has this exact inline-curl string
    /// in ~/.claude/settings.json from before the BrowAgentHook binary swap.
    /// If isOurCommand stops recognizing it, upgrade's install()/uninstall()
    /// silently leave it in place instead of sweeping it — the old curl hook
    /// and the new binary hook both fire per event.
    func testIsOurCommandRecognizesLegacyCurlCommand() {
        XCTAssertTrue(ClaudeCodeHookInstaller.isOurCommand(ClaudeCodeHookInstaller.legacyCurlCommand))
    }

    // MARK: - Settings file

    private func command(_ settings: [String: Any], _ event: String) -> [[String: Any]] {
        ((settings["hooks"] as? [String: Any])?[event] as? [[String: Any]] ?? [])
            .flatMap { $0["hooks"] as? [[String: Any]] ?? [] }
    }

    func testInstallingKeepsOtherHooksAndSettings() throws {
        var settings: ClaudeCodeHookInstaller.Settings = [
            "model": "opus",
            "hooks": ["PreToolUse": [["matcher": "Bash", "hooks": [["type": "command", "command": "other-tool"]]]]],
        ]
        ClaudeCodeHookInstaller.attachOurHook(to: &settings, binaryPath: ManagedHookBinary.installedURL.path)

        XCTAssertEqual(settings["model"] as? String, "opus")
        XCTAssertEqual(command(settings, "PreToolUse").compactMap { $0["command"] as? String }.first, "other-tool")
        XCTAssertEqual(command(settings, "PreToolUse").count, 2)
        XCTAssertTrue(ClaudeCodeHookInstaller.isUpToDate(settings))
    }

    func testUpdatingKeepsAHookInTheSameEntry() {
        let ours = ["type": "command", "command": ClaudeCodeHookInstaller.currentHookCommand]
        let theirs = ["type": "command", "command": "say done"]
        var settings: ClaudeCodeHookInstaller.Settings = ["hooks": ["Stop": [["matcher": "*", "hooks": [ours, theirs]]]]]
        ClaudeCodeHookInstaller.attachOurHook(to: &settings, binaryPath: ManagedHookBinary.installedURL.path)
        let commands = command(settings, "Stop").compactMap { $0["command"] as? String }
        XCTAssertEqual(commands.sorted(), [ClaudeCodeHookInstaller.currentHookCommand, "say done"].sorted())
    }

    /// Nothing Brow only listens to may slow Claude Code down, and a request must
    /// be able to wait for the user longer than Claude Code's ten minutes.
    func testReportsRunBesideTheAgentAndRequestsWait() {
        var settings: ClaudeCodeHookInstaller.Settings = [:]
        ClaudeCodeHookInstaller.attachOurHook(to: &settings, binaryPath: ManagedHookBinary.installedURL.path)
        for event in ["PreToolUse", "PostToolUse", "PostToolUseFailure"] {
            XCTAssertEqual(command(settings, event).first?["async"] as? Bool, true, event)
        }
        let request = command(settings, "PermissionRequest").first
        XCTAssertNil(request?["async"])
        XCTAssertEqual(request?["timeout"] as? Int, 86_400)
    }

    func testHooksOfAnEarlierVersionAreOutdated() {
        let ours = ["type": "command", "command": ClaudeCodeHookInstaller.currentHookCommand]
        let old = ["SessionStart", "Stop", "PermissionRequest"].reduce(into: [String: Any]()) {
            $0[$1] = [["matcher": "*", "hooks": [ours]]]
        }
        XCTAssertFalse(ClaudeCodeHookInstaller.isUpToDate(["hooks": old]))
    }

    // MARK: - What the hook sends

    func testToolResultsAreNotSent() {
        let read: [String: Any] = ["tool_name": "Read", "tool_input": ["file_path": "/a"], "tool_response": "secret"]
        XCTAssertNil(HookPayload.trimmed(read)["tool_response"])
        XCTAssertNotNil(HookPayload.trimmed(read)["tool_input"])
        let task: [String: Any] = ["tool_name": "TaskCreate", "tool_response": ["task": ["id": "1"]]]
        XCTAssertNotNil(HookPayload.trimmed(task)["tool_response"])
    }
}
