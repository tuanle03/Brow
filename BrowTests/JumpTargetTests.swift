import XCTest
@testable import Brow

/// Where a session runs: turning the hook's raw hints into a safe `JumpTarget`,
/// and keeping it current through `ClaudeEventMapping` + `SessionState`.
final class JumpTargetTests: XCTestCase {
    private typealias Context = AgentBridgeEnvelope.HookRuntimeContextDTO
    private let uuid = "8FFC0EEC-EED7-4C13-82D4-A94C7A0D17D8"

    // MARK: - Terminal identity

    func testTerminalProgramNamesBecomeBundleIDs() {
        XCTAssertEqual(JumpTarget.bundleID(terminalProgram: "iTerm.app", bundleID: nil), "com.googlecode.iterm2")
        XCTAssertEqual(JumpTarget.bundleID(terminalProgram: "Apple_Terminal", bundleID: nil), "com.apple.Terminal")
        XCTAssertEqual(JumpTarget.bundleID(terminalProgram: "tmux", bundleID: nil), "")
        XCTAssertEqual(JumpTarget.bundleID(terminalProgram: nil, bundleID: nil), "")
        // Cursor calls itself "vscode"; only the bundle id tells them apart.
        XCTAssertEqual(
            JumpTarget.bundleID(terminalProgram: "vscode", bundleID: "com.todesktop.230313mzl4w4u92"),
            "com.todesktop.230313mzl4w4u92"
        )
    }

    // MARK: - Building a target

    func testITermSessionIDLosesItsPositionPrefix() {
        let context = Context(terminalApp: "iTerm.app", tty: "/dev/ttys010", terminalSessionID: "w1t1p0:\(uuid)")
        let target = JumpTarget(context: context, cwd: "/Users/me/shop")
        XCTAssertEqual(target?.terminalSessionID, uuid)
        XCTAssertEqual(target?.terminalTTY, "/dev/ttys010")
        XCTAssertEqual(target?.workspaceName, "shop")
        XCTAssertNil(target?.tmuxTarget)
    }

    func testInsideTmuxTheInheritedTabIDIsDropped() {
        let context = Context(
            terminalApp: "tmux", tty: "/dev/ttys007", terminalSessionID: "w1t1p0:\(uuid)",
            tmuxSocket: "/private/tmp/tmux-501/default", tmuxPane: "%221"
        )
        let target = JumpTarget(context: context, cwd: nil)
        XCTAssertEqual(target?.tmuxTarget, "%221")
        XCTAssertEqual(target?.tmuxSocketPath, "/private/tmp/tmux-501/default")
        XCTAssertNil(target?.terminalSessionID)
    }

    func testMalformedValuesAreDropped() {
        XCTAssertNil(JumpTarget(context: Context(tty: "/dev/ttys001\" & (do shell script \"id\") & \""), cwd: nil))
        XCTAssertNil(JumpTarget(context: Context(tmuxSocket: "/tmp/s", tmuxPane: "%1;kill-server"), cwd: nil))
        XCTAssertNil(JumpTarget(context: Context(tmuxSocket: "/tmp/$(id)", tmuxPane: "%1"), cwd: nil))
        let badID = Context(terminalApp: "iTerm.app", terminalSessionID: "x\" then beep")
        XCTAssertNil(JumpTarget(context: badID, cwd: nil)?.terminalSessionID)
    }

    // MARK: - Keeping it current

    private func events(_ json: String, _ context: Context?, at seconds: TimeInterval) throws -> [AgentEvent] {
        let decoded = try XCTUnwrap(ClaudeCodeIncomingEvent.decode(from: Data(json.utf8)))
        let stamped = ClaudeCodeIncomingEvent(
            receivedAt: Date(timeIntervalSince1970: seconds), hookName: decoded.hookName,
            event: decoded.event, rawJSON: decoded.rawJSON
        )
        return ClaudeEventMapping.mapClaudeEvent(stamped, context: context)
    }

    private func apply(_ events: [AgentEvent], to state: inout SessionState) {
        events.forEach { state.apply($0) }
    }

    private func prompt(_ text: String) -> String {
        #"{"hook_event_name":"UserPromptSubmit","session_id":"s1","prompt":"\#(text)","cwd":"/Users/me/shop"}"#
    }

    private let stop = #"{"hook_event_name":"Stop","session_id":"s1","cwd":"/Users/me/shop"}"#
    private let compact = #"{"hook_event_name":"SessionStart","session_id":"s1","cwd":"/Users/me/shop","source":"compact"}"#

    func testSessionMetMidFlightGetsATargetAndFollowsMoves() throws {
        var state = SessionState()
        let first = Context(tmuxSocket: "/tmp/s", tmuxPane: "%1")
        apply(try events(prompt("Fix rounding"), first, at: 1), to: &state)
        XCTAssertEqual(state.sessionsByID["s1"]?.jumpTarget?.tmuxTarget, "%1")

        apply(try events(stop, Context(tmuxSocket: "/tmp/s", tmuxPane: "%2"), at: 2), to: &state)
        XCTAssertEqual(state.sessionsByID["s1"]?.jumpTarget?.tmuxTarget, "%2")
        XCTAssertEqual(state.sessionsByID["s1"]?.phase, .completed)
    }

    func testStopForAnUnknownSessionCreatesNothing() throws {
        var state = SessionState()
        apply(try events(stop, Context(tmuxSocket: "/tmp/s", tmuxPane: "%1"), at: 1), to: &state)
        XCTAssertTrue(state.sessionsByID.isEmpty)
    }

    func testOpeningPromptSurvivesLaterPromptsAndCompaction() throws {
        var state = SessionState()
        let context = Context(tmuxSocket: "/tmp/s", tmuxPane: "%1")
        apply(try events(prompt("Fix rounding"), context, at: 1), to: &state)
        apply(try events(prompt("Now add tests"), context, at: 2), to: &state)
        apply(try events(compact, nil, at: 3), to: &state)
        let session = try XCTUnwrap(state.sessionsByID["s1"])
        XCTAssertEqual(session.claudeMetadata?.initialUserPrompt, "Fix rounding")
        XCTAssertEqual(session.claudeMetadata?.lastUserPrompt, "Now add tests")
        XCTAssertEqual(session.jumpTarget?.tmuxTarget, "%1")
    }
}
