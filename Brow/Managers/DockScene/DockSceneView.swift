//
//  DockSceneView.swift
//  Brow
//
//  Puts the Dock scene together. Everything is a layer: the road, the gums and
//  the trees only change with the Dock, the rest moves over them.
//

import AppKit

final class DockSceneView: NSView {
    /// The frame sticks out this far at both ends of the Dock.
    static let margin = 9.0

    /// Free space the scene needs above the Dock: for the ground that rises over a
    /// magnified icon, and for a jump on top of it.
    static func headroom(forBarHeight height: CGFloat) -> CGFloat {
        max(0, 140 - height) + height * 1.9
    }

    /// How often the road, the gums and the teeth were drawn.
    private(set) var frameBuilds = 0
    /// How many pictures of a dinosaur were drawn.
    private(set) var dinoPictures = 0

    let pair = DinoPair()
    private var stage: DockStage?
    private var images: [String: CGImage] = [:]
    private var imageScale = 0.0
    private var time = 0.0
    private var tick = 0
    private var shows = 0
    private var isCarOnRoad = false
    private var drawn = [Drawn(), Drawn()]

    /// A dinosaur as its picture shows it.
    private struct Drawn {
        var position = 0.0
        var isMirrored = false
        var pose = DinoPose()
        var unit = 0.0
    }

    /// Nobody sees a movement of less than this, in art units: about half a point.
    private static let smallestChange = 0.35

    private let mountains = CALayer()
    private let farFirs = DockSceneArt.farFirs.map { _ in CALayer() }
    private let hill = CALayer()
    private let firs = DockSceneArt.firs.map { _ in CALayer() }
    private let leaves = [CALayer(), CALayer()]
    private let dinos = [CALayer(), CALayer()]
    private let effects = (0..<6).map { _ in CALayer() }
    private let dust = (0..<8).map { _ in CALayer() }
    private let streaks = (0..<4).map { _ in CAGradientLayer() }
    private let lamp = CALayer()
    private let car = CALayer()
    private let road = CALayer()
    private let roadMask = CAShapeLayer()
    private let teeth = CAShapeLayer()
    private let toothShade = CAShapeLayer()
    private let gum = CAGradientLayer()
    private let gumMask = CAShapeLayer()
    private let gumEdge = CAShapeLayer()
    private let gumLight = CAShapeLayer()

    /// Pictures are drawn for a Retina display. A display with fewer pixels shrinks them.
    private static let pixelScale = 2.0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let back: [CALayer] = [mountains] + farFirs + [hill] + firs + leaves
        let moving: [CALayer] = dinos + effects + dust + streaks + [lamp, car]
        for sublayer in back + moving + [road, teeth, toothShade, gum, gumEdge, gumLight] {
            sublayer.contentsScale = Self.pixelScale
            layer?.addSublayer(sublayer)
        }
        setUpFrameLayers()
        for streak in streaks {
            streak.colors = [SceneBrush.color(0xFF9AD0, 0), SceneBrush.color(0xFF9AD0, 0.95)]
            streak.startPoint = CGPoint(x: 0, y: 0.5)
            streak.endPoint = CGPoint(x: 1, y: 0.5)
        }
        showCar(false)
        effects.forEach { $0.isHidden = true }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setUpFrameLayers() {
        road.mask = roadMask
        teeth.fillColor = SceneBrush.color(0xFFF8E6)
        teeth.strokeColor = SceneBrush.color(0x0A0B0E)
        teeth.lineJoin = .round
        toothShade.fillColor = SceneBrush.color(0xB99F6C, 0.5)
        gum.mask = gumMask
        gum.startPoint = CGPoint(x: 0, y: 0.5)
        gum.endPoint = CGPoint(x: 1, y: 0.5)
        gum.colors = [0x23A340, 0x45C94C, 0x6ADB58, 0xFF86C6, 0xF6409F, 0xCF2386].map { SceneBrush.color($0) }
        gumMask.strokeColor = SceneBrush.color(0)
        gumEdge.strokeColor = SceneBrush.color(0, 0.3)
        gumLight.strokeColor = SceneBrush.color(0xFFFFFF, 0.5)
        for line in [gumMask, gumEdge, gumLight] {
            line.fillColor = nil
            line.lineJoin = .round
        }
    }

