//
//  Dino.swift
//  Brow
//
//  One dinosaur of the Dock scene: what it does next, and how its body follows.
//

import CoreGraphics
import Foundation

/// The ground and what happens on it, in art units from the middle of the Dock.
struct DinoWorld {
    /// Ground above its resting line.
    var height: (Double) -> Double
    var slope: (Double) -> Double
    var car: Double?
    /// The pointer, while it is on the Dock.
    var pointer: Double?
    /// What the name of the app under the pointer covers.
    var label: ClosedRange<Double>?
}

final class Dino {
    enum Act {
        case stand, walk(DinoWalk), turn, sniff, lookUp
        case roar(power: Double), recoil(power: Double), hop(times: Int)
        case nuzzle, nudge, laugh
    }

    /// What one dinosaur notices besides the world itself.
    struct Senses {
        var world: DinoWorld
        /// Where it may stroll.
        var range: ClosedRange<Double>
        /// How far it may leave that range to get out from under a label.
        var leeway: Double
        var mate: Double
        /// The other one does something worth looking at.
        var mateIsLoud: Bool
        var pointerMoves: Bool
    }

    /// -1 lives on the left, 1 on the right.
    let side: Double
    private(set) var position = 0.0
    private(set) var direction = 1.0
    private(set) var act = Act.stand
    private(set) var began = 0.0
    /// While the two play a scene, only the scene decides what comes next.
    var isScripted = false

    private let seed: Int
    private var dice = 0
    private var frontFoot = 1
    private var queue: [Act] = []
    private var nextIdea = 0.0
    private var nextRoar = 0.0
    private var carPassed = -Double.infinity
    private var underLabelSince: Double?
    private var nextBlink = 0.0
    private var landed = 0
    private var body = DinoBody()

    init(side: Double, seed: Int) {
        self.side = side
        direction = -side
        self.seed = seed
    }

    var isIdle: Bool {
        if case .stand = act { return queue.isEmpty }
        return false
    }

    /// Stands at a place. One that stood already keeps its pose.
    func reset(at time: Double, position: Double, world: DinoWorld) {
        if !isIdle { body = DinoBody() }
        self.position = position
        begin(.stand, at: time)
        nextIdea = time + 3.4 + roll() * 1.5
        queue = []
        nextRoar = -Double.infinity
        carPassed = -Double.infinity
        underLabelSince = nil
        nextBlink = time + 1 + roll() * 2
        body.ride = DinoSpring(value: world.height(position))
        body.lean = DinoSpring(value: atan(world.slope(position)))
    }

    func perform(_ acts: [Act], at time: Double) {
        guard let first = acts.first else { return }
        queue = Array(acts.dropFirst())
        begin(first, at: time)
    }

    /// Walk to a place and then face a given way.
    func travel(to goal: Double, pace: DinoWalk.Pace, facing: Double, at time: Double) {
        let gap = goal - position
        var acts: [Act] = [], heading = direction
        if abs(gap) >= 5 {
            heading = gap > 0 ? 1 : -1
            acts = walk(max(DinoWalk.stance, abs(gap)), toward: heading, pace: pace)
        }
        if heading != facing { acts.append(.turn) }
        perform(acts, at: time)
    }

    // MARK: What to do next

    private func roll() -> Double {
        dice += 1
        return dinoNoise(dice, seed: seed)
    }

    private func begin(_ act: Act, at time: Double) {
        self.act = act
        began = time
        landed = 0
    }

    private func finish(at time: Double, wait: Double) {
        if queue.isEmpty {
            begin(.stand, at: time)
            nextIdea = time + wait
        } else {
            begin(queue.removeFirst(), at: time)
        }
    }

    /// Turns first when needed. The feet swap places in a turn.
    private func walk(_ distance: Double, toward heading: Double, pace: DinoWalk.Pace) -> [Act] {
        let turns = heading != direction
        let walk = DinoWalk(
            from: position, distance: distance, direction: heading, rear: turns ? frontFoot : 1 - frontFoot, pace: pace)
        return turns ? [.turn, .walk(walk)] : [.walk(walk)]
    }

