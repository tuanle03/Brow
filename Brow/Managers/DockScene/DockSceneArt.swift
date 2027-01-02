//
//  DockSceneArt.swift
//  Brow
//
//  The pictures of the Dock scene, apart from the dinosaurs. All are drawn in
//  code. Art units: x to the right, y down, everything stands on y = 0.
//

import AppKit

enum DockSceneArt {
    static let ivory: UInt32 = 0xFFF6DF

    // MARK: The race car, facing right

    static let carFrame = CGRect(x: -35, y: -27, width: 70, height: 29)

    private static let carLine: UInt32 = 0x3A0830
    private static let carBody = ScenePath.path(
        """
        M-29 -3 C-30.6 -8 -30 -12.4 -25.6 -13.6 C-18 -15.4 -12.6 -20.4 -3.6 -20.6 C4 -20.8 8.6 -17.4 13 -13.2 \
        C19 -12.8 26.4 -11.6 29 -8.2 C30.4 -6.2 30.4 -4 29.8 -2.4 L-28.6 -2.4 Z
        """)
    private static let carWindows = ScenePath.path(
        "M-14.6 -14.8 C-10.6 -17.8 -7 -19 -3 -19 C2.6 -19 6.4 -16.8 10 -13.4 C2 -13.2 -7 -13.6 -14.6 -14.8 Z")

    /// - Parameter spin: how far the wheels have turned.
    static func car(_ brush: SceneBrush, spin: Double) {
        brush.fill(ScenePath.ellipse(0, 0, 31, 1.3), 0, 0.35)
        for x in [-24.4, -21] { brush.line(x, -13, x - 1.4, -21, 0x17181C, 1.2) } // holds the wing
        brush.cel(carBody, [0xFF92CC, 0xF6409F, 0xC21A7C], line: carLine, width: 1.2, light: 0.6)
        brush.clipped(to: carBody) {
            for (x, y, radius) in [
                (-24.0, -9.8, 2.2), (-19, -13, 1.6), (-10.6, -5.4, 1.5), (-26.6, -5.4, 1.4), (16, -10.6, 1.2)
            ] {
                brush.fill(ScenePath.ellipse(x, y, radius, radius * 0.9), 0xAC1276, 0.75)
            }
            brush.fill(ScenePath.path("M21.6 -7.6 C25 -8 28.6 -7.4 31 -6.4 L31 -2 L20.8 -2 Z"), 0x240414)
            brush.fill(ScenePath.rect(-10.6, -4.4, 20.6, 3), 0x240414)
        }
        carTeeth(brush)

        brush.stroke(carWindows, carLine, 1)
        brush.gradient(carWindows, [0x566A86, 0x0E121A])
        brush.line(-2.4, -19, -1.6, -13.4, 0xF6409F, 1.4)
        brush.line(3.4, -17.6, 6.4, -14.2, 0xFFFFFF, 0.9, 0.6)
        brush.line(-8.6, -17, -6.4, -14.6, 0xFFFFFF, 0.7, 0.4)

        brush.stroke(ScenePath.path("M-4.6 -13 L-5.4 -5 M8.4 -12.8 L9 -5"), carLine, 0.5, 0.6)
        brush.fill(ScenePath.rect(-3.4, -12, 9.4, 7, corner: 1), 0xFFFFFF)
        footprint(brush, x: 1.3, y: -7.3)

        brush.fill(ScenePath.ellipse(10.4, -14.6, 1.8, 1.1), 0xE5202C)
        let lamp = ScenePath.ellipse(24, -10, 2.8, 1.8)
        brush.stroke(lamp, carLine, 1)
        brush.gradient(lamp, [0xFFFFFF, 0xC4E6FF])
        brush.fill(ScenePath.ellipse(-29, -10, 0.9, 1.7), 0xFF2A3A)
        for wing in [ScenePath.rect(-32, -23.2, 13.6, 2.4, corner: 0.9), ScenePath.rect(-32.4, -24.6, 2.6, 5.4, corner: 0.6)] {
            brush.stroke(wing, carLine, 1.2)
            brush.gradient(wing, [0xFF5050, 0xC81428])
        }
        brush.fill(ScenePath.rect(18, -2.6, 13.4, 1.3, corner: 0.6), 0x14151A)
        brush.fill(ScenePath.rect(-30, -2.8, 8, 1.3, corner: 0.6), 0x14151A)
        for x in [-17.6, 15.6] { wheel(brush, x: x, spin: spin) }
    }

