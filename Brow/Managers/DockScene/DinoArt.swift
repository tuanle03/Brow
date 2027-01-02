//
//  DinoArt.swift
//  Brow
//
//  Draws a dinosaur of the Dock scene in any pose. Art units, facing right,
//  y down, the origin on the ground under the body.
//

import CoreGraphics
import Foundation

struct DinoArt {
    struct Palette {
        let skin: [UInt32]
        /// The leg on the far side.
        let far: [UInt32]
        let belly: [UInt32]
        let spot: UInt32
        let line: UInt32
        let hasLashes: Bool

        static let green = Palette(
            skin: [0x74E650, 0x33B748, 0x15863B], far: [0x1E8C40, 0x0D552C], belly: [0xDDEC72, 0x8CBF3E],
            spot: 0x0F7436, line: 0x06281A, hasLashes: false)
        static let pink = Palette(
            skin: [0xFF86C6, 0xF43A9E, 0xBC1A7E], far: [0xB81E86, 0x66105A], belly: [0xFFC882, 0xE88A4A],
            spot: 0xAC1276, line: 0x3A0830, hasLashes: true)
    }

    static let frame = CGRect(x: -48, y: -72, width: 96, height: 80)

    private typealias Point = ScenePath.Point

    private let brush: SceneBrush
    private let colors: Palette
    private let pose: DinoPose
    /// 1 as it stood before a turn, -1 once it is more than half way round.
    private let sign: Double
    /// How much of it is seen from the side and from the front, each 0 to 1.
    private let side: Double
    private let front: Double
    private let wide: Double
    private let raise: Double

    static func draw(_ brush: SceneBrush, _ colors: Palette, _ pose: DinoPose) {
        let art = DinoArt(brush, colors, pose)
        art.leg(hip: DinoLeg.farHip, pose.far, depth: 1, colors.far)
        art.tail()
        art.trunk()
        art.leg(hip: DinoLeg.nearHip, pose.near, depth: -1, colors.skin)
        art.head()
        art.arm()
    }

    private init(_ brush: SceneBrush, _ colors: Palette, _ pose: DinoPose) {
        self.brush = brush
        self.colors = colors
        self.pose = pose
        sign = cos(pose.yaw) < 0 ? -1 : 1
        side = abs(cos(pose.yaw))
        front = abs(sin(pose.yaw))
        wide = 0.58 + 0.42 * side
        raise = -3 + pose.sink
    }

    /// A point of the trunk.
    /// - Parameter follow: how much it goes along with the neck.
    private func body(_ x: Double, _ y: Double, follow: Double = 0) -> Point {
        let x = x + pose.neck.x * follow + 4, y = y + pose.neck.y * follow + 16
        return (
            (-4 + x * cos(pose.pitch) - y * sin(pose.pitch)) * wide,
            -16 + x * sin(pose.pitch) + y * cos(pose.pitch) + raise
        )
    }

    private func spot(_ x: Double, _ y: Double, _ radius: Double) {
        brush.fill(ScenePath.ellipse(x, y, radius * wide, radius * 0.88), colors.spot, 0.82)
    }

    // MARK: Legs

    private static let foot = ScenePath.path("M-5.6 0 C-6.2 -5.2 -1 -6.6 3 -5.2 C6.8 -4.2 7.6 -1.6 7.2 0 Z")
    private static let footFrame = CGRect(x: -8, y: -9, width: 20, height: 12)
    private static let claws = (0..<3).map { index -> CGPath in
        let x = -1.2 + Double(index) * 3.7
        return ScenePath.path("M\(x - 1.7) 0.2 C\(x - 1.7) -3.7 \(x + 1.4) -3.9 \(x + 2.1) 0.2 Z")
    }

    /// - Parameter depth: 1 for the leg on the far side, -1 for the near one.
    private func leg(hip: Double, _ foot: DinoPose.Foot, depth: Double, _ skin: [UInt32]) {
        let hip = CGPoint(x: hip, y: DinoLeg.hipHeight + pose.sink), leg = DinoLeg(hip: hip, foot: foot)
        let shift = depth * 4.4 * front

        // A curve that is pulled towards the knee, so that the bend stays round.
        let pull = CGPoint(
            x: leg.knee.x * 1.5 - (hip.x + leg.ankle.x) * 0.25, y: leg.knee.y * 1.5 - (hip.y + leg.ankle.y) * 0.25)
        let limb = [(0.0, 6.9), (0.3, 6.5), (0.6, 5.0), (0.82, 3.9), (1.0, 3.4)].map { u, radius -> ScenePath.Circle in
            let v = 1 - u
            let x = v * v * hip.x + 2 * u * v * pull.x + u * u * leg.ankle.x
            let y = v * v * hip.y + 2 * u * v * pull.y + u * u * leg.ankle.y
            return (x * side + shift, y, radius)
        }
        brush.cel(ScenePath.tube(limb), skin, line: colors.line)

        let placement = leg.placement
            .concatenating(CGAffineTransform(translationX: -foot.x, y: 0))
            .concatenating(CGAffineTransform(a: wide, b: 0, c: 0, d: 1, tx: foot.x * side + shift, ty: 0))
        brush.transformed(by: placement) {
            brush.stamp(skin, Self.footFrame) { brush in
                brush.cel(Self.foot, skin, line: colors.line)
                for claw in Self.claws {
                    brush.stroke(claw, colors.line, 1)
                    brush.gradient(claw, [0xFFFDF2, 0xE2D2AC])
                }
            }
        }
    }