    private func decide(at time: Double, _ senses: Senses) {
        if isScripted { return }
        if let car = senses.world.car, (-92..<15).contains(car - position), time > nextRoar {
            nextRoar = time + 6
            carPassed = time
            return begin(.roar(power: 1), at: time)
        }
        if let way = wayOutFromUnderLabel(at: time, senses) {
            return perform(walk(way.distance, toward: way.heading, pace: .trot), at: time)
        }
        guard time > nextIdea else { return }

        if senses.pointerMoves, let pointer = senses.world.pointer { // someone is using the Dock: stand and watch
            nextIdea = time + 0.7 + roll() * 0.6
            if (pointer - position) * direction < -30 { begin(.turn, at: time) }
            return
        }

        func room(_ heading: Double) -> Double {
            heading > 0 ? senses.range.upperBound - position : position - senses.range.lowerBound
        }
        let chance = roll()
        if direction == side, chance < 0.65 || room(direction) < 20 {
            begin(.turn, at: time)
        } else if chance < 0.6, room(direction) > 24 {
            let distance = min(room(direction), 18.5 + 11.5 * (roll() * 4).rounded(.down))
            perform(walk(distance, toward: direction, pace: .stroll), at: time)
        } else if chance < 0.6, room(-direction) > 24 {
            let distance = min(room(-direction), 30 + 11.5 * (roll() * 3).rounded(.down))
            perform(walk(distance, toward: -direction, pace: .stroll), at: time)
        } else if chance < 0.78 {
            begin(.sniff, at: time)
        } else if chance < 0.92 {
            begin(.lookUp, at: time)
        } else {
            begin(.roar(power: 0.55), at: time)
        }
    }

    /// Set once the name of an app has covered this dinosaur for a while.
    private func wayOutFromUnderLabel(at time: Double, _ senses: Senses) -> (distance: Double, heading: Double)? {
        guard let label = senses.world.label, label.contains(position) else {
            underLabelSince = nil
            return nil
        }
        let since = underLabelSince ?? time
        underLabelSince = since
        guard time - since > 0.45 else { return nil }
        underLabelSince = nil

        let toLeft = position - label.lowerBound, toRight = label.upperBound - position
        let canLeft = toLeft < position - senses.range.lowerBound + senses.leeway
        let canRight = toRight < senses.range.upperBound - position + senses.leeway
        guard canLeft || canRight else { return nil }
        let goesLeft = canLeft && (!canRight || toLeft < toRight)
        return (max(DinoWalk.stance, (goesLeft ? toLeft : toRight) + 4), goesLeft ? -1 : 1)
    }

    /// Ends the act when its time is over.
    private func advance(at time: Double, _ senses: Senses) {
        let since = time - began
        switch act {
        case .stand:
            decide(at: time, senses)
        case .walk(let walk):
            guard since >= walk.end else { return }
            position = walk.target
            frontFoot = walk.frontFootAtEnd
            finish(at: time, wait: 1 + roll() * 2)
        case .turn:
            guard since >= 0.5 else { return }
            direction = -direction
            frontFoot = 1 - frontFoot
            finish(at: time, wait: 0.9 + roll() * 1.2)
        case .roar(let power):
            guard since >= 1.5 else { return }
            if power == 1, time - carPassed < 4 { // the car drives to the right: look after it, or run after it
                if direction < 0 {
                    queue = [.turn]
                } else if senses.range.upperBound - position > 48 {
                    queue = walk(47, toward: 1, pace: .run)
                }
            }
            finish(at: time, wait: 1.2 + roll())
        case .sniff: if since >= 2.1 { finish(at: time, wait: 1 + roll()) }
        case .lookUp: if since >= 1.8 { finish(at: time, wait: 1 + roll()) }
        case .hop(let times): if since >= Double(times) * 0.46 + 0.2 { finish(at: time, wait: 0.6 + roll()) }
        case .nuzzle: if since >= 2.3 { finish(at: time, wait: 1) }
        case .nudge: if since >= 0.75 { finish(at: time, wait: 1) }
        case .recoil: if since >= 1.25 { finish(at: time, wait: 1) }
        case .laugh: if since >= 1.3 { finish(at: time, wait: 0.8 + roll()) }
        }
    }

    // MARK: One frame

