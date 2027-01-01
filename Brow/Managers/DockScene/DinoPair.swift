//
//  DinoPair.swift
//  Brow
//
//  The two dinosaurs of the Dock scene together: the short scenes they play,
//  and how they react to each other and to clicks.
//

import Foundation

final class DinoPair {
    enum Scene: CaseIterable { case nuzzle, contest, tag, hops }

    /// Something drawn above their heads for a moment.
    struct Effect {
        enum Kind { case heart, bang }
        static let life = 1.5
        let kind: Kind
        let position: Double
        let height: Double
        let born: Double
    }

    private struct Cue {
        let after: Double
        let run: (Double) -> Void
    }

    let left = Dino(side: -1, seed: 11)
    let right = Dino(side: 1, seed: 29)
    private(set) var effects: [Effect] = []
    private(set) var playing: Scene?

    /// On a smaller ground they have no room to play.
    private static let smallestStage = 150.0

    private var reach = 0.0
    private var hasWoken = false
    private var dice = 0
    private var sceneCount = 0
    private var nextScene = 0.0
    private var steps: [() -> [Cue]] = []
    private var cues: [Cue] = []
    private var stepBegan = 0.0
    private var pointer: Double?
    private var pointerMoved = -Double.infinity
    private var echoed: Double?

    /// As far from the middle as they stroll.
    private var outer: Double { reach * 0.8 }

    /// Called when the Dock comes up, and when the picture stands still. They stay as they were.
    /// - Parameters:
    ///   - reach: from the middle of the ground to its end.
    ///   - firstScene: seconds until they may start to play.
    func wake(at time: Double, reach: Double, firstScene: Double, world: DinoWorld) {
        self.reach = reach
        for dino in [left, right] {
            var position = hasWoken ? min(outer, max(-outer, dino.position)) : dino.side * reach * 0.45
            if isCramped, position * dino.side <= 0 { position = dino.side * reach * 0.45 }
            dino.reset(at: time, position: position, world: world)
        }
        hasWoken = true
        playing = nil
        steps = []
        cues = []
        effects = []
        nextScene = time + firstScene
        pointerMoved = -Double.infinity
        echoed = nil
    }

    /// A click on the Dock: the nearest one jumps for joy.
    func click(at position: Double, time: Double) {
        guard playing == nil,
            let dino = [left, right].min(by: { abs($0.position - position) < abs($1.position - position) }),
            abs(dino.position - position) < 150, dino.isIdle
        else { return }
        let isBehind = (position - dino.position) * dino.direction < -30
        dino.perform(isBehind ? [.turn, .hop(times: 1)] : [.hop(times: 1)], at: time)
    }

    /// Returns the poses of the left and the right one.
    func update(at time: Double, elapsed: Double, reach: Double, world: DinoWorld) -> [DinoPose] {
        self.reach = reach
        if let now = world.pointer, let before = pointer, abs(now - before) > 0.5 { pointerMoved = time }
        pointer = world.pointer
        effects.removeAll { time - $0.born > Effect.life }

        if playing == nil, !isCramped, time > nextScene, left.isIdle, right.isIdle, world.car == nil {
            play(Scene.allCases[sceneCount % Scene.allCases.count], at: time)
            sceneCount += 1
        }
        if playing != nil { continueScene(at: time) }

        return [(left, right), (right, left)].map { dino, mate in
            dino.isScripted = playing != nil
            if playing == nil { lookUpToo(dino, mate, at: time) }
            let senses = Dino.Senses(
                world: world, range: range(of: dino, beside: mate), leeway: isCramped ? -DinoWalk.stance : 18,
                mate: mate.position, mateIsLoud: isLoud(mate), pointerMoves: time - pointerMoved < 0.7)
            return dino.update(at: time, elapsed: elapsed, senses)
        }
    }

    // MARK: Side by side

    private var isCramped: Bool { reach < Self.smallestStage }

    private func roll() -> Double {
        dice += 1
        return dinoNoise(dice, seed: 77)
    }

    private func range(of dino: Dino, beside mate: Dino) -> ClosedRange<Double> {
        let middle = isCramped ? reach * 0.3 : 30
        let inner = min(outer - 1, isCramped ? middle : max(middle, mate.position * dino.side + 84))
        return dino.side < 0 ? -outer...(-inner) : inner...outer
    }

    private func isLoud(_ dino: Dino) -> Bool {
        switch dino.act {
        case .roar, .laugh, .hop, .recoil: true
        default: false
        }
    }

    /// Whatever one finds in the air, the other wants to see too.
    private func lookUpToo(_ dino: Dino, _ mate: Dino, at time: Double) {
        guard case .lookUp = mate.act, mate.began != echoed, dino.isIdle, time - mate.began > 0.45 else { return }
        echoed = mate.began
        guard time - mate.began < 0.8 else { return }
        echoed = time // or the first would copy the copy
        dino.perform([.lookUp], at: time)
    }