    // MARK: Tail

    private typealias Bone = (angle: Double, length: Double)

    /// An angle of 0 points straight back, above 0 is up.
    private static func bones(_ joints: [Point]) -> [Bone] {
        zip(joints, joints.dropFirst()).map { from, to in
            (atan2(from.y - to.y, from.x - to.x), hypot(to.x - from.x, to.y - from.y))
        }
    }
    private static let curledTail = bones([
        (-4, -20), (-13, -17.4), (-21, -19.6), (-26.6, -26), (-27.2, -33), (-23.8, -37.2)
    ])
    private static let longTail = bones([
        (-4, -20), (-13, -18.6), (-21.5, -19.4), (-29.2, -22.6), (-34.6, -27), (-37.4, -32)
    ])

    private func tail() {
        let back = cos(pose.tailYaw) * sign
        var joint: Point = (-4 * back, body(-4, -20).y), joints = [joint], bend = -pose.pitch * 0.4
        for index in pose.tail.indices {
            bend += pose.tail[index]
            let curled = Self.curledTail[index], long = Self.longTail[index]
            let angle = curled.angle + (long.angle - curled.angle) * pose.stretch + bend
            let length = curled.length + (long.length - curled.length) * pose.stretch
            joint = (joint.x - length * cos(angle) * back, joint.y - length * sin(angle))
            joints.append(joint)
        }
        let circles = zip(joints, [9.6, 8.2, 5.8, 3.6, 2, 0.7]).map { ($0.x, $0.y, $1) as ScenePath.Circle }
        brush.cel(ScenePath.tube(circles), colors.skin, line: colors.line)

        for (place, across, radius) in [(1.35, 0.5, 2.6), (2.25, -0.6, 1.8), (3.5, 0.0, 1.1)] {
            let index = Int(place), along = place - Double(index), from = joints[index], to = joints[index + 1]
            let dx = to.x - from.x, dy = to.y - from.y, length = max(0.1, hypot(dx, dy))
            spot(from.x + dx * along + across * dy / length, from.y + dy * along - across * dx / length, radius)
        }
    }

    // MARK: Trunk

    private func trunk() {
        let breath = pose.belly
        let trunk = ScenePath.blob([
            body(-12, -15), body(-9, -28, follow: 0.5), body(-1, -37, follow: 1), body(9, -36, follow: 1),
            body(11.4 + breath * 0.5, -26, follow: 0.5), body(9.4 + breath, -14), body(1, -7.2 + breath * 0.3),
            body(-8, -8)
        ])
        brush.cel(trunk, colors.skin, line: colors.line)
        brush.clipped(to: trunk) {
            let belly = ScenePath.blob([
                chest(5, -31, follow: 0.8), chest(14, -30, follow: 0.8), chest(13 + breath, -12), chest(3, -3.6),
                chest(-1.4, -9), chest(3.6, -18, follow: 0.3)
            ])
            brush.gradient(belly, colors.belly)
            for index in 0..<4 {
                let row = Double(index), y = -24 + row * 4.2, follow = 0.5 - row * 0.15
                let from = chest(3 - row * 0.5, y, follow: follow), to = chest(14, y - 0.6, follow: follow)
                let middle = chest(8.5, y + 2.2, follow: follow), fold = CGMutablePath()
                fold.move(to: CGPoint(x: from.x, y: from.y))
                fold.addQuadCurve(to: CGPoint(x: to.x, y: to.y), control: CGPoint(x: middle.x, y: middle.y))
                brush.stroke(fold, colors.line, 0.5, 0.4)
            }
            for (x, y, radius, follow) in [
                (-9.4, -14.6, 1.6, 0.0), (-9.6, -22.8, 2.8, 0.3), (-4.6, -29.6, 2.3, 0.6), (-3.2, -21.4, 1.5, 0.3)
            ] {
                let place = body(x, y, follow: follow)
                spot(place.x, place.y, radius)
            }
        }
    }