    func update(at time: Double, elapsed: Double, _ senses: Senses) -> DinoPose {
        advance(at: time, senses)
        let world = senses.world
        var aim = DinoAim()
        aim.feet = [0, 1].map { index in
            DinoAim.Foot(x: position + direction * DinoWalk.stance / 2 * (index == frontFoot ? 1 : -1))
        }
        let breath = sin(time * 1.8 + Double(seed))
        aim.belly = 0.45 * breath
        aim.neckY -= 0.55 * breath
        move(&aim, since: time - began)
        look(&aim, at: time, senses)

        let ground = world.height(position), tilt = atan(world.slope(position))
        body.follow(aim, ground: ground, slope: tilt, time: time + Double(seed) / 1.25, elapsed: elapsed)
        if time > nextBlink + 0.2 { nextBlink = time + (roll() < 0.2 ? 0.12 : 1.8 + roll() * 3) }

        let blink = time > nextBlink ? 1.15 * sin(.pi * min(1, (time - nextBlink) / 0.18)) : 0
        return pose(aim, at: time, blink: blink, ground: ground, world: world)
    }

    private func pose(_ aim: DinoAim, at time: Double, blink: Double, ground: Double, world: DinoWorld) -> DinoPose {
        var pose = DinoPose()
        func foot(_ foot: DinoAim.Foot) -> (drop: Double, place: DinoPose.Foot) {
            let drop = max(-9, min(9, ground - world.height(foot.x)))
            let angle = foot.angle - atan(world.slope(foot.x)) * direction
            return (drop, DinoPose.Foot(x: (foot.x - position) * direction + 1, y: drop - foot.lift, angle: angle))
        }
        let near = foot(aim.feet[0]), far = foot(aim.feet[1])
        pose.near = near.place
        pose.far = far.place

        // The body lags behind when the ground pushes it up, and never rises further than its legs reach.
        let lag = max(-3.5, min(4, ground - body.ride.value))
        pose.sink = aim.bob + body.dip.value + lag + (near.drop + far.drop) / 2 - aim.air
        let natural = pose.sink
        for (lift, hip, foot) in [
            (aim.feet[0].lift, DinoLeg.nearHip, pose.near), (aim.feet[1].lift, DinoLeg.farHip, pose.far)
        ] where lift < 2.5 { // it comes down together with the foot
            let needed = DinoLeg.neededSink(hip: hip, foot: foot) - natural
            pose.sink = max(pose.sink, natural + needed * (1 - lift / 2.5))
        }
        if aim.feet[0].lift > 0 { pose.near = DinoLeg.pulledIn(pose.near, hip: DinoLeg.nearHip, sink: pose.sink) }
        if aim.feet[1].lift > 0 { pose.far = DinoLeg.pulledIn(pose.far, hip: DinoLeg.farHip, sink: pose.sink) }

        // The head stays steadier than the hips.
        let slope = body.lean.value * direction, tremble = aim.shake * sin(time * 71)
        pose.pitch = aim.tilt + body.pitch.value - 0.45 * slope
        pose.neck = CGPoint(
            x: body.neckX.value + 0.25 * tremble,
            y: body.neckY.value - 0.62 * aim.bob - 0.35 * body.dip.value + 0.3 * tremble)
        pose.head = body.head.value - 0.8 * aim.tilt - 0.55 * body.pitch.value + 0.25 * slope + 0.008 * tremble
        pose.jaw = max(0, min(1.15, body.jaw.value + 0.05 * tremble))
        pose.arm = body.arm.value
        pose.belly = aim.belly
        pose.tail = body.tail.map(\.value)
        pose.stretch = max(0, min(1.1, body.stretch.value))
        pose.gaze = CGPoint(x: body.gazeX.value, y: body.gazeY.value)
        pose.lid = max(aim.squint, blink)
        pose.isHappy = aim.isHappy
        pose.yaw = aim.yaw
        pose.headYaw = aim.headYaw
        pose.tailYaw = aim.tailYaw
        if pose.yaw > .pi / 2 { swap(&pose.near, &pose.far) } // half way round, the far leg becomes the near one
        return pose
    }

