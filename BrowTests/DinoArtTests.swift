import XCTest
@testable import Brow

/// The head and the feet are kept between pictures. These tests make sure nobody gets a wrong one.
final class DinoArtTests: XCTestCase {
    private func pixels(_ colors: DinoArt.Palette, scale: Double = 2, _ change: (inout DinoPose) -> Void = { _ in }) throws -> Data {
        var pose = DinoPose.standing
        change(&pose)
        let image = try XCTUnwrap(SceneBrush.image(DinoArt.frame, scale: scale) { DinoArt.draw($0, colors, pose) })
        return try XCTUnwrap(image.dataProvider?.data) as Data
    }

    func testEveryPartOfTheFaceShows() throws {
        let changes: [(String, (inout DinoPose) -> Void)] = [
            ("open mouth", { $0.jaw = 1 }), ("half open mouth", { $0.jaw = 0.5 }), ("closed eyes", { $0.lid = 1 }),
            ("half closed eyes", { $0.lid = 0.5 }), ("looks back", { $0.gaze.x = -1 }), ("looks down", { $0.gaze.y = 1 }),
            ("smile", { $0.isHappy = true }), ("head down", { $0.head = 0.3 }), ("heel up", { $0.near.angle = 0.5 }),
            ("foot ahead", { $0.near.x += 6 }), ("turns", { $0.yaw = 1 })
        ]
        for colors in [DinoArt.Palette.green, .pink] {
            let rest = try pixels(colors)
            var seen = [rest]
            for (name, change) in changes {
                let picture = try pixels(colors, change)
                XCTAssertFalse(seen.contains(picture), name)
                seen.append(picture)
            }
            XCTAssertEqual(try pixels(colors), rest, "the same pose gives the same picture")
        }
    }

    func testBothKeepTheirOwnColours() throws {
        let green = try pixels(.green), pink = try pixels(.pink)
        XCTAssertNotEqual(green, pink)
        XCTAssertEqual(try pixels(.green), green)
    }

    func testASmallDockDoesNotLeaveABlurredHeadOnALargeOne() throws {
        let sharp = try pixels(.green, scale: 3)
        _ = try pixels(.green, scale: 1)
        XCTAssertEqual(try pixels(.green, scale: 3), sharp)
    }
}