    // MARK: Scenes

    private func continueScene(at time: Double) {
        let due = cues.filter { time >= stepBegan + $0.after }
        cues.removeAll { time >= stepBegan + $0.after }
        due.forEach { $0.run(time) }
        guard cues.isEmpty, left.isIdle, right.isIdle else { return }
        guard !steps.isEmpty else {
            playing = nil
            nextScene = time + 2.5 + roll() * 2
            return
        }
        cues = steps.removeFirst()()
        stepBegan = time
    }

    /// Each step starts once both are done with the one before.
    func play(_ scene: Scene, at time: Double) {
        playing = scene
        stepBegan = time
        cues = []
        let leads = roll() < 0.5 ? right : left
        let follows = leads === left ? right : left
        switch scene {
        case .nuzzle:
            steps = [
                { self.meet(apart: 80) },
                {
                    [self.cue(0.1, self.left, .nuzzle), self.cue(0.16, self.right, .nuzzle)]
                        + [(0.55, -3.0), (1, 5), (1.45, -7)].map { after, shift in
                            self.show(.heart, after: after, height: 52) {
                                (self.left.position + self.right.position) / 2 + shift
                            }
                        }
                },
                { [self.cue(0, leads, .hop(times: 1)), self.cue(0.25, follows, .laugh)] }
            ]
        case .contest: // who roars louder
            steps = [
                faceEachOther,
                { [self.cue(0, leads, .roar(power: 0.95)), self.cue(0.36, follows, .recoil(power: 1))] },
                { [self.cue(0, follows, .roar(power: 0.99)), self.cue(0.36, leads, .recoil(power: 1))] },
                { [self.cue(0, leads, .laugh), self.cue(0.2, follows, .laugh)] }
            ]
        case .tag:
            steps = [
                { self.meet(apart: 84) },
                {
                    [
                        self.cue(0, leads, .nudge), self.cue(0.33, follows, .recoil(power: 0.6)),
                        self.show(.bang, after: 0.36, height: 66) { follows.position }
                    ]
                },
                { self.chase(leads, by: follows) },
                { [self.cue(0, follows, .roar(power: 0.6)), self.cue(0.3, leads, .hop(times: 2))] }
            ]
        case .hops: // one jumps, the other copies it
            steps = [
                faceEachOther,
                { [self.cue(0, leads, .hop(times: 2))] },
                { [self.cue(0.1, follows, .hop(times: 2))] },
                { [self.cue(0.1, leads, .hop(times: 3)), self.cue(0.1, follows, .hop(times: 3))] }
            ]
        }
    }

    private func cue(_ after: Double, _ dino: Dino, _ act: Dino.Act) -> Cue {
        Cue(after: after) { dino.perform([act], at: $0) }
    }

    private func show(_ kind: Effect.Kind, after: Double, height: Double, at position: @escaping () -> Double) -> Cue {
        Cue(after: after) { [weak self] time in
            self?.effects.append(Effect(kind: kind, position: position(), height: height, born: time))
        }
    }

    private func travel(_ dino: Dino, to goal: Double, _ pace: DinoWalk.Pace, facing: Double, after: Double) -> Cue {
        Cue(after: after) { dino.travel(to: goal, pace: pace, facing: facing, at: $0) }
    }

    /// Both run until they stand face to face, away from the pointer.
    private func meet(apart gap: Double) -> [Cue] {
        let middle = (left.position + right.position) / 2
        var spot = middle
        if let pointer {
            spot = [middle - 70, middle, middle + 70].max { abs($0 - pointer) < abs($1 - pointer) } ?? middle
        }
        let limit = min(110, outer - 45)
        spot = min(limit, max(-limit, spot))
        return [
            travel(left, to: spot - gap / 2, .run, facing: 1, after: 0),
            travel(right, to: spot + gap / 2, .run, facing: -1, after: 0.12)
        ]
    }

    /// Turn to each other, and make room first when they stand close.
    private func faceEachOther() -> [Cue] {
        let isClose = right.position - left.position < 120, edge = outer - 22
        return [
            travel(left, to: isClose ? max(-edge, left.position - 30) : left.position, .trot, facing: 1, after: 0),
            travel(right, to: isClose ? min(edge, right.position + 30) : right.position, .trot, facing: -1, after: 0.12)
        ]
    }

    private func chase(_ runner: Dino, by chaser: Dino) -> [Cue] {
        let heading = runner.side
        let goal = heading * min(outer - 17, abs(runner.position) + 120)
        return [
            travel(runner, to: goal, .run, facing: -heading, after: 0),
            travel(chaser, to: goal - heading * 96, .run, facing: heading, after: 0.72)
        ]
    }
}