    /// Eyes and head follow the car, then the other one, then the pointer.
    private func look(_ aim: inout DinoAim, at time: Double, _ senses: Senses) {
        var isStanding = false
        if case .stand = act { isStanding = true }

        let target: (x: Double, drop: Double)?
        if let car = senses.world.car, abs(car - position) < 170 {
            target = (car, 30)
        } else if (senses.mate - position) * direction > 0,
            isScripted || senses.mateIsLoud
                || (!senses.pointerMoves && dinoNoise(Int(time / 2.3), seed: seed + 9) < 0.55) {
            target = (senses.mate, 20)
        } else {
            target = senses.world.pointer.map { ($0, 72) }
        }

        if let target {
            let ahead = (target.x - position) * direction - 10
            aim.gaze = CGPoint(x: max(-1, min(1, ahead / 40)), y: target.drop < 25 ? -0.1 : 0.8)
            if ahead > 0, isStanding {
                aim.head += min(0.24, atan2(target.drop - 20, ahead + 30) * 0.5)
                aim.neckX += 1
            }
        } else {
            let glance = Int(time / 1.7)
            aim.gaze = CGPoint(
                x: dinoNoise(glance, seed: seed + 3) * 1.4 - 0.5, y: dinoNoise(glance, seed: seed + 4) - 0.6)
            if isStanding { aim.head += 0.06 * aim.gaze.y }
        }
    }

    // MARK: The movements

    private func move(_ aim: inout DinoAim, since: Double) {
        switch act {
        case .stand: break
        case .walk(let walk): step(&aim, walk, since)
        case .turn: turn(&aim, since)
        case .roar(let power): roar(&aim, power, since)
        case .hop(let times): hop(&aim, times, since)

        case .sniff:
            let amount = dinoEase(since / 0.45) * dinoEase((2.1 - since) / 0.45)
            let sniffing = sin(since * 3.2) > 0.1 ? 0.9 * sin(since * 15) : 0
            aim.neckX = 5.5 * amount
            aim.neckY += (9 + sniffing) * amount
            aim.head = 0.34 * amount
            aim.pitch = 0.16 * amount
            aim.tail = 0.05 * amount
            aim.stretch = 0.6 * amount

        case .lookUp:
            let amount = dinoEase(since / 0.35) * dinoEase((1.8 - since) / 0.4)
            aim.head = -0.2 * amount
            aim.neckX = -0.8 * amount
            aim.neckY -= 1.8 * amount
            aim.jaw = 0.14 * amount

        case .nuzzle:
            let amount = dinoEase(since / 0.4) * dinoEase((2.3 - since) / 0.4)
            let rub = sin(since * 5.2 + (side > 0 ? 0 : .pi)) // one goes up while the other goes down
            aim.neckX = 4.5 * amount
            aim.neckY += (2 + 2.6 * rub) * amount
            aim.head = (0.03 + 0.11 * rub) * amount
            aim.pitch = 0.07 * amount
            aim.stretch = 0.3 * amount
            aim.wave = 0.13 * amount
            aim.phase = since * 11
            aim.isHappy = amount > 0.6

        case .nudge:
            if since < 0.22 {
                aim.neckX = -4
                aim.neckY += 1.5
                aim.dip = 1.6
                aim.head = 0.12
            } else if since < 0.42 {
                aim.neckX = 10
                aim.neckY += 2
                aim.pitch = 0.16
                aim.head = 0.12
                aim.dip = 0.5
            }

        case .recoil(let power):
            let amount = dinoEase(since / 0.1) * dinoEase((1.25 - since) / 0.4)
            aim.pitch = -0.2 * power * amount
            aim.neckX = -5 * power * amount
            aim.neckY += 2.5 * power * amount
            aim.head = -0.06 * amount
            aim.dip = 2.4 * power * amount
            aim.arm = -0.9 * amount
            aim.stretch = 0.9 * amount
            aim.tail = -0.05 * amount
            aim.squint = 0.62 * power * amount
            aim.shake = 0.55 * power * amount

        case .laugh:
            let amount = dinoEase(since / 0.15) * dinoEase((1.3 - since) / 0.25)
            let ha = abs(sin(since * 12.5))
            aim.head = -0.15 * amount
            aim.jaw = (0.25 + 0.5 * ha) * amount
            aim.neckX = -amount
            aim.neckY += (2.6 * ha - 1.6) * amount
            aim.dip = 1.3 * ha * amount
            aim.arm = 0.4 * ha * amount
            aim.isHappy = amount > 0.5
        }
    }

