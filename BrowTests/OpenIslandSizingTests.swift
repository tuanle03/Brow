import XCTest
@testable import Brow

/// Covers the pure auto-height sizing logic backing the opened AI panel:
/// grow with measured content, cap so the panel never exceeds the window,
/// and stay intrinsic (nil) until content has actually been laid out.
final class OpenIslandSizingTests: XCTestCase {
    func testUnmeasuredContentReturnsNil() {
        XCTAssertNil(openIslandContentHeight(measured: 0, cap: 520))
        XCTAssertNil(openIslandContentHeight(measured: -8, cap: 520))
    }

    func testShortContentUsesItsOwnHeight() {
        // Two options: compact panel, well under the cap.
        XCTAssertEqual(openIslandContentHeight(measured: 140, cap: 520), 140)
    }

    func testTallContentIsCapped() {
        // 50 options: content far exceeds the cap → clamp to the cap (scrolls).
        XCTAssertEqual(openIslandContentHeight(measured: 4_000, cap: 520), 520)
    }

    func testContentExactlyAtCapIsNotClamped() {
        XCTAssertEqual(openIslandContentHeight(measured: 520, cap: 520), 520)
    }

    func testWindowIsTallEnoughForTheCap() {
        // The window must physically contain the capped panel + shadow.
        XCTAssertGreaterThanOrEqual(windowSize.height, maxOpenNotchHeight + shadowPadding)
    }

    // MARK: - Notched closed-pill width (physical-notch avoidance)

    func testNotchedPillReservesTheCutoutBetweenEqualLanes() {
        // 44pt lanes either side of a 200pt cutout → 288 total, gap centered.
        XCTAssertEqual(notchedClosedPillWidth(notchWidth: 200, laneWidth: 44), 288)
        // Music's wider lanes still stay symmetric.
        XCTAssertEqual(notchedClosedPillWidth(notchWidth: 200, laneWidth: 74), 348)
    }

    func testNotchedPillWidthClampsNegativeNotch() {
        // A non-notched (0 / negative) span never subtracts from the lanes.
        XCTAssertEqual(notchedClosedPillWidth(notchWidth: 0, laneWidth: 44), 88)
        XCTAssertEqual(notchedClosedPillWidth(notchWidth: -50, laneWidth: 44), 88)
    }

    // MARK: - Capsule (display without a notch)

    func testStripHeightWithoutMenuBar() {
        // Menu bar hidden or on another display: 0 would hide the island.
        XCTAssertEqual(nonNotchStripHeight(mode: .matchMenuBar, custom: 24, menuBar: 0), 32)
        XCTAssertEqual(nonNotchStripHeight(mode: .matchMenuBar, custom: 24, menuBar: 30), 30)
        XCTAssertEqual(nonNotchStripHeight(mode: .matchMenuBar, custom: 24, menuBar: 22), 24)
        // A custom 0 is the user hiding it on purpose.
        XCTAssertEqual(nonNotchStripHeight(mode: .custom, custom: 0, menuBar: 30), 0)
        XCTAssertEqual(nonNotchStripHeight(mode: .matchRealNotchSize, custom: 32, menuBar: 0), 32)
    }

    func testCapsuleStaysInsideItsStrip() {
        XCTAssertEqual(CapsuleMetrics(stripHeight: 32).gap, 3)
        XCTAssertEqual(CapsuleMetrics(stripHeight: 32).height, 26)
        XCTAssertEqual(CapsuleMetrics(stripHeight: 24).gap, 2)
        XCTAssertEqual(CapsuleMetrics(stripHeight: 24).height, 20)
        XCTAssertEqual(CapsuleMetrics(stripHeight: 0).height, 18)
    }

    func testOpenedCapsulePanelFitsTheWindow() {
        XCTAssertLessThanOrEqual(maxOpenNotchHeight + CapsuleMetrics.openedGap + 8, windowSize.height)
    }

    func testIslandHitTestReachesTheScreenEdge() {
        let screen = CGRect(x: 1800, y: 547, width: 1920, height: 1080)
        let size = CGSize(width: 40, height: 29)
        XCTAssertTrue(islandContains(NSPoint(x: 2760, y: 1627), screen: screen, size: size))
        XCTAssertTrue(islandContains(NSPoint(x: 2780, y: 1598), screen: screen, size: size))
        XCTAssertFalse(islandContains(NSPoint(x: 2790, y: 1620), screen: screen, size: size))
        XCTAssertFalse(islandContains(NSPoint(x: 2760, y: 1597), screen: screen, size: size))
    }

    func testClosedCapsuleHoverUsesItsRealWidth() {
        let nominal = CGSize(width: 185, height: 32), small = CGSize(width: 38, height: 32)
        XCTAssertEqual(islandHoverSize(style: .capsule, isOpen: false, nominal: nominal, laidOut: small), small)
        XCTAssertEqual(islandHoverSize(style: .notch, isOpen: false, nominal: nominal, laidOut: small), nominal)
        XCTAssertEqual(islandHoverSize(style: .capsule, isOpen: false, nominal: nominal, laidOut: .zero), nominal)
    }

    func testOpenedPanelHoverNeverShrinksButCanGrow() {
        let short = CGSize(width: 640, height: 150), tall = CGSize(width: 640, height: 480)
        XCTAssertEqual(islandHoverSize(style: .notch, isOpen: true, nominal: openNotchSize, laidOut: short), openNotchSize)
        XCTAssertEqual(islandHoverSize(style: .notch, isOpen: true, nominal: openNotchSize, laidOut: tall), tall)
    }

    func testIslandShapeOutline() {
        let rect = CGRect(x: 0, y: 0, width: 200, height: 26)
        let capsule = IslandShape(style: .capsule, topCornerRadius: 6, bottomCornerRadius: 14).path(in: rect)
        // Rounded at the top, unlike the notch, which fills up to the edge.
        XCTAssertFalse(capsule.contains(CGPoint(x: 1, y: 1)))
        XCTAssertTrue(capsule.contains(CGPoint(x: 100, y: 1)))
        XCTAssertFalse(capsule.contains(CGPoint(x: 1, y: 25)))
        let notch = IslandShape(style: .notch, topCornerRadius: 6, bottomCornerRadius: 14).path(in: rect)
        XCTAssertTrue(notch.contains(CGPoint(x: 3, y: 0.5)))
    }
}