    // MARK: What the window asks for

    /// True while stopping would freeze something in the middle of a movement.
    var isPlaying: Bool { isCarOnRoad || pair.playing != nil || !pair.left.isIdle || !pair.right.isIdle }

    /// Where the two stand, in this view's coordinates.
    var screenPositions: [CGFloat] {
        guard let stage else { return [] }
        return [pair.left, pair.right].map { CGFloat(stage.screen($0.position)) }
    }

    /// Draws the next frame.
    /// - Parameters:
    ///   - dock: in this view's coordinates, like `pointer`.
    ///   - pointer: nil while it is not on the Dock.
    ///   - time: a clock that never goes back.
    ///   - sinceShown: seconds since the scene started to move, exactly 0 in the first frame.
    func update(_ dock: DockState, pointer: CGFloat?, time: Double, sinceShown: Double) {
        withoutAnimations {
            let stage = prepareStage(for: dock)
            let isFirst = sinceShown == 0
            if isFirst { shows += 1 }
            // The car opens every other show. In between, the dinosaurs do.
            let isCarFirst = shows % 2 == 1
            let carPlace = carPlace(sinceShown - (isCarFirst ? 0.15 : 9.5), on: stage)
            isCarOnRoad = carPlace != nil

            let world = stage.world(car: carPlace, pointer: pointer.map { Double($0) })
            if isFirst { pair.wake(at: time, reach: stage.reach, firstScene: isCarFirst ? 3 : 0.5, world: world) }
            let elapsed = isFirst ? 0 : min(0.05, max(0, time - self.time))
            self.time = time
            let poses = pair.update(at: time, elapsed: elapsed, reach: stage.reach, world: world)

            // Each is drawn in every second frame at most. Its place changes together with its
            // picture: a planted foot would slide otherwise.
            tick += 1
            for index in 0...1 where isFirst || tick % 2 == index {
                draw(index, poses[index], on: stage, always: isFirst)
            }
            placeDinos(on: stage)
            placeEffects(on: stage)
            showCar(isCarOnRoad)
            if let carPlace { drive(at: carPlace, on: stage) }
        }
    }

    /// Draws both standing as they are, without a car. Nothing moves until the next call.
    func drawStill(_ dock: DockState) {
        withoutAnimations {
            let stage = prepareStage(for: dock), world = stage.world(car: nil, pointer: nil)
            isCarOnRoad = false
            pair.wake(at: time, reach: stage.reach, firstScene: 0.5, world: world)
            let poses = pair.update(at: time, elapsed: 0, reach: stage.reach, world: world)
            for index in 0...1 { draw(index, poses[index], on: stage, always: true) }
            placeDinos(on: stage)
            placeEffects(on: stage)
            showCar(false)
        }
    }

    func click(at x: CGFloat) {
        guard let stage else { return }
        pair.click(at: stage.art(x), time: time)
    }

    private func withoutAnimations(_ draw: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        draw()
        CATransaction.commit()
    }

    // MARK: Pictures

    /// Draws a picture once for each size of the Dock.
    private func image(_ name: String, _ frame: CGRect, zoom: Double = 1, _ draw: (SceneBrush) -> Void) -> CGImage? {
        if let image = images[name] { return image }
        let image = SceneBrush.image(frame, scale: imageScale * zoom * Self.pixelScale, draw)
        images[name] = image
        return image
    }

    /// Puts a picture's origin on a point.
    private func place(
        _ layer: CALayer, _ image: CGImage?, _ frame: CGRect, scale: Double, at point: CGPoint, turn: Double = 0,
        stretch: CGSize = CGSize(width: 1, height: 1), isMirrored: Bool = false
    ) {
        layer.contents = image
        layer.bounds.size = CGSize(
            width: frame.width * scale * stretch.width, height: frame.height * scale * stretch.height)
        layer.anchorPoint = CGPoint(x: -frame.minX / frame.width, y: frame.maxY / frame.height)
        layer.position = point
        let turned = CATransform3DMakeRotation(turn, 0, 0, 1)
        layer.transform = isMirrored ? CATransform3DScale(turned, -1, 1, 1) : turned
    }

