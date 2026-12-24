import XCTest
@testable import Brow

/// The real `BrowAgentHook` program against a real bridge, over a socket.
@MainActor
final class HookRoundTripTests: XCTestCase {
    private var bridge: ClaudeCodeBridge!
    private var port: UInt16 = 0
    private let sessionID = "hook-\(UUID().uuidString)"
    private let store = ClaudeCodeStore(rules: [])
    private var session: AgentSession? { AIAppModel.shared.state.sessionsByID[sessionID] }

    override func setUp() async throws {
        // Below the range macOS hands out to outgoing connections.
        port = UInt16.random(in: 30_000..<49_000)
        bridge = ClaudeCodeBridge(port: port, store: store)
        bridge.start()
        try await wait("the bridge to listen") { self.bridge.isListening || self.bridge.lastError != nil }
        XCTAssertNil(bridge.lastError)
    }

    override func tearDown() async throws {
        store.withdrawAll(sessionID: sessionID)
        bridge.stop()
        AIAppModel.shared.state.sessionsByID[sessionID] = nil
        AIAppModel.shared.activities = ActivityList()
        AIAppModel.shared.usage = UsageLimits()
        AttentionCenter.shared.dismissFinished()
    }

    private func wait(_ what: String, until condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Waited 5 s for \(what)")
    }

    private struct Running {
        let process: Process
        let output: Pipe

        func result() async -> (output: String, code: Int32) {
            await Task.detached {
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                return (String(decoding: data, as: UTF8.self), process.terminationStatus)
            }.value
        }
    }

    private func run(
        _ arguments: [String], input: [String: Any]? = nil, environment: [String: String] = [:]
    ) throws -> Running {
        let process = Process()
        let (stdin, stdout) = (Pipe(), Pipe())
        process.executableURL = try XCTUnwrap(ManagedHookBinary.bundledURL)
        process.arguments = arguments
        process.environment = ["BROW_PORT": "\(port)", "PATH": "/bin:/usr/bin"].merging(environment) { $1 }
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        try process.run()
        if let input { stdin.fileHandleForWriting.write(try JSONSerialization.data(withJSONObject: input)) }
        try stdin.fileHandleForWriting.close()
        return Running(process: process, output: stdout)
    }

    private func hook(_ event: String, _ fields: [String: Any] = [:]) throws -> Running {
        let base: [String: Any] = ["hook_event_name": event, "session_id": sessionID, "cwd": "/work/shop"]
        return try run(["--source", "claude"], input: base.merging(fields) { $1 })
    }

    private let call: [String: Any] = ["tool_name": "BrowTestTool", "tool_input": ["target": "a"]]

    private var waiting: [PendingApproval] { store.pending.filter { $0.sessionID == sessionID } }

    // MARK: -

