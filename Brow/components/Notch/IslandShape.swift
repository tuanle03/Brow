//
//  IslandShape.swift
//  Brow
//
//  The island's outline on both kinds of display.
//

import SwiftUI

enum IslandStyle {
    /// Grows out of the screen edge around the physical notch.
    case notch
    /// Floats below the screen edge, as wide as its content.
    case capsule
}

struct IslandShape: Shape {
    var style: IslandStyle
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat
    /// Leaves out the edge that touches the screen border, for stroking. A
    /// capsule has no such edge.
    var openTop = false

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        switch style {
        case .capsule:
            let radius = min(bottomCornerRadius, rect.height / 2, rect.width / 2)
            return RoundedRectangle(cornerRadius: max(0, radius), style: .continuous).path(in: rect)
        case .notch where openTop:
            return NotchBottomBorder(topCornerRadius: topCornerRadius, bottomCornerRadius: bottomCornerRadius).path(in: rect)
        case .notch:
            return NotchShape(topCornerRadius: topCornerRadius, bottomCornerRadius: bottomCornerRadius).path(in: rect)
        }
    }
}
