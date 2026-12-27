//
//  V8ClosedPill.swift
//  Brow
//
//  The closed island around a physical notch: a lane on each side of the
//  cutout, music on the left and AI on the right. Displays without a notch use
//  `CapsulePill`. Purely a rendering layer — what to show is resolved by
//  `AIAppModel.closedPillContent`.
//
//  Draws no background/shape of its own — `ContentView`'s outer
//  `.background(V6Palette.ink).clipShape(currentNotchShape)` is the single
//  fill+shape for the whole island (closed pill and open panel alike). A
//  second nested `NotchShape` fill here would drift out of sync with the
//  outer one (different padding) and show up as a black band around this
//  pill instead of one seamless shape.
//

import SwiftUI

struct V8ClosedPill: View {
    var content: ClosedPillContent

    /// `ContentView`'s `@Namespace var albumArtNamespace` — threaded down so
    /// the album art can `matchedGeometryEffect` into `NotchHomeView`'s open
    /// player (`AlbumArtView`'s `albumArtImage` uses the same id/namespace).
    var albumArtNamespace: Namespace.ID

    /// Only read for `.attention` — the winning session, looked up by the
    /// caller. Kept as a parameter (not an `AIAppModel` dependency) so this
    /// view stays a pure renderer.
    var attentionSession: AgentSession?
    /// How many requests are waiting. Shown when > 1.
    var attentionCount: Int = 1
    /// How far the only running session or activity is: "3/7", "40%".
    var progress: String?

    /// By the time `.mascot` is shown nothing is running or waiting, so the
    /// only thing left is a brief `.approved`/`.denied` flash right after a
    /// decision, else `.idle`. Computed by the caller.
    var mascotState: BrowMascot.MascotState = .idle
    /// A phone or accessory that is about to run out.
    var low: DeviceBattery?

    var height: CGFloat
    /// Width of this screen's cutout, kept free of content.
    var notchWidth: CGFloat

    /// Per-side lane width. Music needs room for the cover and a short
    /// marquee; glyphs only need 24pt. Both lanes are always equal so the
    /// reserved gap stays centered on the cutout.
    private var laneWidth: CGFloat {
        guard low != nil else { return contentWidth }
        return content == .empty ? LowDeviceBadge.width : contentWidth + 8 + LowDeviceBadge.width
    }

    private var contentWidth: CGFloat {
        switch content {
        case .lanes(music: true, _): 74
        case .finished: 92
        // Five digits and more, such as "11/14", need the wider lane.
        case .lanes where (progress?.count ?? 0) > 3: 62
        default: 44
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            // `Color.clear` holds the width: a stack drops an empty lane, frame
            // included, and the other one would slide under the cutout.
            Color.clear.frame(width: laneWidth).overlay(alignment: .leading) { left }
            Color.clear.frame(width: notchWidth)
            Color.clear.frame(width: laneWidth).overlay(alignment: .trailing) {
                HStack(spacing: 8) {
                    right
                    if let low { LowDeviceBadge(device: low) }
                }
            }
        }
        .frame(width: notchedClosedPillWidth(notchWidth: notchWidth, laneWidth: laneWidth), height: height)
    }

    @ViewBuilder
    private var left: some View {
        switch content {
        case .attention:
            UnifiedBarsGlyph(
                mode: .waiting,
                tint: IslandStatus.tint(for: attentionSession?.phase ?? .waitingForApproval)
            )
        case .lanes(music: true, _):
            HStack(spacing: 8) {
                ClosedAlbumArt(namespace: albumArtNamespace)
                ClosedSongMarquee(width: laneWidth - 28)
            }
        case let .finished(peek):
            FinishedMark(kind: peek.kind)
        case .mascot:
            BrowMascot(state: mascotState, size: 20)
        case .lanes, .empty:
            EmptyView()
        }
    }

    @ViewBuilder
    private var right: some View {
        switch content {
        case .attention where attentionCount > 1:
            label("\(attentionCount)")
        case let .finished(peek):
            Text(peek.title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(V6Palette.paper)
                .lineLimit(1)
                .accessibilityLabel("\(peek.title) \(peek.detail)")
        case let .lanes(_, running) where running > 0:
            HStack(spacing: 4) {
                UnifiedBarsGlyph(mode: .running, tint: IslandStatus.running)
                label(progress ?? "\(running)")
            }
        case .lanes:
            ClosedSpectrum()
        case .attention, .mascot, .empty:
            EmptyView()
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .foregroundStyle(V6Palette.paper.opacity(0.85))
            .lineLimit(1)
            .fixedSize()
    }
}

/// The sign of what the pill shows for a moment, shared with `CapsulePill`.
struct FinishedMark: View {
    var kind: FinishedPeek.Kind

    private var look: (symbol: String, tint: Color) {
        switch kind {
        case .done: ("checkmark.circle.fill", IslandStatus.completed)
        case .failed: ("exclamationmark.circle.fill", IslandStatus.waitingForApproval)
        case .limit: ("gauge.with.dots.needle.67percent", IslandStatus.waiting)
        }
    }

    var body: some View {
        Image(systemName: look.symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(look.tint)
            .accessibilityHidden(true)
    }
}

/// The lane beside the cutout is too narrow for most titles, so they scroll.
private struct ClosedSongMarquee: View {
    @ObservedObject private var musicManager = MusicManager.shared
    var width: CGFloat

    var body: some View {
        MarqueeText(
            .constant(musicManager.songTitle),
            font: .caption,
            textColor: V6Palette.paper,
            minDuration: 0.4,
            frameWidth: max(0, width)
        )
    }
}

// MARK: - Previews

#Preview("Notch") {
    @Previewable @Namespace var namespace
    VStack(spacing: 12) {
        ForEach(
            [ClosedPillContent.attention(sessionID: "s1"), .lanes(music: true, running: 2),
             .lanes(music: true, running: 0), .lanes(music: false, running: 1),
             .finished(FinishedPeek(title: "shop", detail: "is done")), .mascot, .empty],
            id: \.self
        ) { content in
            V8ClosedPill(content: content, albumArtNamespace: namespace, attentionCount: 2, height: 32, notchWidth: 200)
                .background(V6Palette.ink)
        }
    }
    .padding(24)
}