    // MARK: Dinosaurs

    private var displaySpace: CGColorSpace {
        guard let space = window?.colorSpace?.cgColorSpace, space.model == .rgb, space.supportsOutput else {
            return SceneBrush.sRGB
        }
        return space
    }

    private func draw(_ index: Int, _ pose: DinoPose, on stage: DockStage, always: Bool) {
        let dino = index == 0 ? pair.left : pair.right, old = drawn[index]
        let isMirrored = (dino.direction < 0) != (cos(pose.yaw) < 0)
        let change = abs(dino.position - old.position) + pose.change(from: old.pose)
        guard always || change > Self.smallestChange || isMirrored != old.isMirrored || stage.unit != old.unit else {
            return
        }
        drawn[index] = Drawn(position: dino.position, isMirrored: isMirrored, pose: pose, unit: stage.unit)
        dinoPictures += 1
        dinos[index].contents = SceneBrush.image(
            DinoArt.frame, scale: stage.unit * Self.pixelScale, space: displaySpace
        ) {
            DinoArt.draw($0, index == 0 ? .green : .pink, pose)
        }
    }

    private func placeDinos(on stage: DockStage) {
        for (layer, dino) in zip(dinos, drawn) {
            let x = stage.screen(dino.position), picture = layer.contents.map { $0 as! CGImage }
            place(
                layer, picture, DinoArt.frame, scale: stage.unit, at: CGPoint(x: x, y: stage.surface(at: x) - 0.5),
                isMirrored: dino.isMirrored)
        }
    }

    private func placeEffects(on stage: DockStage) {
        for (index, layer) in effects.enumerated() {
            layer.isHidden = index >= pair.effects.count
            guard !layer.isHidden else { continue }
            let effect = pair.effects[index], isHeart = effect.kind == .heart
            let age = (time - effect.born) / DinoPair.Effect.life
            let pop = age < 0.12 ? 1.25 * age / 0.12 : 1 + 0.25 * exp(-(age - 0.12) * 14)
            let rise = isHeart ? 24 * age : 3 * sin(min(1, age * 4) * .pi)
            let drift = isHeart ? 4 * sin(age * 7 + effect.position) * stage.unit : 0
            let x = stage.screen(effect.position), frame = DockSceneArt.effectFrame
            let picture = image("effect \(effect.kind)", frame, zoom: 1.6) { DockSceneArt.effect($0, effect.kind) }
            layer.opacity = Float(min(1, (1 - age) * 3))
            place(
                layer, picture, frame, scale: stage.unit * max(0.05, pop),
                at: CGPoint(x: x + drift, y: stage.surface(at: x) + (effect.height + rise) * stage.unit),
                turn: isHeart ? 0.2 * sin(age * 6 + effect.position) : 0.1)
        }
    }

    // MARK: Car

    /// It passes every 16 seconds and takes 2.7 for it.
    private func carPlace(_ sinceFirst: Double, on stage: DockStage) -> Double? {
        guard sinceFirst > 0 else { return nil }
        let lap = sinceFirst.truncatingRemainder(dividingBy: 16) / 2.7, outside = 50 * stage.scale
        return lap < 1 ? stage.left - outside + lap * (stage.width + 2 * outside) : nil
    }

    private func showCar(_ isShown: Bool) {
        for layer in dust + streaks + [lamp, car] { layer.isHidden = !isShown }
    }

