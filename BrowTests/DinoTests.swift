import XCTest
@testable import Brow

private let frame = 1.0 / 60

final class DinoWalkTests: XCTestCase {
    private func everyWalk(_ body: (DinoWalk, _ start: Double, _ distance: Double, _ direction: Double) -> Void) {
        for pace in DinoWalk.Pace.allCases {
            for distance in stride(from: 8.0, through: 170, by: 6.5) {
                for direction in [1.0, -1] {
                    let walk = DinoWalk(from: 25, distance: distance, direction: direction, rear: 0, pace: pace)
                    body(walk, 25, distance, direction)
                }
            }
        }
    }

    func testPlantedFootStaysPut() {
        everyWalk { walk, _, _, _ in
            var planted: [Double?] = [nil, nil]
            for time in stride(from: 0, through: walk.end, by: frame) {
                for index in 0...1 {
                    let foot = walk.foot(index, at: time)
                    if foot.lift > 0 {
                        planted[index] = nil
                    } else {
                        if let before = planted[index] { XCTAssertEqual(foot.x, before, accuracy: 0.001) }
                        planted[index] = foot.x
                    }
                }
            }
        }
    }

    func testWalkEndsWhereItShould() {
        everyWalk { walk, start, distance, direction in
            let goal = start + direction * distance
            XCTAssertEqual(walk.body(at: walk.end), goal, accuracy: 0.001)
            XCTAssertEqual(walk.target, goal, accuracy: 0.001)
            let feet = [0, 1].map { walk.foot($0, at: walk.end).x }.sorted()
            XCTAssertEqual(feet[0], goal - 3.5, accuracy: 0.001)
            XCTAssertEqual(feet[1], goal + 3.5, accuracy: 0.001)
        }
    }

    /// Legs that reach too far ahead pull the body down in jerks.
    func testTheBodyStaysUpWhileItMoves() {
        for pace in DinoWalk.Pace.allCases {
            for hill in [0.0, 42] {
                for side in [1.0, -1] {
                    func height(_ x: Double) -> Double { hill * exp(-pow(x / 75, 2)) }
                    let world = DinoWorld(height: height, slope: { (height($0 + 1) - height($0 - 1)) / 2 })
                    let senses = Dino.Senses(
                        world: world, range: -300...300, leeway: 0, mate: 0, mateIsLoud: false, pointerMoves: false)
                    let dino = Dino(side: side, seed: 11)
                    dino.isScripted = true
                    dino.reset(at: 0, position: side * 150, world: world)
                    dino.travel(to: side * -150, pace: pace, facing: -side, at: 0)
                    var before: Double?
                    for step in 0..<1200 where !dino.isIdle {
                        let sink = dino.update(at: Double(step) * frame, elapsed: frame, senses).sink
                        XCTAssertLessThan(sink, 7.5, "\(pace), hill \(hill), side \(side), frame \(step)")
                        if let before {
                            XCTAssertLessThan(abs(sink - before), 1.7, "\(pace), hill \(hill), side \(side), frame \(step)")
                        }
                        before = sink
                    }
                    XCTAssertEqual(dino.position, side * -150, accuracy: 0.001)
                }
            }
        }
    }

    func testTheRearFootStepsFirst() {
        let walk = DinoWalk(from: 0, distance: 40, direction: 1, rear: 1, pace: .stroll)
        let firstLift = (0...1).map { index in
            stride(from: 0, through: walk.end, by: frame).first { walk.foot(index, at: $0).lift > 0 }!
        }
        XCTAssertLessThan(firstLift[1], firstLift[0])
    }
}

final class DinoPairTests: XCTestCase {
    private func world(
        car: Double? = nil, pointer: Double? = nil, label: ClosedRange<Double>? = nil, hill: Double = 0
    ) -> DinoWorld {
        func height(_ x: Double) -> Double {
            guard let pointer, hill > 0 else { return 0 }
            return hill * exp(-pow((x - pointer) / 75, 2))
        }
        return DinoWorld(
            height: height, slope: { (height($0 + 1) - height($0 - 1)) / 2 }, car: car, pointer: pointer, label: label)
    }

    /// Runs the pair frame by frame; `each` sees every frame after it happened.
    private func run(
        _ pair: DinoPair, from start: Double, for length: Double, reach: Double = 290,
        world: (Double) -> DinoWorld, each: (Double, [DinoPose]) -> Void = { _, _ in }
    ) {
        for step in 0..<Int(length / frame) {
            let time = start + Double(step) * frame
            each(time, pair.update(at: time, elapsed: frame, reach: reach, world: world(Double(step) * frame)))
        }
    }