    func testAnAnswerReachesClaudeCode() async throws {
        _ = await try hook("UserPromptSubmit", ["prompt": "Go"]).result()
        let request = try hook("PermissionRequest", call)
        try await wait("the request") { !self.waiting.isEmpty }
        XCTAssertEqual(session?.phase, .waitingForApproval)
        XCTAssertEqual(session?.asks.first?.id, waiting.first?.id.uuidString, "the card and the connection share an id")

        store.decide(try XCTUnwrap(waiting.first?.id), as: .deny(message: "Not today"))
        let (output, code) = await request.result()
        XCTAssertEqual(code, 0)
        XCTAssertTrue(output.contains(#""behavior":"deny""#), output)
        XCTAssertTrue(output.contains("Not today"), output)
        try await wait("the session to go on") { self.session?.phase == .running }
    }

    /// Esc in the terminal ends the hook.
    func testAnInterruptedHookTakesItsRequestAway() async throws {
        let request = try hook("PermissionRequest", call)
        try await wait("the request") { !self.waiting.isEmpty }
        request.process.terminate()
        try await wait("the request to go away") { self.waiting.isEmpty }
        try await wait("the card to go away") { self.session?.asks.isEmpty == true }
    }

    func testAnsweringInTheTerminalTakesTheRequestAway() async throws {
        let request = try hook("PermissionRequest", call)
        try await wait("the request") { !self.waiting.isEmpty }
        _ = await try hook("PostToolUse", call.merging(["tool_response": "done"]) { $1 }).result()
        try await wait("the request to go away") { self.waiting.isEmpty }
        let (output, _) = await request.result()
        XCTAssertEqual(output.trimmingCharacters(in: .whitespacesAndNewlines), "{}")
        XCTAssertFalse(bridge.lastEvent?.rawJSON.contains("tool_response") ?? true)
    }

    /// Claude Code reports a command only when it is done, which can take hours.
    func testACommandStartedFromTheTerminalTakesTheRequestAway() async throws {
        let command = "sleep 20 && echo 'it is done'"
        let request = try hook("PermissionRequest", ["tool_name": "Bash", "tool_input": ["command": command]])
        try await wait("the request") { !self.waiting.isEmpty }
        // This process stands in for Claude Code: it started the hook as well.
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/zsh")
        shell.arguments = ["-c", "true && eval '\(command.replacingOccurrences(of: "'", with: #"'"'"'"#))' < /dev/null"]
        shell.standardOutput = FileHandle.nullDevice
        try shell.run()
        defer { shell.terminate() }
        try await wait("the request to go away") { self.waiting.isEmpty }
        _ = await request.result()
    }

    func testOnlyTheSameCommandCounts() {
        let line = #"/bin/zsh -c source snapshot.sh && eval 'git commit -m "it'"'"'s"' < /dev/null"#
        XCTAssertTrue(CommandProbe.matches(commandLine: line, command: #"git commit -m "it's""#))
        XCTAssertFalse(CommandProbe.matches(commandLine: line, command: "commit"))
        XCTAssertFalse(CommandProbe.matches(commandLine: line, command: "git push"))
        XCTAssertFalse(CommandProbe.matches(commandLine: line, command: "…"))
    }

    func testWithoutBrowTheHookSaysNothing() async throws {
        bridge.stop()
        let (output, code) = await try hook("PermissionRequest", call).result()
        XCTAssertEqual(output, "")
        XCTAssertEqual(code, 0)
    }

    // MARK: - Usage limits

    func testTheStatusLineReportsTheLimits() async throws {
        let resets = Int(Date().addingTimeInterval(3_600).timeIntervalSince1970)
        let input: [String: Any] = [
            "session_id": sessionID, "rate_limits": ["five_hour": ["used_percentage": 82, "resets_at": resets]],
        ]
        let (output, code) = await try run(["--limits"], input: input, environment: ["CLAUDE_CONFIG_DIR": "/x/work"]).result()
        XCTAssertEqual(output, "")
        XCTAssertEqual(code, 0)
        let account = try XCTUnwrap(AIAppModel.shared.usage.current(at: .now).first)
        XCTAssertEqual(account.name, "work")
        XCTAssertEqual(account.fiveHours?.used, 82)
        XCTAssertEqual(AttentionCenter.shared.finished?.kind, .limit)
        XCTAssertNil(session, "A status line is no session event")
    }

    // MARK: - brow

    func testShowingAndFinishingAnActivity() async throws {
        let show = await try run(["show", "deploy", "Deploying", "--progress", "40", "--url", "https://example.com"]).result()
        XCTAssertEqual(show.code, 0)
        XCTAssertEqual(AIAppModel.shared.activities.items.first?.progress, 0.4)
        _ = await try run(["done", "deploy", "--detail", "v2 is live"]).result()
        XCTAssertEqual(AIAppModel.shared.activities.items.first?.state, .done)
        XCTAssertEqual(AttentionCenter.shared.finished?.detail, "v2 is live")
        _ = await try run(["clear", "deploy"]).result()
        XCTAssertTrue(AIAppModel.shared.activities.items.isEmpty)
    }

    /// `brow run` stands in for the command, in scripts too.
    func testRunKeepsOutputAndExitCode() async throws {
        let (output, code) = await try run(["run", "--title", "Tests", "--", "sh", "-c", "echo hello; exit 3"]).result()
        XCTAssertEqual(output, "hello\n")
        XCTAssertEqual(code, 3)
        XCTAssertEqual(AIAppModel.shared.activities.items.first?.title, "Tests")
        XCTAssertEqual(AIAppModel.shared.activities.items.first?.state, .failed)
    }

    func testKillingRunEndsTheCommand() async throws {
        let running = try run(["run", "--", "sleep", "30"])
        try await wait("the activity") { !AIAppModel.shared.activities.items.isEmpty }
        // The command itself starts right after the first report.
        try await Task.sleep(for: .milliseconds(300))
        running.process.terminate()
        let (_, code) = await running.result()
        XCTAssertEqual(code, SIGTERM)
        XCTAssertEqual(running.process.terminationReason, .uncaughtSignal)
        XCTAssertEqual(AIAppModel.shared.activities.items.first?.state, .failed)
    }

    func testAScriptGoesOnWithoutBrow() async throws {
        bridge.stop()
        let show = await try run(["show", "x", "Deploying"]).result()
        XCTAssertEqual(show.code, 0)
        let (output, code) = await try run(["run", "--", "echo", "hi"]).result()
        XCTAssertEqual(output, "hi\n")
        XCTAssertEqual(code, 0)
    }

    func testWrongUsageIsAnError() async throws {
        for arguments in [["show", "x"], ["run"], ["show", "x", "y", "--progress", "200"], ["nonsense"]] {
            let result = await try run(arguments).result()
            XCTAssertEqual(result.code, 64, arguments.joined(separator: " "))
        }
        XCTAssertTrue(AIAppModel.shared.activities.items.isEmpty)
    }
}
