import XCTest
@testable import Brow

final class StatusLineTapTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("brow tap \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// Runs it the way Claude Code does.
    private func shell(_ command: String, input: String) throws -> (output: String, code: Int32) {
        let process = Process(), (stdin, stdout) = (Pipe(), Pipe())
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        try process.run()
        stdin.fileHandleForWriting.write(Data(input.utf8))
        try stdin.fileHandleForWriting.close()
        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (String(decoding: output, as: UTF8.self), process.terminationStatus)
    }

    private let originals = [
        "cat", "python3 -c 'import sys; print(sys.stdin.read())'", "cat; echo two   # a comment",
        "x=$(cat) && printf '%s\\n' \"$x\" | tr a-z A-Z", "cat >/dev/null; exit 3", "",
    ]

    func testTheStatusLineStaysTheSame() throws {
        let input = #"{"a": "it's 100% \"fine\" $HOME `date` \n é", "b": 1}"#
        for binary in ["/nowhere/BrowAgentHook", "/usr/bin/false", "/bin/cat"] {
            for original in originals {
                let wrapped = StatusLineTap.command(around: original, binaryPath: binary)
                let (before, after) = (try shell(original, input: input), try shell(wrapped, input: input))
                XCTAssertEqual(after.output, before.output, "\(binary): \(original)")
                XCTAssertEqual(after.code, before.code, "\(binary): \(original)")
                XCTAssertEqual(StatusLineTap.original(in: wrapped), original)
            }
        }
        XCTAssertNil(StatusLineTap.original(in: "python3 statusline.py"))
    }

    /// A Brow that hangs must not hold up the terminal.
    func testDoesNotWaitForBrow() throws {
        let slow = folder.appendingPathComponent("slow")
        try "#!/bin/sh\nsleep 5\n".write(to: slow, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: slow.path)
        let start = Date()
        XCTAssertEqual(try shell(StatusLineTap.command(around: "cat", binaryPath: slow.path), input: "x").output, "x")
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }

    func testBrowGetsACopy() throws {
        let copy = folder.appendingPathComponent("copy"), tool = folder.appendingPathComponent("tool")
        try "#!/bin/sh\necho \"$1\" > '\(copy.path).tmp'; cat >> '\(copy.path).tmp'; mv '\(copy.path).tmp' '\(copy.path)'\n"
            .write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        _ = try shell(StatusLineTap.command(around: "cat", binaryPath: tool.path), input: #"{"n": 1}"#)
        for _ in 0..<200 where !FileManager.default.fileExists(atPath: copy.path) { usleep(10_000) }
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), "--limits\n{\"n\": 1}")
    }

    // MARK: - Settings file

    private typealias Settings = ClaudeCodeHookInstaller.Settings
    private func json(_ settings: Settings) throws -> Data { try JSONSerialization.data(withJSONObject: settings, options: .sortedKeys) }

    func testTurningItOffRestoresTheSettings() throws {
        let all: [Settings] = [
            ["model": "opus"],
            ["statusLine": ["type": "command", "command": "python3 ~/statusline.py", "padding": 2, "refreshInterval": 5]],
        ]
        for before in all {
            var settings = before
            XCTAssertFalse(StatusLineTap.isAttached(to: settings))
            for _ in 0..<2 { // Twice is the same as once.
                try StatusLineTap.attach(to: &settings, binaryPath: "/x/BrowAgentHook")
                XCTAssertTrue(StatusLineTap.isAttached(to: settings))
            }
            StatusLineTap.detach(from: &settings)
            XCTAssertEqual(try json(settings), try json(before))
        }
    }

    func testLeavesAStatusLineItDoesNotKnow() throws {
        let before: Settings = ["statusLine": ["type": "something-new", "value": 1]]
        var settings = before
        XCTAssertThrowsError(try StatusLineTap.attach(to: &settings, binaryPath: "/x/BrowAgentHook"))
        StatusLineTap.detach(from: &settings)
        XCTAssertEqual(try json(settings), try json(before))
    }
}