    /// A point of the belly, which comes to the middle when it is seen from the front.
    private func chest(_ x: Double, _ y: Double, follow: Double = 0) -> Point {
        let place = body(x, y, follow: follow), middle = body(x - 7.5, y, follow: follow).x
        return (place.x + (middle - place.x) * front, place.y)
    }

    // MARK: Head

    private static let jaw = ScenePath.path(
        "M1 -35 C2 -27.2 8 -21.2 17 -21 C25 -20.8 30.2 -24.4 30.6 -29 C22 -27.6 12 -28.4 6 -35.6 Z")
    private static let skull = ScenePath.path(
        """
        M-2.6 -33 C-4.4 -43 -1 -51.8 6.4 -53.6 C11.8 -54.8 15.4 -52.2 17 -48.8 C23 -50.4 31.8 -48.4 33.8 -41.6 \
        C34.6 -38 32.8 -35.2 29.6 -35 C22 -34.4 14 -33.8 8 -36 C6 -32.6 1 -30.6 -2.6 -33 Z
        """)
    private static let cheek = ScenePath.path("M4 -36.4 C2.6 -38 2.8 -39.6 4.4 -40.4")
    private static let eye = ScenePath.ellipse(8.9, -45.4, 4.3, 4.9)
    private static let closedEye = ScenePath.path("M4.8 -45 C7 -42.8 11 -42.8 13 -45.2")
    private static let happyEye = ScenePath.path("M4.6 -43.6 C6.2 -48.6 11.4 -48.8 13.2 -44")
    private static let lowerTeeth = teeth(from: (9.4, -32), to: (29.4, -29), count: 7, length: -4.1, bow: 1.9)
    private static let upperTeeth = teeth(from: (8, -36.2), to: (31.4, -36), count: 8, length: 4.7, bow: 1)

    private static func teeth(from: Point, to: Point, count: Int, length: Double, bow: Double) -> [CGPath] {
        func gum(_ u: Double) -> Point {
            (from.x + (to.x - from.x) * u, from.y + (to.y - from.y) * u + bow * 4 * u * (1 - u))
        }
        return (0..<count).map { index in
            let start = Double(index) / Double(count), end = Double(index + 1) / Double(count)
            let a = gum(start), b = gum(end), middle = gum((start + end) / 2)
            let tip: Point = (middle.x, middle.y + length * (index % 2 == 0 ? 1 : 0.8))
            return ScenePath.path(
                """
                M\(a.x) \(a.y) Q\(a.x + (tip.x - a.x) * 0.35) \(a.y + length * 0.7) \(tip.x) \(tip.y) \
                Q\(b.x - (b.x - tip.x) * 0.35) \(b.y + length * 0.7) \(b.x) \(b.y) Z
                """)
        }
    }

    /// Everything that changes the look of a head, in steps too small to see.
    private struct Face: Hashable {
        let line: UInt32
        let jaw: Int
        let lid: Int
        let gazeX: Int
        let gazeY: Int
        let isHappy: Bool

        init(_ pose: DinoPose, line: UInt32) {
            self.line = line
            jaw = Int((pose.jaw * 40).rounded())
            lid = Int((pose.lid * 12).rounded())
            gazeX = Int((pose.gaze.x * 10).rounded())
            gazeY = Int((pose.gaze.y * 10).rounded())
            isHappy = pose.isHappy
        }

        var pose: DinoPose {
            var pose = DinoPose.standing
            pose.jaw = Double(jaw) / 40
            pose.lid = Double(lid) / 12
            pose.gaze = CGPoint(x: Double(gazeX) / 10, y: Double(gazeY) / 10)
            pose.isHappy = isHappy
            return pose
        }
    }

    private static let headFrame = CGRect(x: -8, y: -58, width: 46, height: 46)

    /// The head is drawn as it stands at rest, then turned about the top of the neck.
    private func head() {
        let neck = body(1, -35, follow: 1), turn = cos(pose.headYaw) * sign
        let flat = (turn < 0 ? -1 : 1) * (0.58 + 0.42 * abs(turn))
        brush.moved(x: neck.x / wide * side + 14 * turn, y: neck.y, scaleX: flat) {
            brush.moved(x: -14, turn: pose.head) {
                brush.moved(x: -1, y: 35) {
                    let face = Face(pose, line: colors.line)
                    brush.stamp(face, Self.headFrame) { brush in
                        let art = DinoArt(brush, colors, face.pose)
                        art.mouth()
                        art.face()
                    }
                }
            }
        }
    }

    private func mouth() {
        let open = 0.05 + 0.4 * pose.jaw
        func withJaw(_ draw: () -> Void) {
            brush.moved(x: 3, y: -33, turn: open) { brush.moved(x: -3, y: 33, draw) }
        }
        /// Where a point of the jaw is when the mouth is open.
        func opened(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: x, y: y).applying(
                CGAffineTransform(translationX: 3, y: -33).rotated(by: open + 0.02).translatedBy(x: -3, y: 33))
        }
        withJaw { brush.cel(Self.jaw, Array(colors.skin.dropFirst()), line: colors.line) }