    private static func carTeeth(_ brush: SceneBrush) {
        for index in 0..<4 { // the mouth at the front
            let x = 22 + Double(index) * 2.1, y = -7.6 + Double(index) * 0.2
            brush.fill(ScenePath.polygon([(x, y), (x + 2.1, y + 0.1), (x + 1, -4.8)]), ivory)
            brush.fill(ScenePath.polygon([(x - 0.4, -2.2), (x + 1.7, -2.2), (x + 0.6, -4.6)]), ivory)
        }
        for index in 0..<8 { // along the door
            let x = -10 + Double(index) * 2.5
            brush.fill(ScenePath.polygon([(x, -4.5), (x + 2.4, -4.5), (x + 1.2, -2)]), ivory)
        }
    }

    /// Three toes and a heel, where a racing car has its number.
    private static func footprint(_ brush: SceneBrush, x: Double, y: Double) {
        brush.fill(ScenePath.ellipse(x, y + 0.5, 1.2, 1.1), 0xD81E2C)
        for toe in [-0.7, 0, 0.7] {
            brush.line(x, y, x + 2.6 * sin(toe), y - 2.9 * cos(toe), 0xD81E2C, 1.1)
        }
    }

    private static func wheel(_ brush: SceneBrush, x: Double, spin: Double) {
        brush.fill(ScenePath.ellipse(x, -5.4, 7, 6.6), carLine)
        brush.fill(ScenePath.ellipse(x, -5.2, 5.9, 5.4), 0x0D0E12)
        brush.stroke(ScenePath.ellipse(x, -5.2, 4.3, 4), 0x454955, 0.8)
        for spoke in 0..<5 {
            let angle = spin + Double(spoke) * 2 * .pi / 5
            brush.line(x, -5.2, x + cos(angle) * 3.8, -5.2 + sin(angle) * 3.8, 0xC4C9D4, 0.9)
        }
        brush.fill(ScenePath.ellipse(x, -5.2, 1.1, 1.1), 0xE5202C)
    }

    // MARK: Scenery

    struct Fir {
        /// Place along the Dock: -0.5 is its left end, 0.5 the right one.
        let place: Double
        let height: Double
        let seed: Int

        var frame: CGRect {
            CGRect(x: -height * 0.34, y: -height * 1.16, width: height * 0.68, height: height * 1.16 + 2)
        }
    }

    static let firs = [
        (-0.462, 34.0), (-0.438, 46), (-0.412, 32), (-0.372, 41), (-0.2, 30), (-0.18, 39), (-0.158, 26),
        (0.16, 28), (0.18, 40), (0.202, 31), (0.38, 42), (0.418, 33), (0.442, 48), (0.465, 35)
    ].enumerated().map { Fir(place: $1.0, height: $1.1, seed: $0 + 1) }

    /// Small and pale, behind the others.
    static let farFirs: [Fir] = (0..<36).compactMap { index in
        let place = -0.47 + (Double(index) + 0.6 * dinoNoise(index, seed: 3)) * 0.0262
        guard abs(place) > 0.17, place < 0.47 else { return nil }
        return Fir(place: place, height: 17 + 8 * dinoNoise(index, seed: 4), seed: index)
    }

