import XCTest
@testable import Brow

final class DockSceneViewTests: XCTestCase {
    private struct Picture {
        let bitmap: NSBitmapImageRep

        /// Pixels in an area, in points from the lower left corner.
        func count(_ area: CGRect, where matches: (_ red: Int, _ green: Int, _ blue: Int, _ alpha: Int) -> Bool) -> Int {
            let data = bitmap.bitmapData!
            var count = 0
            for y in Int(area.minY)..<min(bitmap.pixelsHigh, Int(area.maxY)) {
                for x in Int(area.minX)..<min(bitmap.pixelsWide, Int(area.maxX)) {
                    let pixel = (bitmap.pixelsHigh - 1 - y) * bitmap.bytesPerRow + x * 4
                    if matches(Int(data[pixel]), Int(data[pixel + 1]), Int(data[pixel + 2]), Int(data[pixel + 3])) {
                        count += 1
                    }
                }
            }
            return count
        }
    }

    private func makeView(for dock: DockState) -> DockSceneView {
        let height = dock.bar.maxY + DockSceneView.headroom(forBarHeight: dock.bar.height)
        return DockSceneView(frame: CGRect(x: 0, y: 0, width: dock.bar.maxX + 120, height: height))
    }

    private func picture(of view: DockSceneView) throws -> Picture {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width), pixelsHigh: Int(view.bounds.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        view.layer?.render(in: try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap)).cgContext)
        return Picture(bitmap: bitmap)
    }

    private func isDinoGreen(_ red: Int, _ green: Int, _ blue: Int, _ alpha: Int) -> Bool {
        red < 90 && green > 160 && blue < 100
    }

    private func isDinoPink(_ red: Int, _ green: Int, _ blue: Int, _ alpha: Int) -> Bool {
        red > 220 && green < 110 && blue > 130
    }

    func testStillPictureShowsBothDinosaurs() throws {
        let dock = DockFixture.dock(), view = makeView(for: dock)
        view.drawStill(dock)
        let picture = try picture(of: view)
        XCTAssertLessThan(view.screenPositions[0], DockFixture.centre)
        XCTAssertGreaterThan(view.screenPositions[1], DockFixture.centre)
        let areas = view.screenPositions.map { CGRect(x: $0 - 40, y: dock.bar.maxY + 24, width: 80, height: 80) }
        let left = areas[0], right = areas[1]
        XCTAssertGreaterThan(picture.count(left, where: isDinoGreen), 200)
        XCTAssertLessThan(picture.count(right, where: isDinoGreen), 50)
        XCTAssertGreaterThan(picture.count(right, where: isDinoPink), 200)
        XCTAssertLessThan(picture.count(left, where: isDinoPink), 50)
    }

    func testRoadIsOnlyRebuiltWhenTheDockChanges() {
        let dock = DockFixture.dock(), view = makeView(for: dock)
        for step in 0..<60 {
            let time = Double(step) / 60
            view.update(dock, pointer: 600, time: 100 + time, sinceShown: time)
        }
        XCTAssertEqual(view.frameBuilds, 1)
        view.update(DockFixture.dock(pointer: 6.5), pointer: 600, time: 101, sinceShown: 1)
        XCTAssertEqual(view.frameBuilds, 2)
    }

    private func roadWidth(_ view: DockSceneView, at height: Double) throws -> Int {
        try picture(of: view).count(CGRect(x: 0, y: height, width: view.bounds.width, height: 1)) { $3 > 200 }
    }

    func testStillPictureFollowsTheDock() throws {
        let dock = DockFixture.dock(), wider = DockFixture.dock(pointer: 6.5), view = makeView(for: wider)
        view.drawStill(dock)
        XCTAssertEqual(Double(try roadWidth(view, at: 50)), dock.bar.width + 18, accuracy: 2)
        view.drawStill(wider)
        XCTAssertEqual(Double(try roadWidth(view, at: 50)), wider.bar.width + 18, accuracy: 2)
    }

    /// The Dock can be as wide as the screen, and its icons very small or very large.
    func testRoadFillsEveryDock() throws {
        for (barHeight, width) in [(80.0, 2900.0), (24, 400), (24, 2900), (148, 1400)] {
            let bar = CGRect(x: 60, y: 5, width: width, height: barHeight)
            // One icon in the middle grows to 131 points.
            let icon = CGRect(x: bar.midX - 65, y: 5, width: 131, height: barHeight)
            let dock = DockState(bar: bar, items: [icon]), view = makeView(for: dock)
            view.drawStill(dock)
            let picture = try picture(of: view)
            let row = CGRect(x: 51, y: 5 + barHeight / 2, width: width + 18, height: 1)
            XCTAssertEqual(Double(picture.count(row) { $3 > 250 }), row.width, accuracy: 2, "\(barHeight) x \(width)")
            let column = CGRect(x: bar.midX, y: 2, width: 1, height: DockGround.iconTop(icon, in: bar))
            XCTAssertEqual(Double(picture.count(column) { $3 > 250 }), column.height, accuracy: 2, "\(barHeight) x \(width)")
        }
    }

    /// The window ends where the view does, so a jump over a magnified icon has to fit.
    func testAJumpFitsInTheWindow() throws {
        for scale in [0.4, 1, 1.8] {
            let rest = DockFixture.dock(pointer: nil)
            func scaled(_ rect: CGRect, _ grow: Double) -> CGRect {
                CGRect(x: 100 + rect.minX * scale, y: 5, width: rect.width * scale + grow, height: 80 * scale)
            }
            var dock = DockState(bar: scaled(rest.bar, 0), items: rest.items.map { scaled($0, 0) })
            let view = makeView(for: dock)
            view.update(dock, pointer: nil, time: 10, sinceShown: 0)
            let dino = view.screenPositions[0]
            dock.items.append(CGRect(x: dino - 66, y: 5, width: 131, height: 80 * scale))
            view.update(dock, pointer: dino, time: 10.01, sinceShown: 0.01)
            view.click(at: dino)
            var highest = 0
            for step in 1...40 {
                view.update(dock, pointer: dino, time: 10.01 + Double(step) / 60, sinceShown: 0.01 + Double(step) / 60)
                let picture = try picture(of: view)
                let top = CGRect(x: 0, y: view.bounds.height - 2, width: view.bounds.width, height: 2)
                highest = max(highest, picture.count(top) { $3 > 0 })
            }
            XCTAssertEqual(highest, 0, "scale \(scale)")
        }
    }

    func testItPlaysUntilTheCarIsGoneAndBothStand() {
        let dock = DockFixture.dock(), view = makeView(for: dock)
        XCTAssertFalse(view.isPlaying)
        func run(_ seconds: ClosedRange<Double>) {
            for step in Int(seconds.lowerBound * 60)...Int(seconds.upperBound * 60) {
                view.update(dock, pointer: nil, time: 100 + Double(step) / 60, sinceShown: Double(step) / 60)
            }
        }
        run(0...1)
        XCTAssertTrue(view.isPlaying, "the car is on the road")
        view.drawStill(dock)
        XCTAssertFalse(view.isPlaying)
    }
}
