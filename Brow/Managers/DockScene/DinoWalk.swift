//
//  DinoWalk.swift
//  Brow
//
//  How a dinosaur of the Dock scene gets from one place to another. All
//  lengths are art units: a dinosaur stands about 54 of them high.
//

import Foundation

/// A value that follows its goal like a weight on a spring.
struct DinoSpring {
    var value = 0.0
    var speed = 0.0

    mutating func step(toward goal: Double, elapsed: Double, hertz: Double, damping: Double) {
        let pull = 2 * .pi * hertz
        speed += (pull * pull * (goal - value) - 2 * damping * pull * speed) * elapsed
        value += speed * elapsed
    }
}

/// Goes from 0 to 1 with a soft start and end.
func dinoEase(_ progress: Double) -> Double {
    let clamped = min(1, max(0, progress))
    return clamped * clamped * (3 - 2 * clamped)
}

/// Looks random, but gives the same number for the same input.
func dinoNoise(_ index: Int, seed: Int) -> Double {
    var bits = UInt64(truncatingIfNeeded: index &* 73_856_093 ^ seed &* 19_349_663 &+ 83_492_791)
    bits ^= bits >> 33
    bits = bits &* 0xff51_afd7_ed55_8ccd
    bits ^= bits >> 33
    bits = bits &* 0xc4ce_b9fe_1a85_ec53
    bits ^= bits >> 33
    return Double(bits >> 11) / Double(1 << 53)
}

/// A planned walk. Every foothold is fixed before the first step, so a planted
/// foot cannot slide, whatever the speed.
struct DinoWalk {
    enum Pace: CaseIterable {
        case stroll, trot, run

        fileprivate var stride: Double { switch self { case .stroll: 11.5; case .trot: 14; case .run: 20 } }
        /// Seconds from one landing to the next.
        fileprivate var beat: Double { switch self { case .stroll: 0.54; case .trot: 0.4; case .run: 0.27 } }
        /// How long a foot is in the air, in beats. Above 1 both are in the air for a moment.
        fileprivate var airtime: Double { switch self { case .stroll: 0.76; case .trot: 0.86; case .run: 1.28 } }
        /// When the body is half way between two footholds, in beats after the landing. Chosen so that a
        /// foot is on the ground as long before the body passes over it as after.
        fileprivate var halfway: Double { self == .run ? -0.14 : 0.1 }
        fileprivate var lift: Double { switch self { case .stroll: 3.4; case .trot: 4.2; case .run: 6.5 } }
        /// How far the heel comes up before the foot leaves the ground.
        fileprivate var push: Double { self == .run ? 0.75 : 0.55 }
    }

    /// Shifting the weight before the first step.
    static let lead = 0.14
    /// Distance between the feet while standing. No walk is shorter.
    static let stance = 7.0

    let pace: Pace
    /// Seconds from the start until the body is at rest again.
    let end: Double
    let beat: Double
    let steps: Int
    private let direction: Double
    private let rear: Int
    private let swing: Double
    // Measured along `direction`. The first two footholds are where the feet stand now.
    private let footholds: [Double]
    private let bodyTimes: [Double]
    private let bodyMarks: [Double]

    /// - Parameter rear: index of the foot that stands behind and so moves first.
    init(from start: Double, distance: Double, direction: Double, rear: Int, pace: Pace) {
        self.direction = direction
        self.rear = rear
        self.pace = pace
        beat = pace.beat
        swing = pace.beat * pace.airtime

        let between = distance - Self.stance
        steps = between < 1 ? 1 : 1 + Int((between / (pace.stride * 1.1)).rounded(.up))
        let length = steps > 1 ? between / Double(steps - 1) : Self.stance
        let origin = start * direction

        var footholds = [origin - Self.stance / 2, origin + Self.stance / 2]
        var times = [0.0], marks = [origin]
        for step in 1...steps {
            let isLast = step == steps
            footholds.append(footholds[step] + (isLast ? Self.stance : length))
            times.append(Self.lead + Double(step) * beat + (isLast ? 0.45 : pace.halfway) * beat)
            marks.append((footholds[step] + footholds[step + 1]) / 2)
        }
        self.footholds = footholds
        bodyTimes = times
        bodyMarks = marks
        end = times[steps]
    }

    var target: Double { bodyMarks[steps] * direction }
    var frontFootAtEnd: Int { steps % 2 == 1 ? rear : 1 - rear }

    /// Steps that have landed by then.
    func landings(by time: Double) -> Int { min(steps, max(0, Int((time - Self.lead) / beat))) }

    /// The body passes the middle of each pair of footholds, on a smooth curve that starts and ends at rest.
    func body(at time: Double) -> Double {
        let time = min(max(time, 0), end)
        var index = 0
        while index < steps - 1, time > bodyTimes[index + 1] { index += 1 }

        func speed(_ mark: Int) -> Double {
            guard mark > 0, mark < steps else { return 0 }
            return (bodyMarks[mark + 1] - bodyMarks[mark - 1]) / (bodyTimes[mark + 1] - bodyTimes[mark - 1])
        }
        let length = bodyTimes[index + 1] - bodyTimes[index]
        let u = (time - bodyTimes[index]) / length, u2 = u * u, u3 = u2 * u
        let along = (2 * u3 - 3 * u2 + 1) * bodyMarks[index] + (u3 - 2 * u2 + u) * length * speed(index)
            + (3 * u2 - 2 * u3) * bodyMarks[index + 1] + (u3 - u2) * length * speed(index + 1)
        return along * direction
    }

    /// Where a foot is, how high it is lifted, and how far its heel is raised.
    func foot(_ index: Int, at time: Double) -> (x: Double, lift: Double, angle: Double) {
        var place = footholds[index == rear ? 0 : 1]
        var step = index == rear ? 1 : 2
        while step <= steps, time >= landing(step) {
            place = footholds[step + 1]
            step += 2
        }
        guard step <= steps else { return (place * direction, 0, 0) }

        let leaves = landing(step) - swing
        if time < leaves { // the heel peels off while the toes stay where they are
            return (place * direction, 0, pace.push * dinoEase((time - leaves) / (0.34 * beat) + 1))
        }
        let u = (time - leaves) / swing
        let angle: Double
        if u < 0.3 {
            angle = pace.push + 0.25 * dinoEase(u / 0.3)
        } else if u < 0.8 {
            angle = pace.push + 0.25 - (pace.push + 0.43) * dinoEase((u - 0.3) / 0.5)
        } else {
            angle = -0.18 * (1 - dinoEase((u - 0.8) / 0.2))
        }
        let x = place + (footholds[step + 1] - place) * dinoEase(u)
        return (x * direction, pace.lift * sin(.pi * pow(u, 0.85)), angle)
    }

    private func landing(_ step: Int) -> Double { Self.lead + Double(step) * beat }
}
