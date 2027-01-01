//
//  SceneBrush.swift
//  Brow
//
//  Drawing tools for the Dock scene. Art units: x to the right, y down.
//

import AppKit

struct SceneBrush {
    let context: CGContext

    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    /// The dinosaurs are drawn many times a second with the same few colours.
    private static var gradients: [[UInt32]: CGGradient] = [:]

    static func color(_ hex: UInt32, _ alpha: Double = 1) -> CGColor {
        CGColor(
            srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255,
            blue: Double(hex & 255) / 255, alpha: alpha)
    }

    /// - Parameter scale: pixels per art unit.
    static func image(_ frame: CGRect, scale: Double, _ draw: (SceneBrush) -> Void) -> CGImage? {
        let width = max(1, Int((frame.width * scale).rounded(.up)))
        let height = max(1, Int((frame.height * scale).rounded(.up)))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.translateBy(x: 0, y: Double(height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -frame.minX, y: -frame.minY)
        draw(SceneBrush(context: context))
        return context.makeImage()
    }

    func fill(_ path: CGPath, _ hex: UInt32, _ alpha: Double = 1) {
        context.addPath(path)
        context.setFillColor(Self.color(hex, alpha))
        context.fillPath()
    }

    func stroke(_ path: CGPath, _ hex: UInt32, _ width: Double, _ alpha: Double = 1) {
        context.addPath(path)
        context.setStrokeColor(Self.color(hex, alpha))
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.strokePath()
    }

    func line(from start: CGPoint, to end: CGPoint, _ hex: UInt32, _ width: Double, _ alpha: Double = 1) {
        let path = CGMutablePath()
        path.move(to: start)
        path.addLine(to: end)
        stroke(path, hex, width, alpha)
    }

    func line(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, _ hex: UInt32, _ width: Double, _ alpha: Double = 1) {
        line(from: CGPoint(x: x1, y: y1), to: CGPoint(x: x2, y: y2), hex, width, alpha)
    }

    /// Draws with its own position, turn and scale.
    func moved(x: Double = 0, y: Double = 0, turn: Double = 0, scaleX: Double = 1, _ draw: () -> Void) {
        context.saveGState()
        context.translateBy(x: x, y: y)
        context.scaleBy(x: scaleX, y: 1)
        context.rotate(by: turn)
        draw()
        context.restoreGState()
    }

    func clipped(to path: CGPath, _ draw: () -> Void) {
        context.saveGState()
        context.addPath(path)
        context.clip()
        draw()
        context.restoreGState()
    }

    /// Fills from the top of the path to its bottom.
    func gradient(_ path: CGPath, _ colors: [UInt32]) {
        guard let gradient = Self.gradients[colors] ?? Self.makeGradient(colors.map { Self.color($0) }) else { return }
        Self.gradients[colors] = gradient
        let box = path.boundingBoxOfPath
        clipped(to: path) {
            context.drawLinearGradient(
                gradient, start: box.origin, end: CGPoint(x: box.minX, y: box.maxY),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
    }

    func glow(radius: Double, _ hex: UInt32, _ alpha: Double) {
        guard let gradient = Self.makeGradient([Self.color(hex, alpha), Self.color(hex, 0)]) else { return }
        context.drawRadialGradient(
            gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: radius, options: [])
    }

    /// An outlined shape with flat comic shading: shadow low on the left, light high on the right.
    func cel(
        _ path: CGPath, _ colors: [UInt32], line: UInt32, width: Double = 1.5, shade: Double = 0.24,
        light: Double = 0.34
    ) {
        stroke(path, line, width * 2)
        gradient(path, colors)
        let box = path.boundingBoxOfPath.insetBy(dx: -4, dy: -4)
        clipped(to: path) {
            for (x, y, tint, alpha) in [(1.3, -2.1, line, shade), (-0.5, 1, 0xFFFFFF, light)] {
                let rim = CGMutablePath() // what the shape leaves free when it is shifted a little
                rim.addRect(box)
                rim.addPath(path, transform: CGAffineTransform(translationX: x, y: y))
                context.addPath(rim)
                context.setFillColor(Self.color(tint, alpha))
                context.fillPath(using: .evenOdd)
            }
        }
    }

    private static func makeGradient(_ colors: [CGColor]) -> CGGradient? {
        CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)
    }
}

/// Shapes, written down the way a drawing program exports them.
enum ScenePath {
    typealias Point = (x: Double, y: Double)
    typealias Circle = (x: Double, y: Double, radius: Double)

    static func ellipse(_ x: Double, _ y: Double, _ radiusX: Double, _ radiusY: Double) -> CGPath {
        CGPath(ellipseIn: CGRect(x: x - radiusX, y: y - radiusY, width: radiusX * 2, height: radiusY * 2), transform: nil)
    }

    static func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double, corner: Double = 0) -> CGPath {
        let rect = CGRect(x: x, y: y, width: width, height: height)
        let corner = min(corner, width / 2, height / 2)
        return CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
    }

    static func polygon(_ points: [Point]) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: points.map { CGPoint(x: $0.x, y: $0.y) })
        path.closeSubpath()
        return path
    }

    /// Reads "M x y L x y C x1 y1 x2 y2 x y Q x1 y1 x y Z". Absolute coordinates only.
    static func path(_ text: String) -> CGPath {
        let path = CGMutablePath(), scanner = Scanner(string: text)
        scanner.charactersToBeSkipped = CharacterSet(charactersIn: " ,\n")
        func point() -> CGPoint { CGPoint(x: scanner.scanDouble() ?? 0, y: scanner.scanDouble() ?? 0) }
        while let command = scanner.scanCharacter() {
            switch command {
            case "M": path.move(to: point())
            case "L": path.addLine(to: point())
            case "C":
                let first = point(), second = point()
                path.addCurve(to: point(), control1: first, control2: second)
            case "Q":
                let control = point()
                path.addQuadCurve(to: point(), control: control)
            default: path.closeSubpath()
            }
        }
        return path
    }

    /// A smooth closed outline through the points.
    static func blob(_ points: [Point]) -> CGPath {
        let path = CGMutablePath(), count = points.count
        path.move(to: CGPoint(x: points[0].x, y: points[0].y))
        for index in 0..<count {
            let before = points[(index + count - 1) % count], start = points[index]
            let end = points[(index + 1) % count], after = points[(index + 2) % count]
            path.addCurve(
                to: CGPoint(x: end.x, y: end.y),
                control1: CGPoint(x: start.x + (end.x - before.x) / 6, y: start.y + (end.y - before.y) / 6),
                control2: CGPoint(x: end.x - (after.x - start.x) / 6, y: end.y - (after.y - start.y) / 6))
        }
        path.closeSubpath()
        return path
    }

    /// A tube of changing thickness through the circles, with round ends.
    static func tube(_ circles: [Circle]) -> CGPath {
        let last = circles.count - 1
        func circle(_ index: Int) -> Circle { circles[min(max(index, 0), last)] }
        func spline(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ u: Double) -> Double {
            0.5 * (2 * b + (c - a) * u + (2 * a - 5 * b + 4 * c - d) * u * u + (3 * b - a - 3 * c + d) * u * u * u)
        }
        var course: [Circle] = []
        for index in 0..<last {
            let a = circle(index - 1), b = circle(index), c = circle(index + 1), d = circle(index + 2)
            for part in 0..<8 {
                let u = Double(part) / 8
                course.append((
                    spline(a.x, b.x, c.x, d.x, u), spline(a.y, b.y, c.y, d.y, u),
                    max(0.1, spline(a.radius, b.radius, c.radius, d.radius, u))))
            }
        }
        course.append(circles[last])

        var left: [Point] = [], right: [Point] = []
        for index in course.indices {
            let here = course[index], from = course[max(index - 1, 0)], to = course[min(index + 1, course.count - 1)]
            let length = max(0.001, hypot(to.x - from.x, to.y - from.y))
            let acrossX = -(to.y - from.y) / length * here.radius, acrossY = (to.x - from.x) / length * here.radius
            left.append((here.x + acrossX, here.y + acrossY))
            right.append((here.x - acrossX, here.y - acrossY))
        }
        let start = course[0], end = course[course.count - 1]
        return polygon(left + right.reversed())
            .union(ellipse(start.x, start.y, start.radius, start.radius))
            .union(ellipse(end.x, end.y, end.radius, end.radius))
    }
}
