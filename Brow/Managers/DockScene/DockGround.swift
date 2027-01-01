//
//  DockGround.swift
//  Brow
//
//  The ground of the Dock scene. It rises over magnified icons, like a mouth
//  that opens, so that an icon never covers the teeth or anyone's feet.
//

import CoreGraphics

/// The Dock at one moment, in Cocoa screen coordinates.
struct DockState: Equatable {
    var bar: CGRect
    /// One slot per icon, as wide as the icon is magnified.
    var items: [CGRect]
}

struct DockGround {
    private static let step = 4.0
    /// Air between an icon and the teeth above it.
    private static let gap = 3.0
    /// The frame turns its corners here, so the ground has to be down again.
    private static let corner = 26.0

    private let start: Double
    private let lift: [Double]

    /// - Parameter rest: height of the tips of the teeth while nothing is magnified.
    init(from start: Double, to end: Double, dock: DockState, rest: Double) {
        let count = max(2, Int((end - start) / Self.step) + 2)
        var heights = [Double](repeating: 0, count: count)

        // Separators are narrow and stay low.
        for item in dock.items where item.width > dock.bar.height * 0.5 {
            let needed = Self.iconTop(item, in: dock.bar) + Self.gap - rest
            guard needed > 0 else { continue }
            let reach = item.width * 0.43 + 15
            let first = max(0, Int((item.midX - reach - start) / Self.step))
            let last = min(count - 1, Int((item.midX + reach - start) / Self.step))
            guard first <= last else { continue }
            for index in first...last { heights[index] = max(heights[index], needed) }
        }

        for _ in 0..<3 { heights = Self.smoothed(heights) }
        for index in 0..<count {
            let inside = min(1, Double(min(index, count - 1 - index)) * Self.step / Self.corner)
            heights[index] *= inside * inside * (3 - 2 * inside)
        }
        self.start = start
        lift = heights
    }

    /// Top of the picture in an icon. At rest a 60 point icon has a 64 point slot and
    /// its picture fills 93 % of its height.
    static func iconTop(_ item: CGRect, in bar: CGRect) -> Double {
        bar.minY + bar.height * 0.15 + item.width * 0.9375 * 0.934
    }

    var peak: Double { lift.max() ?? 0 }

    func height(at x: Double) -> Double {
        let place = min(max((x - start) / Self.step, 0), Double(lift.count - 1) - 0.001)
        let index = Int(place)
        return lift[index] + (lift[index + 1] - lift[index]) * (place - Double(index))
    }

    func slope(at x: Double) -> Double { (height(at: x + 5) - height(at: x - 5)) / 10 }

    /// Mean of each value and its three neighbours on both sides.
    private static func smoothed(_ values: [Double]) -> [Double] {
        values.indices.map { index in
            (-3...3).reduce(0) { sum, offset in
                let neighbour = index + offset
                return values.indices.contains(neighbour) ? sum + values[neighbour] : sum
            } / 7
        }
    }
}
