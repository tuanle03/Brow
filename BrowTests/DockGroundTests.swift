import XCTest
@testable import Brow

final class DockGroundTests: XCTestCase {
    /// The teeth hang down to 2 points above the bar.
    private let rest = 87.0

    private func ground(_ dock: DockState) -> DockGround {
        DockGround(from: dock.bar.minX - 9, to: dock.bar.maxX + 9, dock: dock, rest: rest)
    }

    func testFlatWhenNothingIsMagnified() {
        XCTAssertEqual(ground(DockFixture.dock()).peak, 0)
    }

    func testGroundClearsEveryIcon() {
        for pointer in stride(from: 0.5, to: 12, by: 1) {
            let dock = DockFixture.dock(pointer: pointer), ground = ground(dock)
            for (index, item) in dock.items.enumerated() {
                // The corners of an icon are round, so its edges may come closer.
                for part in stride(from: 0.15, through: 0.85, by: 0.05) {
                    let x = item.minX + item.width * part
                    XCTAssertGreaterThanOrEqual(
                        rest + ground.height(at: x), DockFixture.pictureTop(item),
                        "icon \(index) at \(part), pointer over \(pointer)")
                }
            }
        }
    }

    func testGroundStaysLowAwayFromThePointer() {
        let dock = DockFixture.dock(pointer: 1.5)
        XCTAssertEqual(ground(dock).height(at: dock.items[8].midX), 0, accuracy: 0.001)
    }

    func testEndsStayDown() {
        let dock = DockFixture.dock(pointer: 0.5), ground = ground(dock)
        XCTAssertEqual(ground.height(at: dock.bar.minX - 9), 0, accuracy: 0.001)
        XCTAssertEqual(ground.height(at: dock.bar.maxX + 9), 0, accuracy: 0.001)
    }

    func testSlopeClimbsTowardsThePointer() {
        let dock = DockFixture.dock(pointer: 6), ground = ground(dock)
        XCTAssertGreaterThan(ground.slope(at: dock.items[4].minX), 0.05)
        XCTAssertLessThan(ground.slope(at: dock.items[7].maxX), -0.05)
    }
}

final class DockSceneModeTests: XCTestCase {
    private func mode(
        dock: DockState? = DockFixture.dock(), isOnScreen: Bool = true, hidesItself: Bool = false,
        pointerOnDock: Bool = true, scenePlaying: Bool = false, reduceMotion: Bool = false, lowPower: Bool = false
    ) -> DockSceneMode {
        .decide(
            dock: dock, isOnScreen: isOnScreen, hidesItself: hidesItself, pointerOnDock: pointerOnDock,
            scenePlaying: scenePlaying, reduceMotion: reduceMotion, lowPower: lowPower)
    }

    func testHiddenWithoutADockToStandOn() {
        XCTAssertEqual(mode(dock: nil), .hidden)
        XCTAssertEqual(mode(isOnScreen: false), .hidden)
        XCTAssertEqual(mode(isOnScreen: false, scenePlaying: true), .hidden)
    }

    func testMovesWhileThePointerIsOnTheDock() {
        XCTAssertEqual(mode(), .moving)
        XCTAssertEqual(mode(pointerOnDock: false), .still)
    }

    /// Mission Control brings it up without the pointer, and never for long.
    func testADockThatHidesItselfMovesWheneverItIsUp() {
        XCTAssertEqual(mode(hidesItself: true, pointerOnDock: false), .moving)
        XCTAssertEqual(mode(isOnScreen: false, hidesItself: true, pointerOnDock: false), .hidden)
        XCTAssertEqual(mode(hidesItself: true, pointerOnDock: false, reduceMotion: true), .still)
        XCTAssertEqual(mode(hidesItself: true, pointerOnDock: false, lowPower: true), .still)
    }

    func testASceneIsPlayedToItsEnd() {
        XCTAssertEqual(mode(pointerOnDock: false, scenePlaying: true), .moving)
    }

    func testStaysStillWithReduceMotionOrLowPower() {
        XCTAssertEqual(mode(scenePlaying: true, reduceMotion: true), .still)
        XCTAssertEqual(mode(scenePlaying: true, lowPower: true), .still)
    }
}