    private func step(_ aim: inout DinoAim, _ walk: DinoWalk, _ since: Double) {
        position = walk.body(at: since)
        aim.feet = [0, 1].map { index in
            let foot = walk.foot(index, at: since)
            return DinoAim.Foot(x: foot.x, lift: foot.lift, angle: foot.angle)
        }
        let amount = dinoEase(since / walk.beat) * dinoEase((walk.end - since) / walk.beat)
        let runs = walk.pace == .run, trots = walk.pace == .trot
        // A walker is lowest just after a landing, a runner in the middle of a step.
        aim.phase = 2 * .pi * ((since - DinoWalk.lead) / walk.beat - (runs ? 0.36 : 0.12))
        aim.bob = (runs ? 2.3 : trots ? 1.3 : 1) * amount * cos(aim.phase)
        aim.tilt = (runs ? 0.05 : 0.032) * amount * sin(aim.phase + 0.5)
        aim.wave = (runs ? 0.15 : 0.1) * amount
        aim.pitch = (runs ? 0.16 : trots ? 0.07 : 0.035) * amount
        aim.neckX = (runs ? 3 : 1.2) * amount
        if runs { aim.neckY += 1.5 * amount }
        aim.stretch = (runs ? 1 : 0.7) * amount
        aim.arm = 0.22 * amount * sin(aim.phase / 2)
        aim.jaw = runs ? 0.5 : 0.08
        if since < DinoWalk.lead {
            aim.dip = 1.4
            aim.pitch = 0.05
        }
        let landings = walk.landings(by: since)
        if landings > landed {
            landed = landings
            body.land(dip: runs ? 20 : 12, neck: 9, arm: 2, tail: 0.22)
        }
    }

    private func turn(_ aim: inout DinoAim, _ since: Double) {
        aim.dip = 1.6 * sin(.pi * since / 0.5)
        aim.stretch = 0.3
        aim.yaw = .pi * dinoEase((since - 0.08) / 0.34)
        aim.headYaw = .pi * dinoEase((since - 0.01) / 0.3)
        aim.tailYaw = .pi * dinoEase((since - 0.15) / 0.35)
        for (index, start) in [(frontFoot, 0.1), (1 - frontFoot, 0.27)] {
            let up = sin(.pi * min(1, max(0, (since - start) / 0.18)))
            aim.feet[index].lift = 2.6 * up
            aim.feet[index].angle = 0.35 * up
        }
    }

    private func roar(_ aim: inout DinoAim, _ power: Double, _ since: Double) {
        if since < 0.3 { // draw back first
            aim.dip = 2.6 * power
            aim.neckX = -2.4 * power
            aim.neckY += 2.6 * power
            aim.head = 0.2 * power
            aim.pitch = 0.05 * power
            aim.jaw = 0
            aim.squint = 0.35
        } else if since < 1.12 {
            aim.dip = -0.6 * power
            aim.neckX = 4.2 * power
            aim.neckY -= 1.4 * power
            aim.head = -0.24 * power
            aim.pitch = 0.09 * power
            aim.jaw = power
            aim.arm = -0.5 * power
            aim.tail = 0.07 * power
            aim.stretch = 0.5 * power
            aim.squint = 0.45 * power
            aim.shake = power * dinoEase((since - 0.36) / 0.1) * dinoEase((1.12 - since) / 0.2)
        }
    }

    private func hop(_ aim: inout DinoAim, _ times: Int, _ since: Double) {
        aim.jaw = 0.35
        aim.stretch = 0.3
        aim.isHappy = true
        let jumps = (since - 0.1) / 0.46, jump = Int(jumps.rounded(.down)), part = jumps - Double(jump)
        if jumps < 0 {
            aim.dip = 3
        } else if jump < times {
            let flight = (part - 0.06) / 0.66
            if flight > 0, flight < 1 {
                aim.air = 36 * flight * (1 - flight)
                aim.dip = -1
                aim.arm = -0.6
                aim.tail = 0.05 - 0.1 * flight
            } else {
                aim.dip = 3.4
            }
            let landings = part > 0.72 ? jump + 1 : jump
            if landings > landed {
                landed = landings
                body.land(dip: 34, neck: 22, arm: 0, tail: 0.9)
            }
        }
        for index in 0...1 {
            aim.feet[index].lift = aim.air
            aim.feet[index].angle = 0.045 * aim.air
        }
    }
}

