import XCTest
@testable import Brow

/// `TmuxLocator.reveal` against canned `list-panes` / `list-clients` output in
/// the exact formats it asks tmux for.
final class TmuxLocatorTests: XCTestCase {
    private final class FakeTmux: @unchecked Sendable {
        var panes: String?
        var clients: String?
        var selections: [[String]] = []

        init(panes: String?, clients: String?) {
            self.panes = panes
            self.clients = clients
        }

        func run(_ arguments: [String]) -> String? {
            switch arguments.first {
            case "list-panes":   return panes
            case "list-clients": return clients
            default:             selections.append(arguments); return ""
            }
        }

        var locator: TmuxLocator { TmuxLocator(binary: "/bin/tmux", socket: "/tmp/s") { self.run($0) } }
    }

    func testAttachedPaneIsSelectedAndReportsItsClient() {
        let tmux = FakeTmux(panes: "%1 $0 @1\n%2 $0 @2\n", clients: "/dev/ttys000 100 50 $0\n")
        XCTAssertEqual(tmux.locator.reveal(pane: "%2"), .attached(clientTTY: "/dev/ttys000", clientPID: 100))
        XCTAssertEqual(tmux.selections, [["select-window", "-t", "$0:@2"], ["select-pane", "-t", "%2"]])
    }

    func testMostRecentlyUsedClientWins() {
        let tmux = FakeTmux(panes: "%1 $0 @1\n", clients: "/dev/ttys000 100 50 $0\n/dev/ttys009 200 90 $0\n")
        XCTAssertEqual(tmux.locator.reveal(pane: "%1"), .attached(clientTTY: "/dev/ttys009", clientPID: 200))
    }

    func testPaneLinkedIntoSeveralSessionsUsesTheAttachedOne() {
        let tmux = FakeTmux(panes: "%1 $0 @1\n%1 $7 @1\n", clients: "/dev/ttys003 300 10 $7\n/dev/ttys004 400 99 $5\n")
        XCTAssertEqual(tmux.locator.reveal(pane: "%1"), .attached(clientTTY: "/dev/ttys003", clientPID: 300))
        XCTAssertEqual(tmux.selections.first, ["select-window", "-t", "$7:@1"])
    }

    func testDetachedAndMissingPanes() {
        let detached = FakeTmux(panes: "%1 $0 @1\n", clients: "/dev/ttys004 400 99 $5\n")
        XCTAssertEqual(detached.locator.reveal(pane: "%1"), .detached)
        XCTAssertEqual(detached.locator.attachCommand(pane: "%1"), "/bin/tmux -u -S /tmp/s attach-session -t %1")

        // `%1` must not match `%12`.
        let gone = FakeTmux(panes: "%12 $0 @1\n", clients: "")
        XCTAssertEqual(gone.locator.reveal(pane: "%1"), .missing)
        XCTAssertTrue(gone.selections.isEmpty)
        XCTAssertEqual(FakeTmux(panes: nil, clients: nil).locator.reveal(pane: "%1"), .missing)
    }
}