    /// One visit to the Dock as it happens in use: the car, a pointer that rests and moves, ground that rises under it.
    private func visitWorld(_ seconds: Double, visit: Int, reach: Double) -> DinoWorld {
        let lap = (seconds - (visit % 2 == 0 ? 0.15 : 9.5)).truncatingRemainder(dividingBy: 16)
        let moves = Int(seconds / 2) % 2 == visit % 2
        let centre = reach * 0.7 * sin(Double(visit) * 2.4)
        let pointer = centre + (moves ? 50 * sin(seconds * .pi) : 0)
        return world(
            car: lap > 0 && lap < 2.7 ? (lap / 1.35 - 1) * (reach + 40) : nil, pointer: pointer,
            label: (pointer - 60)...(pointer + 60), hill: 42 * min(1, seconds / 0.2))
    }

    private func name(_ dino: Dino) -> String { String(describing: dino.act).components(separatedBy: "(")[0] }

    func testLegsNeverStretch() {
        let pair = DinoPair()
        for visit in 0..<8 {
            let start = Double(visit) * 30
            pair.wake(at: start, reach: 290, firstScene: 1, world: visitWorld(0, visit: visit, reach: 290))
            run(pair, from: start, for: 15, world: { self.visitWorld($0, visit: visit, reach: 290) }) { time, poses in
                for pose in poses {
                    for (hip, foot) in [(-3.5, pose.near), (0.5, pose.far)] {
                        let ankle = DinoLeg(hip: CGPoint(x: hip, y: -17 + pose.sink), foot: foot).ankle
                        let length = hypot(ankle.x - hip, ankle.y - (-17 + pose.sink))
                        XCTAssertLessThanOrEqual(length, 0.971 * (9.4 + 8.8), "at \(time)")
                    }
                }
            }
        }
    }

    func testFourScenesTakeTurnsAndEnd() {
        let pair = DinoPair()
        var played: Set<DinoPair.Scene> = [], longest = 0.0
        for visit in 0..<40 {
            let start = Double(visit) * 30, length = 5 + Double(visit * 7 % 16)
            var began: Double?
            pair.wake(
                at: start, reach: 290, firstScene: visit % 2 == 0 ? 3 : 0.5,
                world: visitWorld(0, visit: visit, reach: 290))
            run(pair, from: start, for: length, world: { self.visitWorld($0, visit: visit, reach: 290) }) { time, _ in
                if Int(time * 60) % 97 == 0 { pair.click(at: pair.right.position, time: time) }
                guard let scene = pair.playing else { return began = nil }
                played.insert(scene)
                if began == nil { began = time }
                longest = max(longest, time - began!)
            }
        }
        XCTAssertEqual(played, [.nuzzle, .contest, .tag, .hops])
        XCTAssertLessThan(longest, 15)
    }

    func testTheyStayOnTheDock() {
        for reach in [150.0, 200, 290, 500] {
            let pair = DinoPair()
            for visit in 0..<12 {
                let start = Double(visit) * 30
                pair.wake(at: start, reach: reach, firstScene: 1, world: visitWorld(0, visit: visit, reach: reach))
                run(pair, from: start, for: 20, reach: reach, world: { self.visitWorld($0, visit: visit, reach: reach) }) { time, _ in
                    XCTAssertGreaterThan(pair.left.position, -reach, "reach \(reach) at \(time)")
                    XCTAssertLessThan(pair.right.position, reach, "reach \(reach) at \(time)")
                    XCTAssertLessThan(pair.left.position, pair.right.position, "reach \(reach) at \(time)")
                }
            }
        }
    }

    func testNarrowDockKeepsThemApart() {
        for reach in [40.0, 60, 85, 120, 149] {
            let pair = DinoPair()
            for visit in 0..<8 {
                let start = Double(visit) * 40
                pair.wake(at: start, reach: reach, firstScene: 0.5, world: visitWorld(0, visit: visit, reach: reach))
                run(pair, from: start, for: 30, reach: reach, world: { self.visitWorld($0, visit: visit, reach: reach) }) { _, _ in
                    XCTAssertNil(pair.playing, "reach \(reach)")
                    XCTAssertLessThan(pair.left.position, 0, "reach \(reach)")
                    XCTAssertGreaterThan(pair.right.position, 0, "reach \(reach)")
                }
            }
        }
    }

    func testClickMakesTheNearestOneJump() {
        let pair = DinoPair(), still = world()
        pair.wake(at: 0, reach: 290, firstScene: 1000, world: still)
        pair.click(at: pair.right.position - 10, time: 0)
        var highest = [0.0, 0.0]
        run(pair, from: 0, for: 0.6, world: { _ in still }) { _, poses in
            for index in 0...1 { highest[index] = max(highest[index], -poses[index].near.y) }
        }
        XCTAssertEqual(highest[0], 0)
        XCTAssertGreaterThan(highest[1], 7)
    }