/// What an act asks of the body at one moment. `bob`, `tilt`, `air` and the feet
/// are taken as they are; the rest goes through the springs of `DinoBody`.
private struct DinoAim {
    struct Foot {
        var x = 0.0
        var lift = 0.0
        var angle = 0.0
    }

    var feet = [Foot(), Foot()]
    var bob = 0.0
    var tilt = 0.0
    var air = 0.0
    var belly = 0.0
    var dip = 0.0
    var pitch = 0.0
    var neckX = 0.0
    var neckY = 0.0
    var head = 0.0
    var jaw = 0.04
    var arm = 0.0
    var tail = 0.0
    var stretch = 0.0
    var gaze = CGPoint.zero
    /// Size and phase of the wave that runs down the tail.
    var wave = 0.0
    var phase = 0.0
    var shake = 0.0
    var squint = 0.0
    var isHappy = false
    var yaw = 0.0
    var headYaw = 0.0
    var tailYaw = 0.0
}

/// The soft parts. They follow what the dinosaur does, a little late.
private struct DinoBody {
    var ride = DinoSpring()
    var lean = DinoSpring()
    var dip = DinoSpring()
    var pitch = DinoSpring()
    var neckX = DinoSpring()
    var neckY = DinoSpring()
    var head = DinoSpring()
    var jaw = DinoSpring()
    var arm = DinoSpring()
    var stretch = DinoSpring()
    var gazeX = DinoSpring()
    var gazeY = DinoSpring()
    var tail = [DinoSpring](repeating: DinoSpring(), count: 5)

    /// The weight comes down on a foot.
    mutating func land(dip: Double, neck: Double, arm: Double, tail: Double) {
        self.dip.speed += dip
        neckY.speed += neck
        self.arm.speed += arm
        for index in self.tail.indices { self.tail[index].speed -= tail }
    }

    mutating func follow(_ aim: DinoAim, ground: Double, slope: Double, time: Double, elapsed: Double) {
        guard elapsed > 0 else { return }
        let count = max(1, Int((elapsed * 240).rounded(.up))), step = elapsed / Double(count)
        for _ in 0..<count {
            ride.step(toward: ground, elapsed: step, hertz: 4.5, damping: 0.55)
            lean.step(toward: slope, elapsed: step, hertz: 4, damping: 0.8)
            dip.step(toward: aim.dip, elapsed: step, hertz: 4.2, damping: 0.5)
            pitch.step(toward: aim.pitch, elapsed: step, hertz: 2.6, damping: 0.6)
            neckX.step(toward: aim.neckX, elapsed: step, hertz: 3.4, damping: 0.55)
            neckY.step(toward: aim.neckY, elapsed: step, hertz: 3.4, damping: 0.55)
            head.step(toward: aim.head, elapsed: step, hertz: 3.2, damping: 0.55)
            jaw.step(toward: aim.jaw, elapsed: step, hertz: 6, damping: 0.6)
            arm.step(toward: aim.arm, elapsed: step, hertz: 3, damping: 0.3)
            stretch.step(toward: aim.stretch, elapsed: step, hertz: 1.4, damping: 0.8)
            gazeX.step(toward: aim.gaze.x, elapsed: step, hertz: 6, damping: 0.9)
            gazeY.step(toward: aim.gaze.y, elapsed: step, hertz: 6, damping: 0.9)
            for index in tail.indices {
                let joint = Double(index)
                let wave = aim.wave * (0.45 + 0.22 * joint) * sin(aim.phase - 0.8 * joint)
                let sway = 0.022 * (1 + 0.6 * joint) * sin(time * 1.25 - 0.7 * joint)
                let fromBody = index == 0 ? -0.5 * pitch.value : 0.3 * tail[index - 1].value
                let fromNeck = -0.008 * neckY.speed * (index == 0 ? 1 : 0.3)
                tail[index].step(
                    toward: wave + sway + aim.tail + fromBody + fromNeck, elapsed: step,
                    hertz: 2.5 - 0.22 * joint, damping: 0.34)
            }
        }
    }
}
