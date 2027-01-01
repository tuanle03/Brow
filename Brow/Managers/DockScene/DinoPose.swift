//
//  DinoPose.swift
//  Brow
//
//  Everything that can move on a dinosaur, and how its legs bend. Art units,
//  facing right, y down, the origin on the ground under the body.
//

import CoreGraphics
import Foundation

struct DinoPose {
    struct Foot {
        var x = 0.0
        var y = 0.0
        /// Above 0 the heel is up, below 0 the toes are.
        var angle = 0.0
    }

    static let standing = DinoPose()

    /// How far the body is below its normal height.
    var sink = 0.0
    var pitch = 0.0
    /// Offset of the top of the neck.
    var neck = CGPoint.zero
    var head = 0.0
    /// 0 closed, 1 a full roar.
    var jaw = 0.0
    /// 0 open, 1 closed.
    var lid = 0.0
    var gaze = CGPoint.zero
    var arm = 0.0
    var belly = 0.0
    /// Bend of each joint, from the body to the tip.
    var tail = [Double](repeating: 0, count: 5)
    /// 0 is the curled tail of someone standing, 1 the long one of a runner.
    var stretch = 0.0
    var near = Foot(x: -2.5)
    var far = Foot(x: 4.5)
    /// 0 faces along the body, `.pi` has turned round. In a turn the head leads and the tail trails.
    var yaw = 0.0
    var headYaw = 0.0
    var tailYaw = 0.0
    /// Closes the eyes into a smile.
    var isHappy = false

    /// About how far the part that differs most has moved, in art units.
    func change(from old: DinoPose) -> Double {
        guard isHappy == old.isHappy else { return .infinity }
        func moved(_ foot: Foot, _ old: Foot) -> Double {
            hypot(foot.x - old.x, foot.y - old.y) + 6 * abs(foot.angle - old.angle)
        }
        // An angle counts with the length of what it turns.
        let trunk = abs(sink - old.sink) + 15 * (abs(pitch - old.pitch) + abs(yaw - old.yaw)) + abs(belly - old.belly)
        let turn = abs(head - old.head) + abs(headYaw - old.headYaw)
        let skull = hypot(neck.x - old.neck.x, neck.y - old.neck.y) + 15 * turn
        let face = max(8 * abs(jaw - old.jaw), 10 * abs(lid - old.lid), hypot(gaze.x - old.gaze.x, gaze.y - old.gaze.y))
        var bend = 0.0, tip = 0.0
        for (joint, oldJoint) in zip(tail, old.tail) {
            bend += joint - oldJoint
            tip += 7 * bend
        }
        let end = abs(tip) + 15 * abs(tailYaw - old.tailYaw) + 8 * abs(stretch - old.stretch)
        return max(moved(near, old.near), moved(far, old.far), trunk + max(skull + face, end, 6 * abs(arm - old.arm)))
    }
}

/// A leg, bent so that it reaches from the hip to the foot.
struct DinoLeg {
    static let thigh = 9.4
    static let shin = 8.8
    static let hipHeight = -17.0
    static let nearHip = -3.5
    static let farHip = 0.5

    let knee: CGPoint
    let ankle: CGPoint
    /// Puts the drawing of a foot, which stands at 0, where the foot is.
    let placement: CGAffineTransform

    init(hip: CGPoint, foot: DinoPose.Foot) {
        // A raised heel turns the foot about its toes, raised toes turn it about the heel.
        let pivot = foot.angle > 0 ? 6.4 : -4.8
        placement = CGAffineTransform(translationX: foot.x + pivot, y: foot.y)
            .rotated(by: foot.angle)
            .translatedBy(x: -pivot, y: 0)
        ankle = CGPoint(x: -1.8, y: -4.4).applying(placement)

        let dx = ankle.x - hip.x, dy = ankle.y - hip.y
        let length = min(hypot(dx, dy), (Self.thigh + Self.shin) * 0.995)
        let cosine = (Self.thigh * Self.thigh + length * length - Self.shin * Self.shin) / (2 * Self.thigh * length)
        let direction = atan2(dy, dx) - acos(max(-1, min(1, cosine)))
        knee = CGPoint(x: hip.x + Self.thigh * cos(direction), y: hip.y + Self.thigh * sin(direction))
    }

    /// Almost straight. A leg never gets longer than this.
    private static let reach = (thigh + shin) * 0.97

    /// The least the body has to sink for the leg to reach a foot on the ground.
    static func neededSink(hip: Double, foot: DinoPose.Foot) -> Double {
        let ankle = DinoLeg(hip: CGPoint(x: hip, y: 0), foot: foot).ankle
        let across = ankle.x - hip
        return ankle.y - sqrt(max(4, reach * reach - across * across)) - hipHeight
    }

    /// A foot in the air comes along with the body instead.
    static func pulledIn(_ foot: DinoPose.Foot, hip: Double, sink: Double) -> DinoPose.Foot {
        let hip = CGPoint(x: hip, y: hipHeight + sink), ankle = DinoLeg(hip: hip, foot: foot).ankle
        let missing = 1 - min(1, reach / hypot(ankle.x - hip.x, ankle.y - hip.y))
        var foot = foot
        foot.x -= (ankle.x - hip.x) * missing
        foot.y -= (ankle.y - hip.y) * missing
        return foot
    }
}