        let throat = CGMutablePath()
        throat.move(to: CGPoint(x: 3.4, y: -36))
        throat.addLine(to: CGPoint(x: 30.6, y: -36))
        throat.addLine(to: opened(30.2, -29.2))
        throat.addQuadCurve(to: CGPoint(x: 3.4, y: -35), control: opened(14, -26))
        throat.closeSubpath()
        brush.stroke(throat, colors.line, 1)
        brush.gradient(throat, [0x5E0F2E, 0x240414])
        brush.clipped(to: throat) {
            withJaw { brush.fill(ScenePath.ellipse(19, -28.4 - pose.jaw, 9, 2.7), 0xEE5A84) } // tongue
        }
        withJaw { teeth(Self.lowerTeeth, [0xFFFDF4, 0xE9DAB6]) }
        teeth(Self.upperTeeth, [0xE9DAB6, 0xFFFDF4])
    }

    private func teeth(_ teeth: [CGPath], _ ivory: [UInt32]) {
        for tooth in teeth {
            brush.stroke(tooth, colors.line, 0.7)
            brush.gradient(tooth, ivory)
        }
    }

    private func face() {
        brush.cel(Self.skull, colors.skin, line: colors.line, shade: 0.16)
        brush.clipped(to: Self.skull) {
            for (x, y, radius) in [
                (0.4, -38, 2.3), (19.8, -41.6, 1.8), (2.6, -50.6, 1.5), (14.6, -39.2, 1.2), (24, -46.6, 1.2)
            ] {
                brush.fill(ScenePath.ellipse(x, y, radius, radius * 0.8), colors.spot, 0.8)
            }
        }
        brush.stroke(Self.cheek, colors.line, 1, 0.8)
        brush.fill(ScenePath.ellipse(8.6, -45.6, 5.2, 5.7), colors.spot, 0.7)
        if pose.isHappy {
            brush.stroke(Self.happyEye, colors.line, 1.6)
        } else if pose.lid > 0.85 {
            brush.stroke(Self.closedEye, colors.line, 1.3)
        } else {
            openEye()
        }
        if colors.hasLashes {
            for angle in [-2.75, -2.3, -1.85] {
                brush.line(
                    8.9 + cos(angle) * 4.5, -45.4 + sin(angle) * 5.1, 8.9 + cos(angle) * 7.3, -45.4 + sin(angle) * 7.5,
                    colors.line, 1.05)
            }
        }
        brush.fill(ScenePath.ellipse(28.8, -43.4, 1.6, 1.1), colors.line) // nostril
    }

    private func openEye() {
        brush.fill(Self.eye, 0x170814)
        brush.clipped(to: Self.eye) {
            let x = pose.gaze.x * 1.1, y = pose.gaze.y * 1.1
            brush.fill(ScenePath.ellipse(8.9 + x, -43 + y, 3, 2), colors.skin[1], 0.35)
            brush.fill(ScenePath.ellipse(10.4 + x, -47.5 + y, 1.7, 1.9), 0xFFFFFF)
            brush.fill(ScenePath.ellipse(7.4 + x, -42.9 + y, 0.9, 1), 0xFFFFFF, 0.92)
            guard pose.lid > 0.03 else { return }
            let edge = -50.6 + 10 * pose.lid
            brush.fill(ScenePath.rect(3, -52, 12, edge + 52), colors.skin[1])
            brush.line(4, edge + 0.7, 14, edge - 0.5, colors.line, 1.1)
        }
    }

    // MARK: Arm

    private func arm() {
        let shoulder = body(5, -22, follow: 0.5)
        func hand(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(
                x: shoulder.x + (x * cos(pose.arm) - y * sin(pose.arm)) * wide,
                y: shoulder.y + x * sin(pose.arm) + y * cos(pose.arm))
        }
        for finger in [-1.1, 0.9] {
            let start = hand(8.2 + finger, 5.8)
            brush.line(from: start, to: hand(8.7 + finger * 1.3, 8.4), colors.line, 2.1)
            brush.line(from: start, to: hand(8.7 + finger * 1.3, 8.1), DockSceneArt.ivory, 1.1)
        }
        let elbow = hand(5.6, 2), wrist = hand(8, 5.4)
        let arm = ScenePath.tube([(shoulder.x, shoulder.y, 2.6), (elbow.x, elbow.y, 2), (wrist.x, wrist.y, 1.6)])
        brush.cel(arm, Array(colors.skin.dropFirst()), line: colors.line, width: 1.3)
    }
}
