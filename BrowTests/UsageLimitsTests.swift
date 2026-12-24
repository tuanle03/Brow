import Defaults
import XCTest
@testable import Brow

final class UsageLimitsTests: XCTestCase {
    private var limits = UsageLimits()
    private let now = Date(timeIntervalSince1970: 1_000_000)
    private func at(_ minutes: Double) -> Date { now.addingTimeInterval(minutes * 60) }

    private func report(
        _ used: Double, resets: Date? = nil, session: String = "a", apiTime: Double = 1, account: String? = nil, week: Double? = nil
    ) -> UsageReport {
        UsageReport(
            account: account, session: session, apiTime: apiTime,
            fiveHours: .init(used: used, resetsAt: resets ?? at(120)),
            week: week.map { .init(used: $0, resetsAt: at(5_000)) }
        )
    }

    private var used: Double? { limits.accounts.first?.fiveHours?.used }

    // MARK: - Which number is right

    /// Claude Code runs the status line of an idle session too, with the numbers of
    /// that session's last answer.
    func testAnIdleSessionDoesNotTurnTheLimitBack() {
        _ = limits.apply(report(20, session: "idle", apiTime: 5), now: now)
        _ = limits.apply(report(60, session: "busy", apiTime: 9), now: now)
        _ = limits.apply(report(20, session: "idle", apiTime: 5), now: at(10))
        XCTAssertEqual(used, 60)
    }

    /// Such as after a change of plan.
    func testANewAnswerMayLowerTheLimit() {
        _ = limits.apply(report(60, apiTime: 5), now: now)
        _ = limits.apply(report(15, apiTime: 6), now: at(1))
        XCTAssertEqual(used, 15)
    }

    func testTheNextWindowStartsOver() {
        _ = limits.apply(report(90), now: now)
        _ = limits.apply(report(3, resets: at(420), session: "b"), now: at(121))
        XCTAssertEqual(used, 3)
        // The old session still knows the window before.
        _ = limits.apply(report(90), now: at(122))
        XCTAssertEqual(used, 3)
    }

    func testAWindowThatEndedIsNotShown() {
        _ = limits.apply(report(90, week: 40), now: now)
        XCTAssertNotNil(limits.current(at: at(119)).first?.fiveHours)
        XCTAssertNil(limits.current(at: at(121)).first?.fiveHours)
        XCTAssertEqual(limits.current(at: at(121)).first?.week?.used, 40)
        XCTAssertTrue(limits.current(at: at(5_001)).isEmpty)
    }

    func testAccountsAreKeptApart() {
        _ = limits.apply(report(90, account: "/Users/x/.claude-accounts/work/config"), now: now)
        _ = limits.apply(report(5, session: "b", account: "/Users/x/.claude-accounts/home/config"), now: now)
        XCTAssertEqual(limits.current(at: now).map(\.name), ["home", "work"])
        XCTAssertEqual(limits.current(at: now).map { $0.fiveHours?.used }, [5, 90])
    }

    func testTheStandardFolderIsOneAccount() {
        for folder in [nil, NSHomeDirectory() + "/.claude", NSHomeDirectory() + "/.claude/"] {
            _ = limits.apply(report(10, account: folder), now: now)
        }
        XCTAssertEqual(limits.accounts.count, 1)
    }

    /// Repeating an old number does not make it newer.
    func testTellsHowOldTheNumbersAre() {
        _ = limits.apply(report(20, apiTime: 1), now: now)
        _ = limits.apply(report(20, apiTime: 1), now: at(30))
        XCTAssertEqual(limits.accounts.first?.reportedAt, now)
        _ = limits.apply(report(20, apiTime: 2), now: at(40))
        XCTAssertEqual(limits.accounts.first?.reportedAt, at(40))
    }

    func testNamesOfAccounts() {
        let names = [
            "": "Claude", "/Users/x/.claude": "Claude", "/Users/x/.claude/": "Claude",
            "/Users/x/.claude-work": "work", "/Users/x/.config/claude-work": "work",
            "/Users/x/.claude-accounts/work/config": "work", "/Users/x/clients/acme/.claude": "acme",
        ]
        for (folder, name) in names {
            XCTAssertEqual(AccountUsage(id: folder).name(home: "/Users/x"), name, folder)
        }
    }

