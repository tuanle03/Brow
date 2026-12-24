//
//  MarqueeTextView.swift
//  Brow
//
//  Created by Richard Kunkli on 08/08/2024.
//

import SwiftUI

/// Text that scrolls when it is wider than its space.
///
/// Core Animation moves the finished text, so a running marquee costs the app
/// nothing. A repeating SwiftUI animation would lay out and draw every frame here,
/// for as long as a song plays.
struct MarqueeText: View {
    @Binding var text: String
    let font: Font
    let nsFont: NSFont.TextStyle
    let textColor: Color
    let minDuration: Double
    let frameWidth: CGFloat

    /// `minDuration` is how long the start of the text stays before it moves.
    init(
        _ text: Binding<String>, font: Font = .body, nsFont: NSFont.TextStyle = .body, textColor: Color = .primary,
        minDuration: Double = 3.0, frameWidth: CGFloat = 200
    ) {
        _text = text
        self.font = font
        self.nsFont = nsFont
        self.textColor = textColor
        self.minDuration = minDuration
        self.frameWidth = frameWidth
    }

    var body: some View {
        Marquee(text: text, font: font, color: textColor, delay: minDuration, width: frameWidth)
            .frame(width: frameWidth, height: NSFont.preferredFont(forTextStyle: nsFont).pointSize * 1.3)
            .accessibilityElement()
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isStaticText)
    }
}

private struct Marquee: NSViewRepresentable, Equatable {
    var text: String
    var font: Font
    var color: Color
    var delay: Double
    var width: CGFloat

    func makeNSView(context: Context) -> MarqueeView { MarqueeView() }

    func updateNSView(_ view: MarqueeView, context: Context) {
        view.show(self, colorScheme: context.environment.colorScheme)
    }
}

private final class MarqueeView: NSView {
    private static let gap: CGFloat = 20
    /// Points per second.
    private static let speed: CGFloat = 30

    private let label = NSHostingView(rootView: AnyView(EmptyView()))
    private var shown: Marquee?
    /// Zero while the text fits.
    private var distance: CGFloat = 0

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        label.wantsLayer = true
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // The song title opens the player when it is clicked.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ marquee: Marquee, colorScheme: ColorScheme) {
        guard marquee != shown else { return }
        let onlyColor = shown.map { $0.text == marquee.text && $0.font == marquee.font && $0.width == marquee.width } ?? false
        shown = marquee
        if !onlyColor {
            label.rootView = content(marquee, copies: 1, colorScheme)
            let width = label.fittingSize.width
            distance = width > marquee.width ? width + Self.gap : 0
        }
        label.rootView = content(marquee, copies: distance > 0 ? 2 : 1, colorScheme)
        guard !onlyColor else { return }
        label.frame = CGRect(origin: .zero, size: label.fittingSize)
        scroll()
    }

    private func content(_ marquee: Marquee, copies: Int, _ colorScheme: ColorScheme) -> AnyView {
        AnyView(
            HStack(spacing: Self.gap) {
                ForEach(0..<copies, id: \.self) { _ in Text(marquee.text) }
            }
            .font(marquee.font)
            .foregroundStyle(marquee.color)
            .lineLimit(1)
            .fixedSize()
            .environment(\.colorScheme, colorScheme)
        )
    }

    // A layer drops its animations when it leaves the window.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { scroll() }
    }

    private func scroll() {
        label.layer?.removeAnimation(forKey: "scroll")
        guard distance > 0, let shown, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let moving = distance / Self.speed
        let animation = CAKeyframeAnimation(keyPath: "transform.translation.x")
        animation.duration = shown.delay + moving
        animation.values = [0, 0, -distance]
        animation.keyTimes = [0, NSNumber(value: shown.delay / animation.duration), 1]
        animation.repeatCount = .infinity
        label.layer?.add(animation, forKey: "scroll")
    }
}
