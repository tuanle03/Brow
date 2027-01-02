import Foundation
@testable import Brow

/// Docks as measured on macOS 26 with 60 point icons that grow to 128 under the pointer.
enum DockFixture {
    static let barHeight = 80.0
    static let centre = 620.0

    /// `pointer` counts in icons from the left: 3.5 is the middle of the fourth one.
    static func dock(icons: Int = 12, pointer: Double? = nil) -> DockState {
        let widths = (0..<icons).map { index -> Double in
            guard let pointer else { return 64 }
            let away = abs(Double(index) + 0.5 - pointer)
            return away < 3 ? 64 + 67 * cos(.pi / 2 * away / 3) : 64
        }
        let width = widths.reduce(0, +) + 14
        var x = centre - width / 2 + 7
        let items = widths.map { width -> CGRect in
            defer { x += width }
            return CGRect(x: x, y: 5, width: width, height: barHeight)
        }
        return DockState(bar: CGRect(x: centre - width / 2, y: 5, width: width, height: barHeight), items: items)
    }

    /// Top of the picture in an icon, from a screenshot: it starts 12 points above the bottom
    /// of the bar and is 0.876 of the slot's width high.
    static func pictureTop(_ item: CGRect) -> Double { 5 + 12 + item.width * 0.876 }
}