    static func fir(_ brush: SceneBrush, _ fir: Fir, isFar: Bool) {
        let height = fir.height
        brush.gradient(ScenePath.rect(-1, -height * 0.2, 2, height * 0.2 + 1), [0x6E4A30, 0x3E281C])
        let (dark, middle, light): (UInt32, UInt32, UInt32) =
            isFar ? (0x3E7C74, 0x56968A, 0x7FB8A0) : (0x0F3428, 0x1E623F, 0x63AE52)
        for layer in 0..<7 {
            let u = Double(layer) / 7, y = -height * (0.1 + 0.8 * u)
            let width = height * 0.27 * (1 - u * 0.86), top = y - height * 0.24 * (1 - u * 0.35)
            var edge: [ScenePath.Point] = [(0, top)]
            for corner in 0...5 {
                let uneven = 1.3 * (dinoNoise(corner + layer * 7, seed: fir.seed) - 0.5)
                edge.append((width - 2 * width * Double(corner) / 5, y + (corner % 2 == 0 ? 1.4 : -0.9) + uneven))
            }
            brush.fill(ScenePath.polygon(edge), dark)
            brush.fill(ScenePath.polygon(edge.map { ($0.x * 0.86 - width * 0.1, y + ($0.y - y) * 0.86 - 0.7) }), middle)
            brush.fill(ScenePath.polygon([(0, top), (width * 0.86, y - 0.4), (width * 0.2, y - 1.4)]), light, 0.85)
        }
    }

    static let leavesFrame = CGRect(x: -17, y: -17, width: 34, height: 19)

    /// Pink forest leaves for the ends of the Dock.
    static func leaves(_ brush: SceneBrush, seed: Int, mirrored: Bool) {
        brush.moved(y: 1, scaleX: mirrored ? -1 : 1) {
            for index in 0..<7 {
                let length = 9 + 6 * dinoNoise(index, seed: seed), isPink = index % 3 != 1
                let leaf = ScenePath.path(
                    """
                    M0 0 C\(length * 0.3) \(-length * 0.24) \(length * 0.75) \(-length * 0.2) \(length) 0 \
                    C\(length * 0.75) \(length * 0.2) \(length * 0.3) \(length * 0.24) 0 0 Z
                    """)
                brush.moved(turn: -2.75 + Double(index) * 0.38) {
                    brush.stroke(leaf, isPink ? 0x5A0C38 : 0x0F3428, 1.1)
                    brush.gradient(leaf, isPink ? [0xFF7AAE, 0xC42468] : [0x9AD05A, 0x3C8A3E])
                    brush.line(1, 0, length * 0.86, 0, 0xFFFFFF, 0.4, 0.5)
                }
            }
        }
    }

    /// Two ridges, centred on x = 0.
    static func mountains(_ brush: SceneBrush, width: Double) {
        func ridge(height: Double, waves: Double, shift: Double, _ colors: [UInt32], light: Double) {
            let ridge = CGMutablePath(), crest = CGMutablePath()
            ridge.move(to: CGPoint(x: -width / 2, y: 1))
            for x in stride(from: -width / 2, through: width / 2, by: 3) {
                let ends = min(1, min(x + width / 2, width / 2 - x) / (width * 0.2))
                let wave = 0.58 + 0.27 * sin(x * waves + shift) + 0.15 * sin(x * waves * 2.7 + shift * 2)
                let point = CGPoint(x: x, y: -height * ends * wave)
                ridge.addLine(to: point)
                if crest.isEmpty { crest.move(to: point) } else { crest.addLine(to: point) }
            }
            ridge.addLine(to: CGPoint(x: width / 2, y: 1))
            ridge.closeSubpath()
            brush.gradient(ridge, colors)
            brush.stroke(crest, 0xFFFFFF, 0.9, light)
        }
        ridge(height: 47, waves: 0.016, shift: 2.4, [0x4C82BC, 0x9CC6DC], light: 0.55)
        ridge(height: 33, waves: 0.024, shift: 0.4, [0x2C6A78, 0x66AC8C], light: 0.35)
    }

    static let hillFrame = CGRect(x: -164, y: -44, width: 328, height: 46)

