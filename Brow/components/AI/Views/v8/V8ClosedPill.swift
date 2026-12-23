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
    /// How many visible sessions currently need attention. Shown when > 1.
    var attentionCount: Int = 1

    /// By the time `.mascot` is shown nothing is running or waiting, so the
    /// only thing left is a brief `.approved`/`.denied` flash right after a
    /// decision, else `.idle`. Computed by the caller.
    var mascotState: BrowMascot.MascotState = .idle

    var height: CGFloat
    /// Width of this screen's cutout, kept free of content.
    var notchWidth: CGFloat

    /// Per-side lane width. Music needs room for the cover and a short
    /// marquee; glyphs only need 24pt. Both lanes are always equal so the
    /// reserved gap stays centered on the cutout.
    private var laneWidth: CGFloat {
        if case .lanes(music: true, _) = content { return 74 }
        return 44
    }

    var body: some View {
        HStack(spacing: 0) {
            // `Color.clear` holds the width: a stack drops an empty lane, frame
            // included, and the other one would slide under the cutout.
            Color.clear.frame(width: laneWidth).overlay(alignment: .leading) { left }
            Color.clear.frame(width: notchWidth)
            Color.clear.frame(width: laneWidth).overlay(alignment: .trailing) { right }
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
            count(attentionCount)
        case let .lanes(_, running) where running > 0:
            HStack(spacing: 4) {
                UnifiedBarsGlyph(mode: .running, tint: IslandStatus.running)
                count(running)
            }
        case .lanes:
            ClosedSpectrum()
        case .attention, .mascot, .empty:
            EmptyView()
        }
    }

    private func count(_ number: Int) -> some View {
        Text("\(number)")
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .foregroundStyle(V6Palette.paper.opacity(0.85))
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
            [ClosedPillContent.attention(sessionID: "s1"), .lanes(music: true, runningSessions: 2),
             .lanes(music: true, runningSessions: 0), .lanes(music: false, runningSessions: 1), .mascot, .empty],
            id: \.self
        ) { content in
            V8ClosedPill(content: content, albumArtNamespace: namespace, attentionCount: 2, height: 32, notchWidth: 200)
                .background(V6Palette.ink)
        }
    }
    .padding(24)
}
