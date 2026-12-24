import XCTest
@testable import Brow

final class ActivityTests: XCTestCase {
    private var list = ActivityList()
    private func ts(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

    func testUpdatesKeepWhatTheyLeaveOut() {
        XCTAssertEqual(list.apply(.init(id: "d", title: "Deploy", detail: "Build", progress: 0.2), now: ts(0)), .updated)
        XCTAssertEqual(list.apply(.init(id: "d", progress: 1.7), now: ts(5)), .updated)
        XCTAssertEqual(list.items.first?.title, "Deploy")
        XCTAssertEqual(list.items.first?.detail, "Build")
        XCTAssertEqual(list.items.first?.progress, 1)
        XCTAssertEqual(list.items.first?.startedAt, ts(0))
    }

    func testFinishingIsReportedOnce() {
        _ = list.apply(.init(id: "d", title: "Deploy"), now: ts(0))
        guard case let .finished(activity) = list.apply(.init(id: "d", state: .failed), now: ts(3)) else {
            return XCTFail("expected .finished")
        }
        XCTAssertEqual(activity.state, .failed)
        XCTAssertEqual(list.apply(.init(id: "d", state: .failed), now: ts(4)), .updated)
        XCTAssertTrue(list.running.isEmpty)
    }

    func testRefusesWhatItCannotShow() {
        XCTAssertEqual(list.apply(.init(id: "d"), now: ts(0)), .refused)
        XCTAssertEqual(list.apply(.init(id: "  ", title: "x"), now: ts(0)), .refused)
        XCTAssertEqual(list.apply(.init(id: "d", title: "\n"), now: ts(0)), .refused)
        XCTAssertTrue(list.items.isEmpty)
    }

    func testOnlyWebLinksCanBeOpened() {
        for bad in ["file:///Applications/Calculator.app", "javascript:alert(1)", "ssh://host", "https://", "nonsense"] {
            _ = list.apply(.init(id: bad, title: "x", url: bad), now: ts(0))
            XCTAssertNil(list.items.first?.url, bad)
        }
        _ = list.apply(.init(id: "ok", title: "x", url: "https://example.com/run/1"), now: ts(0))
        XCTAssertNotNil(list.items.first?.url)
    }

    func testTheListStaysSmallAndForgets() {
        for i in 0..<50 { _ = list.apply(.init(id: "\(i)", title: "x"), now: ts(0)) }
        XCTAssertEqual(list.items.count, ActivityList.limit)
        _ = list.apply(.init(id: "new", title: "x"), now: ts(ActivityList.silence + 1))
        XCTAssertEqual(list.items.map(\.id), ["new"])
        _ = list.apply(.init(id: "new", state: .cleared), now: ts(ActivityList.silence + 2))
        XCTAssertTrue(list.items.isEmpty)
    }

    // MARK: - Who may talk to Brow

    private func request(_ headers: [String: String]) -> Bool {
        HTTPRequest(method: "POST", path: "/activity", headers: headers, body: Data()).isFromLocalProgram
    }

    func testWebPagesAreRefused() {
        XCTAssertTrue(request(["host": "127.0.0.1:21064"]))
        XCTAssertTrue(request(["host": "localhost:21064", "user-agent": "curl/8"]))
        XCTAssertFalse(request(["host": "127.0.0.1:21064", "origin": "https://evil.example"]))
        XCTAssertFalse(request(["host": "127.0.0.1:21064", "origin": "null"]))
        XCTAssertFalse(request(["host": "127.0.0.1:21064", "sec-fetch-mode": "no-cors"]))
        XCTAssertFalse(request(["host": "evil.example:21064"]))
    }
}
