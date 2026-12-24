import XCTest
@testable import Brow

final class RequestPreviewTests: XCTestCase {
    private func preview(_ tool: String, _ input: [String: AnyJSON]) -> RequestPreview {
        RequestPreview(PermissionRequest(id: "p", title: "", summary: "Summary", affectedPath: "", toolName: tool, toolInput: input))
    }

    func testACommandIsShownInFull() {
        let command = "cat <<EOF > /etc/hosts\n" + String(repeating: "line\n", count: 50) + "EOF && rm -rf ~"
        XCTAssertEqual(
            preview("Bash", ["command": .string(command), "description": .string("Update hosts")]),
            .command(command, purpose: "Update hosts")
        )
    }

    func testAnEditIsADiff() {
        XCTAssertEqual(
            preview("Edit", ["file_path": .string("/a.rb"), "old_string": .string("a\nb\nc"), "new_string": .string("a\nx\nc")]),
            .diff(path: "/a.rb", lines: [
                .init(kind: .same, text: "a"), .init(kind: .removed, text: "b"),
                .init(kind: .added, text: "x"), .init(kind: .same, text: "c"),
            ])
        )
    }

    /// Whatever the diff looks like, both versions must be readable from it.
    func testADiffKeepsBothVersions() {
        let cases = [("", "new"), ("old", ""), ("a\nb", "b\na"), ("x\nx\ny", "x\ny\ny\nz"), ("same", "same")]
        for (old, new) in cases {
            let lines = RequestPreview.diff(from: old, to: new)
            XCTAssertEqual(lines.filter { $0.kind != .added }.map(\.text).joined(separator: "\n"), old)
            XCTAssertEqual(lines.filter { $0.kind != .removed }.map(\.text).joined(separator: "\n"), new)
        }
    }

    func testALongFileSaysHowMuchIsLeftOut() {
        let content = (1...500).map(String.init).joined(separator: "\n")
        guard case let .diff(_, lines) = preview("Write", ["file_path": .string("/a"), "content": .string(content)]) else {
            return XCTFail("expected a diff")
        }
        XCTAssertEqual(lines.count, 401)
        XCTAssertEqual(lines.last?.text, "… 100 more lines")
    }

    func testOtherToolsListTheirInputs() {
        XCTAssertEqual(
            preview("mcp__db__query", ["sql": .string("drop table x"), "db": .string("prod")]),
            .fields([.init(name: "db", value: "prod"), .init(name: "sql", value: "drop table x")])
        )
        XCTAssertEqual(preview("Unknown", [:]), .fields([.init(name: "", value: "Summary")]))
    }

    // MARK: - Markdown

    func testMarkdownBlocks() {
        let blocks = MarkdownBlock.parse("""
            ## Done
            Fixed the
            race.

            - one
              - two
            3. three

            ```swift
            let a = 1

            let b = 2
            ```
            | a | b |
            |---|---|
            | 1 | 2 |
            """)
        XCTAssertEqual(blocks, [
            .heading("Done"),
            .paragraph("Fixed the race."),
            .item(marker: "•", text: "one", level: 0),
            .item(marker: "•", text: "two", level: 1),
            .item(marker: "3.", text: "three", level: 0),
            .code("let a = 1\n\nlet b = 2"),
            .table([["a", "b"], ["1", "2"]]),
        ])
    }

    func testAnUnfinishedCodeBlockIsKept() {
        XCTAssertEqual(MarkdownBlock.parse("```\nls"), [.code("ls")])
        XCTAssertEqual(MarkdownBlock.parse(""), [])
    }
}