    private func drive(at x: Double, on stage: DockStage) {
        let scale = stage.scale, tilt = atan(stage.ground.slope(at: x))
        let y = stage.surface(at: x) - 0.5 + 0.3 * scale * sin(time * 47)
        let fade = Float(min(1, max(0, min(x - stage.left, stage.right - x) / (26 * scale))))

        let spin = Int(time * 30) % 6 // six pictures until the next spoke is where the last one was
        let picture = image("car \(spin)", DockSceneArt.carFrame, zoom: 1.16) {
            DockSceneArt.car($0, spin: -Double(spin) / 6 * 2 * .pi / 5)
        }
        place(car, picture, DockSceneArt.carFrame, scale: scale * 1.16, at: CGPoint(x: x, y: y), turn: tilt)
        car.opacity = fade

        let light = CGPoint(
            x: x + (31 * cos(tilt) - 11.5 * sin(tilt)) * scale, y: y + (11.5 * cos(tilt) + 31 * sin(tilt)) * scale)
        let glow = image("lamp", DockSceneArt.lampFrame) { $0.glow(radius: 18, 0xFFF4C8, 0.75) }
        place(lamp, glow, DockSceneArt.lampFrame, scale: scale, at: light)
        lamp.opacity = fade

        let puff = image("puff", DockSceneArt.puffFrame, DockSceneArt.puff)
        for (index, layer) in dust.enumerated() {
            let age = (time * 2.6 + Double(index) / 8).truncatingRemainder(dividingBy: 1)
            let behind = x - (30 + 54 * age) * scale
            let height = stage.surface(at: behind) + (2 + 8 * age * dinoNoise(index, seed: 21)) * scale
            place(layer, puff, DockSceneArt.puffFrame, scale: scale * (0.3 + 0.9 * age), at: CGPoint(x: behind, y: height))
            layer.opacity = Float(0.75 * (1 - age)) * fade
        }

        for (index, layer) in streaks.enumerated() {
            let length = (30 + 26 * dinoNoise(index, seed: 22)) * scale
            layer.bounds.size = CGSize(width: length, height: 1.4 * scale)
            layer.cornerRadius = 0.7 * scale
            layer.anchorPoint = CGPoint(x: 1 + 37 * scale / length, y: 0.5) // turns with the car
            layer.position = CGPoint(x: x, y: y + (5.7 + 4.6 * Double(index)) * scale)
            layer.transform = CATransform3DMakeRotation(tilt, 0, 0, 1)
            layer.opacity = fade
        }
    }

    // MARK: What only changes with the Dock

    private func prepareStage(for dock: DockState) -> DockStage {
        if let stage, stage.dock == dock { return stage }
        let stage = DockStage(dock: dock)
        self.stage = stage
        frameBuilds += 1
        if abs(stage.scale - imageScale) > 0.01 {
            imageScale = stage.scale
            images = [:]
        }
        placeScenery(on: stage)
        placeRoad(on: stage)
        return stage
    }

    private func placeScenery(on stage: DockStage) {
        let scale = stage.scale, base = stage.top - 1, middle = stage.middle

        // Mountains and hill grow a little when the ground under them rises.
        let width = max(200, (stage.restWidth / scale / 100).rounded() * 100)
        let range = CGRect(x: -width / 2, y: -50, width: width, height: 52)
        place(
            mountains, image("mountains \(width)", range) { DockSceneArt.mountains($0, width: width) }, range, scale: scale,
            at: CGPoint(x: middle, y: base),
            stretch: CGSize(width: (stage.width - 38) / scale / width, height: 1 + 0.5 * stage.ground.peak / (48 * scale)))
        place(
            hill, image("hill", DockSceneArt.hillFrame, DockSceneArt.hill), DockSceneArt.hillFrame, scale: scale,
            at: CGPoint(x: middle, y: base),
            stretch: CGSize(width: 1, height: 1 + 0.65 * stage.ground.height(at: middle) / (42 * scale)))

        for (firs, layers, isFar) in [(DockSceneArt.farFirs, farFirs, true), (DockSceneArt.firs, self.firs, false)] {
            for (fir, layer) in zip(firs, layers) {
                let x = middle + fir.place * stage.width
                let picture = image("fir \(isFar) \(fir.seed)", fir.frame) { DockSceneArt.fir($0, fir, isFar: isFar) }
                place(
                    layer, picture, fir.frame, scale: scale, at: CGPoint(x: x, y: stage.surface(at: x) - 1),
                    turn: 0.35 * atan(stage.ground.slope(at: x)))
            }
        }

        for (index, layer) in leaves.enumerated() {
            let x = index == 0 ? stage.left + 30 : stage.right - 30
            let picture = image("leaves \(index)", DockSceneArt.leavesFrame) {
                DockSceneArt.leaves($0, seed: 4 + index * 5, mirrored: index == 1)
            }
            place(layer, picture, DockSceneArt.leavesFrame, scale: scale, at: CGPoint(x: x, y: stage.surface(at: x) - 1))
        }
    }

