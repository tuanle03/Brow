import Defaults
import XCTest
@testable import Brow

@MainActor
final class DockSceneControllerTests: XCTestCase {
    private final class FakeDock: DockReading {
        var state: DockState?
        private(set) var reads = 0

        func read(items: Bool) -> DockState? {
            reads += 1
            guard var state else { return nil }
            if !items { state.items = [] }
            return state
        }
    }

    private let dock = FakeDock()
    private var isTrusted = true
    private var hidesItself = false
    private var pointer = CGPoint(x: -10_000, y: -10_000)
    private var screen = CGRect.zero
    private var controller: DockSceneController!
    private var time = 0.0

    override func setUp() async throws {
        time = CACurrentMediaTime()
        screen = try XCTUnwrap(NSScreen.screens.first).frame
        dock.state = state(raised: 0)
        Defaults[.showDockScene] = true
        controller = DockSceneController(
            reader: dock, isTrusted: { [unowned self] in isTrusted }, hidesItself: { [unowned self] in hidesItself },
            pointer: { [unowned self] in pointer })
    }

    override func tearDown() async throws {
        controller.stop()
        Defaults.reset(.showDockScene)
    }

    /// The fixture's Dock on the first screen. `raised` is -90 for a Dock that hides below its edge.
    private func state(raised: Double, pointer: Double? = nil) -> DockState {
        let dock = DockFixture.dock(pointer: pointer), shift = screen.midX - DockFixture.centre
        func place(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: shift, dy: screen.minY + raised) }
        return DockState(bar: place(dock.bar), items: dock.items.map(place))
    }

    private func run(_ seconds: Double) {
        for _ in 0..<Int(seconds * 60) {
            time += 1.0 / 60
            controller.advance(to: time)
        }
    }

    func testShowsAStillPictureBehindAVisibleDock() throws {
        controller.start()
        let window = try XCTUnwrap(controller.window)
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(controller.mode, .still)
        XCTAssertEqual(window.frame.minX, screen.minX)
        XCTAssertEqual(window.frame.minY, screen.minY)
        XCTAssertGreaterThan(window.frame.height, 200)
    }

    func testAStillPictureIsNotDrawnAgain() {
        controller.start()
        run(1)
        XCTAssertFalse(controller.isAwake)
        for _ in 0..<5 {
            time += 0.5
            controller.check(at: time)
        }
        XCTAssertEqual(controller.view?.frameBuilds, 1)
        XCTAssertFalse(controller.isAwake)
        dock.state = state(raised: 0, pointer: 6.5) // the Dock got wider, without the pointer
        controller.check()
        XCTAssertEqual(controller.view?.frameBuilds, 2)
    }

    private func checkTwice() {
        for _ in 0..<2 {
            time += 0.5
            controller.check(at: time)
        }
    }

    /// Seen on a real Dock: it is too busy to answer once in a while, mostly when it comes up.
    func testAMissedAnswerDoesNotHideTheScene() {
        controller.start()
        for _ in 0..<3 {
            dock.state = nil
            time += 0.5
            controller.check(at: time)
            XCTAssertEqual(controller.mode, .still)
            XCTAssertEqual(controller.window?.isVisible, true)
            dock.state = state(raised: 0)
            time += 0.5
            controller.check(at: time)
        }
    }

    func testUnreadableDockHidesTheScene() {
        controller.start()
        dock.state = nil
        checkTwice()
        XCTAssertEqual(controller.mode, .hidden)
        XCTAssertEqual(controller.window?.isVisible, false)
        XCTAssertNil(controller.problem)
    }

    func testSceneReturnsAfterTheDockRestarts() {
        controller.start()
        dock.state = nil
        checkTwice()
        dock.state = state(raised: 0)
        checkTwice()
        XCTAssertEqual(controller.mode, .still)
        XCTAssertEqual(controller.window?.isVisible, true)
    }

    func testAHiddenDockHasNoScene() {
        dock.state = state(raised: -90)
        controller.start()
        XCTAssertEqual(controller.mode, .hidden)
        XCTAssertNotEqual(controller.window?.isVisible, true)
        XCTAssertFalse(controller.isAwake)
    }

    func testThePointerAtTheEdgeWakesAHiddenDock() {
        dock.state = state(raised: -90)
        controller.start()
        pointer = CGPoint(x: screen.midX, y: screen.minY + 1)
        controller.pointerMoved()
        XCTAssertTrue(controller.isAwake)
        dock.state = state(raised: -40)
        run(0.1)
        XCTAssertEqual(controller.mode, .moving)
        // It hides again, and nothing keeps running.
        pointer.y = screen.midY
        dock.state = state(raised: -90)
        run(3)
        XCTAssertEqual(controller.mode, .hidden)
        XCTAssertFalse(controller.isAwake)
    }

    /// Mission Control brings up a hidden Dock while the pointer is somewhere else.
    func testADockThatComesUpWithoutThePointerMoves() throws {
        hidesItself = true
        dock.state = state(raised: -90)
        controller.start()
        pointer = CGPoint(x: screen.midX, y: screen.midY)
        dock.state = state(raised: 0)
        checkTwice()
        XCTAssertEqual(controller.mode, .moving)
        XCTAssertTrue(controller.isAwake)
        let view = try XCTUnwrap(controller.view), before = view.dinoPictures
        run(20)
        XCTAssertEqual(controller.mode, .moving)
        XCTAssertGreaterThan(view.dinoPictures, before + 100)
        // It hides again, and nothing keeps running.
        dock.state = state(raised: -90)
        run(0.1)
        XCTAssertEqual(controller.mode, .hidden)
        XCTAssertFalse(controller.isAwake)
    }

    func testThePointerElsewhereWakesNothing() {
        controller.start()
        run(1)
        pointer = CGPoint(x: screen.midX, y: screen.midY)
        controller.pointerMoved()
        XCTAssertFalse(controller.isAwake)
    }

    /// Typing at the bottom of a window above a Dock that is always visible.
    func testAPointerRestingAboveTheDockMovesNothing() {
        controller.start()
        run(1)
        for above in [10.0, 35, 65] {
            pointer = CGPoint(x: screen.midX, y: screen.minY + 85 + above)
            controller.pointerMoved()
            XCTAssertFalse(controller.isAwake, "\(above) points above the Dock")
            time += 0.5
            controller.check(at: time)
            XCTAssertEqual(controller.mode, .still, "\(above) points above the Dock")
        }
    }

    func testAMagnifiedIconBelongsToTheDock() {
        dock.state = state(raised: 0, pointer: 6.5)
        controller.start()
        run(1)
        pointer = CGPoint(x: screen.midX, y: screen.minY + 120) // the icon reaches up to 132
        controller.pointerMoved()
        run(0.1)
        XCTAssertEqual(controller.mode, .moving)
    }

    func testItMovesWhileThePointerIsOnTheDockAndThenSettles() {
        controller.start()
        run(1)
        pointer = CGPoint(x: screen.midX, y: screen.minY + 40)
        controller.pointerMoved()
        run(2)
        XCTAssertEqual(controller.mode, .moving)
        pointer.y = screen.midY
        var seconds = 0
        while controller.isAwake, seconds < 30 { // what has begun is played to the end
            run(1)
            seconds += 1
        }
        XCTAssertEqual(controller.mode, .still)
        XCTAssertFalse(controller.isAwake)
    }

    func testStartsWhenPermissionArrives() async throws {
        isTrusted = false
        controller.start()
        XCTAssertEqual(controller.problem, .needsAccessibility)
        XCTAssertEqual(controller.mode, .hidden)
        XCTAssertEqual(dock.reads, 0)
        isTrusted = true
        NotificationCenter.default.post(
            name: .accessibilityAuthorizationChanged, object: nil, userInfo: ["granted": true])
        try await Task.sleep(for: .milliseconds(100)) // sooner than the next check
        XCTAssertNil(controller.problem)
        XCTAssertEqual(controller.mode, .still)
    }

    func testLosingThePermissionHidesTheScene() {
        controller.start()
        isTrusted = false
        controller.check()
        XCTAssertEqual(controller.problem, .needsAccessibility)
        XCTAssertEqual(controller.mode, .hidden)
    }

    func testSwitchingOffLeavesNothingRunning() async throws {
        controller.start()
        pointer = CGPoint(x: screen.midX, y: screen.minY + 1)
        controller.pointerMoved()
        XCTAssertFalse(controller.isIdle)
        Defaults[.showDockScene] = false
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(controller.isIdle)
        Defaults[.showDockScene] = true
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(controller.isIdle)
        controller.stop()
        XCTAssertTrue(controller.isIdle)
    }

    func testStaysOffUntilItIsSwitchedOn() {
        Defaults.reset(.showDockScene)
        controller.start()
        XCTAssertTrue(controller.isIdle)
        XCTAssertEqual(dock.reads, 0)
    }

    func testDockOnTheSideIsReported() {
        dock.state = DockState(bar: CGRect(x: screen.minX, y: screen.midY - 300, width: 80, height: 600), items: [])
        controller.start()
        XCTAssertEqual(controller.problem, .dockOnTheSide)
        XCTAssertEqual(controller.mode, .hidden)
        dock.state = state(raised: 0)
        controller.check()
        XCTAssertNil(controller.problem)
        XCTAssertEqual(controller.mode, .still)
    }

    func testWindowLetsClicksThrough() throws {
        controller.start()
        let window = try XCTUnwrap(controller.window)
        XCTAssertTrue(window.ignoresMouseEvents)
        XCTAssertEqual(window.level.rawValue, Int(CGWindowLevelForKey(.dockWindow)) - 1)
        XCTAssertFalse(window.canBecomeKey)
        XCTAssertTrue(window.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .stationary, .ignoresCycle]))
        XCTAssertTrue(window.isAccessibilityHidden())
    }

    /// The test host reports 0 for every window, so this asks for the value and not for the window.
    func testHiddenFromScreenRecordingLikeTheNotch() {
        XCTAssertEqual(DockSceneController.sharingType(isHidden: false), .readWrite)
        XCTAssertEqual(DockSceneController.sharingType(isHidden: true), NSWindow.SharingType.none)
    }
}