    // MARK: - Warnings

    func testWarnsOnceForEachStep() {
        XCTAssertNil(limits.apply(report(79, apiTime: 1), now: now))
        XCTAssertEqual(limits.apply(report(81, apiTime: 2), now: now)?.used, 81)
        XCTAssertNil(limits.apply(report(85, apiTime: 3), now: now))
        XCTAssertEqual(limits.apply(report(96, apiTime: 4), now: now)?.used, 96)
        XCTAssertNil(limits.apply(report(100, apiTime: 5), now: now))
        // A new window warns again.
        XCTAssertNotNil(limits.apply(report(80, resets: at(420), apiTime: 6), now: at(121)))
    }

    func testARestartDoesNotWarnAgain() throws {
        _ = limits.apply(report(81), now: now)
        let saved = try JSONDecoder().decode([AccountUsage].self, from: JSONEncoder().encode(limits.accounts))
        var restarted = UsageLimits(accounts: saved)
        XCTAssertNil(restarted.apply(report(82), now: at(1)))
        XCTAssertEqual(restarted.accounts.first?.fiveHours?.used, 82)
    }

    func testTheWarningSaysWhichLimit() {
        let warning = limits.apply(report(10, account: "/x/work", week: 95), now: now)
        XCTAssertEqual(warning?.window, .week)
        XCTAssertEqual(warning?.account.name, "work")
    }

    /// The answer that reaches a limit often ends the turn as well.
    @MainActor
    func testAWarningWaitsForTheFinishedTurn() async throws {
        let warning = try XCTUnwrap(limits.apply(report(81), now: now))
        let turn = ExternalActivity(id: "x", title: "shop", state: .done, startedAt: now, updatedAt: now)
        let style = Defaults[.aiFinishedStyle]
        defer { Defaults[.aiFinishedStyle] = style }

        for (style, warningFirst) in [(FinishedStyle.pill, false), (.pill, true), (.panel, false), (.panel, true)] {
            Defaults[.aiFinishedStyle] = style
            let center = AttentionCenter(enableShortcuts: { _ in }, peekTime: .milliseconds(200))
            if warningFirst { center.limitReached(warning) }
            center.activityFinished(turn)
            if !warningFirst { center.limitReached(warning) }
            XCTAssertEqual(center.finished?.kind, style == .pill ? .done : nil)
            XCTAssertEqual(center.wantsPanel, style == .panel)
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(center.finished?.kind, .limit)
            XCTAssertFalse(center.wantsPanel)
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertNil(center.finished)
        }
    }

    // MARK: - What the hook sends

    func testOnlyTheLimitsAreSent() throws {
        let input: [String: Any] = [
            "session_id": "s", "cwd": "/secret", "transcript_path": "/secret",
            "cost": ["total_api_duration_ms": 1_200, "total_cost_usd": 3],
            "rate_limits": ["five_hour": ["used_percentage": 23.5, "resets_at": 1_000_600], "spend_limit": ["used_usd": 3]],
        ]
        let sent = try XCTUnwrap(HookPayload.limits(input, account: "/x/work"))
        let json = try JSONSerialization.data(withJSONObject: sent)
        XCTAssertFalse(String(decoding: json, as: UTF8.self).contains("secret"))
        let report = try JSONDecoder().decode(UsageReport.self, from: json)
        XCTAssertEqual(report, UsageReport(
            account: "/x/work", session: "s", apiTime: 1_200,
            fiveHours: .init(used: 23.5, resetsAt: Date(timeIntervalSince1970: 1_000_600)), week: nil
        ))
    }

    /// With an API key, or before the first answer.
    func testNothingIsSentWithoutLimits() {
        XCTAssertNil(HookPayload.limits(["session_id": "s"], account: nil))
        XCTAssertNil(HookPayload.limits(["session_id": "s", "rate_limits": [:] as [String: Any]], account: nil))
    }
}