    private func placeRoad(on stage: DockStage) {
        let scale = stage.scale, edge = stage.topEdge(), outline = stage.outline(below: edge)

        // Drawn longer than needed, so that a Dock that grows under the pointer does not need a new one.
        let needed = CGSize(width: stage.width / scale, height: (stage.top + stage.ground.peak + 4 - stage.bottom) / scale)
        if let picture = images["road"] {
            let size = CGSize(
                width: Double(picture.width) / scale / Self.pixelScale,
                height: Double(picture.height) / scale / Self.pixelScale)
            if size.width < needed.width || size.height < needed.height { images["road"] = nil }
        }
        let frame = CGRect(x: -needed.width * 0.8, y: 0, width: needed.width * 1.6, height: max(190, needed.height * 1.2))
        let picture = image("road", frame) { DockSceneArt.road($0, frame.size) }
        road.contents = picture
        if let picture {
            let size = CGSize(
                width: Double(picture.width) / Self.pixelScale, height: Double(picture.height) / Self.pixelScale)
            road.frame = CGRect(x: stage.middle - size.width / 2, y: stage.bottom + 2, width: size.width, height: size.height)
        }
        var toRoad = CGAffineTransform(translationX: -road.frame.minX, y: -road.frame.minY)
        roadMask.path = outline.copy(using: &toRoad)

        // The gum is a thick line just inside the edge.
        let thickness = DockSceneArt.gum * scale
        gum.frame = outline.boundingBoxOfPath.insetBy(dx: -2, dy: -2)
        var toGum = CGAffineTransform(translationX: -gum.frame.minX, y: -gum.frame.minY - thickness / 2)
        gumMask.path = edge.copy(using: &toGum)
        gumMask.lineWidth = thickness
        var down = CGAffineTransform(translationX: 0, y: 0.5 - thickness)
        gumEdge.path = edge.copy(using: &down)
        gumEdge.lineWidth = 1
        var inside = CGAffineTransform(translationX: 0, y: -0.9)
        gumLight.path = edge.copy(using: &inside)
        gumLight.lineWidth = 1.3

        let (white, shade) = stage.teeth()
        teeth.path = white
        teeth.lineWidth = 1.1 * scale
        toothShade.path = shade
    }
}

/// Sizes and places that follow from the Dock.
struct DockStage {
    private static let corner = 19.0

    let dock: DockState
    /// Points per art unit.
    let scale: Double
    /// Points per art unit of a dinosaur and of the ground it walks on.
    let unit: Double
    /// That ground stretches with the Dock, so they ride along when icons grow.
    private let stretch: Double
    /// The width the scene has while nothing is magnified.
    let restWidth: Double
    /// From the middle of the ground to its end, in those units.
    let reach: Double
    let left: Double
    let right: Double
    let bottom: Double
    /// Upper edge of the gums while no icon is magnified.
    let top: Double
    let ground: DockGround

    var width: Double { right - left }
    var middle: Double { (left + right) / 2 }

    init(dock: DockState) {
        self.dock = dock
        let bar = dock.bar, tips = bar.maxY + 2
        scale = bar.height / 68
        unit = scale * 1.12
        left = bar.minX - DockSceneView.margin
        right = bar.maxX + DockSceneView.margin
        bottom = bar.minY - 7
        top = tips + (DockSceneArt.gum + DockSceneArt.tooth) * scale
        ground = DockGround(from: left, to: right, dock: dock, rest: tips)

        let icons = dock.items.map(\.width).filter { $0 > bar.height * 0.5 }, smallest = icons.min() ?? 0
        restWidth = bar.width - icons.reduce(0) { $0 + $1 - smallest } + 2 * DockSceneView.margin
        stretch = (right - left) / restWidth
        reach = restWidth / 2 / unit
    }