    /// A green hill with a winding pass.
    static func hill(_ brush: SceneBrush) {
        let hill = ScenePath.path(
            """
            M-162 1 C-120 -5 -100 -22 -60 -29 C-32 -34 -18 -41 8 -41 C38 -41 55 -29 82 -22 \
            C115 -15 132 -4 162 1 Z
            """)
        brush.stroke(hill, 0x0F3428, 1.4)
        brush.gradient(hill, [0x9AD05E, 0x459A4C, 0x1E623F])
        brush.clipped(to: hill) {
            for index in 0..<70 {
                let tuft = ScenePath.ellipse(
                    -150 + 300 * dinoNoise(index, seed: 5), -2 - 32 * dinoNoise(index, seed: 6),
                    3 + 6 * dinoNoise(index, seed: 7), 1.4 + 1.8 * dinoNoise(index, seed: 8))
                brush.fill(tuft, index % 3 == 0 ? 0xC0E474 : 0x2A7A46, 0.42)
            }
            let bends: [ScenePath.Circle] = [
                (-62, 5, 6), (-12, -4, 4.8), (42, -8.6, 3.8), (50, -15, 3.2), (8, -19.6, 2.7),
                (-25, -24, 2.2), (-17, -29.4, 1.7), (10, -32.4, 1.3), (15, -37, 0.9), (5, -41, 0.5)
            ]
            let pass = ScenePath.tube(bends)
            brush.stroke(pass, 0x0F3428, 2.4, 0.5)
            brush.stroke(pass, 0xFFF3D0, 1.3)
            brush.gradient(pass, [0xB4B2B6, 0x64626C])
            brush.fill(ScenePath.tube(bends.map { ($0.x, $0.y, $0.radius * 0.07) }), 0xFFFFFF, 0.85)
        }
    }

    // MARK: The road around the Dock

    /// Height of the gums and of the longest teeth that hang from them.
    static let gum = 4.2
    static let tooth = 9.0

    /// Asphalt with a kerb along the bottom, from y = 0 down, centred on x = 0.
    static func road(_ brush: SceneBrush, _ size: CGSize) {
        let left = -size.width / 2, kerb = 4.2
        brush.gradient(ScenePath.rect(left, 0, size.width, size.height), [0x4A4D57, 0x30323A, 0x1D1F24])
        for index in 0..<Int(size.width * 6) {
            let stone = ScenePath.ellipse(
                left + size.width * dinoNoise(index, seed: 11), size.height * dinoNoise(index, seed: 12),
                0.35 + 0.7 * dinoNoise(index, seed: 13), 0.3 + 0.5 * dinoNoise(index, seed: 14))
            brush.fill(stone, [0x777B86, 0x121317, 0x9CA0AA][index % 3], 0.16 + 0.26 * dinoNoise(index, seed: 15))
        }
        for index in 0...Int(size.width / 13) {
            let block = ScenePath.rect(left + Double(index) * 13, size.height - kerb, 13, kerb)
            brush.fill(block, index % 2 == 0 ? 0xE5202C : 0xF9F5EE)
        }
    }

    // MARK: Effects

    static let effectFrame = CGRect(x: -9, y: -9, width: 18, height: 18)
    private static let heart = ScenePath.path(
        "M0 6.6 C-8.6 0.6 -7.4 -6.4 -3.4 -6.4 C-1.4 -6.4 -0.4 -5 0 -3.8 C0.4 -5 1.4 -6.4 3.4 -6.4 C7.4 -6.4 8.6 0.6 0 6.6 Z")

    static func effect(_ brush: SceneBrush, _ kind: DinoPair.Effect.Kind) {
        switch kind {
        case .heart:
            brush.cel(heart, [0xFF9AD0, 0xF02E7E], line: 0x4A0A2C, width: 1.2)
        case .bang:
            let mark = ScenePath.path("M-2.4 -7.4 C-1 -8.2 1 -8.2 2.4 -7.4 L1.4 2 L-1.4 2 Z")
            for part in [mark, ScenePath.ellipse(0, 5.6, 1.9, 1.9)] {
                brush.cel(part, [0xFFF08A, 0xFFB52E], line: 0x3A2406, width: 1.2)
            }
        }
    }

    static let puffFrame = CGRect(x: -8, y: -8, width: 16, height: 16)

    /// Dust behind the car.
    static func puff(_ brush: SceneBrush) {
        for (x, y, radius) in [(-2.4, 1.0, 4.4), (2.6, 1.4, 3.8), (0, -2, 4)] {
            brush.fill(ScenePath.ellipse(x, y, radius, radius), 0xF3E6CC)
        }
    }

    static let lampFrame = CGRect(x: -18, y: -18, width: 36, height: 36)
}