    func testClickDuringASceneDoesNothing() {
        let pair = DinoPair(), still = world()
        pair.wake(at: 0, reach: 290, firstScene: 1000, world: still)
        pair.play(.contest, at: 0)
        pair.click(at: pair.right.position, time: 0)
        XCTAssertNotEqual(name(pair.right), "hop")
    }

    func testTheyStandStillWhileThePointerMoves() {
        let pair = DinoPair()
        pair.wake(at: 0, reach: 290, firstScene: 1000, world: world(pointer: 0))
        let before = [pair.left.position, pair.right.position]
        run(pair, from: 0, for: 30, world: { self.world(pointer: 40 * sin($0 * 3)) })
        XCTAssertEqual([pair.left.position, pair.right.position], before)
    }

    /// A Dock that hides itself always has the pointer on it, so a resting pointer must not hold them back.
    func testTheyStrollWhileThePointerRests() {
        let pair = DinoPair()
        pair.wake(at: 0, reach: 290, firstScene: 1000, world: world(pointer: 0))
        let before = [pair.left.position, pair.right.position]
        run(pair, from: 0, for: 30, world: { _ in self.world(pointer: 0) })
        XCTAssertNotEqual(pair.left.position, before[0])
        XCTAssertNotEqual(pair.right.position, before[1])
    }

    /// The picture stands still and starts to move again on a Dock that is always visible.
    func testWakingAgainDoesNotChangeTheirPose() {
        let pair = DinoPair(), busy = world(pointer: 60)
        pair.wake(at: 0, reach: 290, firstScene: 1000, world: busy)
        var compared = 0, last: [DinoPose] = [], time = 0.0
        for show in 0..<100 {
            run(pair, from: time, for: 5 + Double(show % 7), world: { _ in busy }) { now, poses in (time, last) = (now, poses) }
            guard pair.left.isIdle, pair.right.isIdle else { continue }
            compared += 1
            let directions = [pair.left.direction, pair.right.direction]
            pair.wake(at: time, reach: 290, firstScene: 1000, world: busy)
            XCTAssertEqual([pair.left.direction, pair.right.direction], directions)
            let poses = pair.update(at: time, elapsed: 0, reach: 290, world: busy)
            for (before, after) in zip(last, poses) {
                XCTAssertEqual(before.near.x, after.near.x, accuracy: 0.001)
                XCTAssertEqual(before.neck.x, after.neck.x, accuracy: 0.001)
                XCTAssertEqual(before.neck.y, after.neck.y, accuracy: 0.001)
                XCTAssertEqual(before.head, after.head, accuracy: 0.001)
                XCTAssertEqual(before.gaze.x, after.gaze.x, accuracy: 0.001)
                XCTAssertEqual(before.sink, after.sink, accuracy: 0.05)
            }
        }
        XCTAssertGreaterThan(compared, 20)
    }

    func testTheyStepAsideFromALabel() {
        let pair = DinoPair()
        pair.wake(at: 0, reach: 290, firstScene: 1000, world: world())
        let spot = pair.left.position, label = (spot - 50)...(spot + 50)
        let named = world(pointer: spot, label: label)
        run(pair, from: 0, for: 0.4, world: { _ in named })
        XCTAssertEqual(pair.left.position, spot)
        run(pair, from: 0.4, for: 5, world: { _ in named })
        XCTAssertFalse(label.contains(pair.left.position))
    }

    func testBothRoarAtTheCar() {
        let pair = DinoPair()
        var roared: Set<String> = []
        pair.wake(at: 0, reach: 290, firstScene: 1000, world: world())
        run(pair, from: 0, for: 3, world: { self.world(car: $0 < 2.7 ? ($0 / 1.35 - 1) * 330 : nil) }) { _, _ in
            if self.name(pair.left) == "roar" { roared.insert("left") }
            if self.name(pair.right) == "roar" { roared.insert("right") }
        }
        XCTAssertEqual(roared, ["left", "right"])
    }

    func testASceneShowsItsEffectsAndClearsThem() {
        let pair = DinoPair(), still = world()
        pair.wake(at: 0, reach: 290, firstScene: 1000, world: still)
        pair.play(.nuzzle, at: 0)
        var hearts = 0
        run(pair, from: 0, for: 8, world: { _ in still }) { _, _ in // the next scene starts no sooner than this
            hearts = max(hearts, pair.effects.filter { $0.kind == .heart }.count)
        }
        XCTAssertGreaterThan(hearts, 1)
        XCTAssertTrue(pair.effects.isEmpty)
        XCTAssertNil(pair.playing)
    }
}