    func screen(_ position: Double) -> Double { middle + position * unit * stretch }
    func art(_ x: Double) -> Double { (x - middle) / (unit * stretch) }
    /// Height of what they stand on.
    func surface(at x: Double) -> Double { top + ground.height(at: x) }

    func world(car: Double?, pointer: Double?) -> DinoWorld {
        // The name of an icon covers about this much above it.
        let label = pointer.map { art($0 - 88)...art($0 + 88) }
        return DinoWorld(
            height: { ground.height(at: screen($0)) / unit }, slope: { ground.slope(at: screen($0)) },
            car: car.map(art), pointer: pointer.map(art), label: label)
    }

    // MARK: Outlines

    /// The upper edge of the gums, with round corners.
    func topEdge() -> CGPath {
        let corner = Self.corner, path = CGMutablePath()
        path.move(to: CGPoint(x: left, y: top - corner))
        path.addQuadCurve(
            to: CGPoint(x: left + corner, y: surface(at: left + corner)), control: CGPoint(x: left, y: top))
        for x in stride(from: left + corner + 4, to: right - corner, by: 4) {
            path.addLine(to: CGPoint(x: x, y: surface(at: x)))
        }
        path.addLine(to: CGPoint(x: right - corner, y: surface(at: right - corner)))
        path.addQuadCurve(to: CGPoint(x: right, y: top - corner), control: CGPoint(x: right, y: top))
        return path
    }

    func outline(below edge: CGPath) -> CGPath {
        let corner = Self.corner, path = CGMutablePath()
        path.addPath(edge)
        path.addLine(to: CGPoint(x: right, y: bottom + corner))
        path.addQuadCurve(to: CGPoint(x: right - corner, y: bottom), control: CGPoint(x: right, y: bottom))
        path.addLine(to: CGPoint(x: left + corner, y: bottom))
        path.addQuadCurve(to: CGPoint(x: left, y: bottom + corner), control: CGPoint(x: left, y: bottom))
        path.closeSubpath()
        return path
    }

    /// Teeth that hang from the gums and lean with them, and the shaded side of each.
    func teeth() -> (white: CGPath, shade: CGPath) {
        let white = CGMutablePath(), shade = CGMutablePath()
        let spacing = 11 * scale, half = spacing * 0.47, count = Int(width / 2 / spacing)
        for index in -count..<count {
            let x = middle + (Double(index) + 0.5) * spacing
            // Keep clear of the round corners, which are higher up where the ground rises.
            let inset = ground.height(at: x) < 5 ? 6 : Self.corner * 0.9
            guard x - spacing / 2 > left + inset, x + spacing / 2 < right - inset else { continue }

            let length = DockSceneArt.tooth * scale * (index % 2 == 0 ? 1 : 0.8)
            let root = surface(at: x) - DockSceneArt.gum * scale + 0.6
            let placement = CGAffineTransform(translationX: x, y: root).rotated(by: atan(ground.slope(at: x)) * 0.8)
            func side(_ path: CGMutablePath, from start: Double, bow: CGPoint) {
                let tip = CGPoint(x: 0, y: -length)
                path.move(to: CGPoint(x: start, y: 0), transform: placement)
                path.addQuadCurve(to: tip, control: bow, transform: placement)
                path.addQuadCurve(
                    to: CGPoint(x: half, y: 0), control: CGPoint(x: half * 0.65, y: -length * 0.72), transform: placement)
                path.closeSubpath()
            }
            side(white, from: -half, bow: CGPoint(x: -half * 0.65, y: -length * 0.72))
            side(shade, from: half * 0.25, bow: CGPoint(x: half * 0.3, y: -length * 0.6))
        }
        return (white, shade)
    }
}
