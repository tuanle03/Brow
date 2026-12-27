//
//  CapsulePill.swift
//  Brow
//
//  The closed island on a display without a notch: one line, as wide as its
//  content. Like `V8ClosedPill` it paints no background or shape of its own;
//  `ContentView` does that once for the whole island.
//

import Defaults
import SwiftUI

/// What the closed capsule shows.
enum CapsuleItem: Equatable {
    case hud
    case battery
    case idleAnimation
    case pill(ClosedPillContent)
}

struct CapsulePill: View {
    var content: ClosedPillContent
    var height: CGFloat
    var albumArtNamespace: Namespace.ID

    /// The session that needs the user.
    var session: AgentSession?
    /// How many requests are waiting.
    var attentionCount = 1
    /// The only running session or activity, if there is just one.
    var running: (title: String, progress: String?)?
    var mascotState: BrowMascot.MascotState = .idle
    /// A phone or accessory that is about to run out.
    var low: DeviceBattery?

    private var glyphSize: CGFloat { min(18, height - 2) }

    var body: some View {
        HStack(spacing: 8) {
            switch content {
            case .attention:
                attention
            case let .lanes(music, running):
                if music {
                    ClosedAlbumArt(namespace: albumArtNamespace, side: min(18, height - 6))
                    HugWidth(max: 240) { ClosedSongText() }
                }
                if music, running > 0 {
                    Rectangle().fill(V6Palette.paper.opacity(0.2)).frame(width: 1, height: 14)
                }
                if running > 0 {
                    sessions(running, besideMusic: music)
                } else {
                    ClosedSpectrum()
                }
            case let .finished(peek):
                FinishedMark(kind: peek.kind)
                HugWidth(max: 320) { Text(peek.title).fontWeight(.semibold) + Text(" \(peek.detail)") }
            case .mascot:
                BrowMascot(state: mascotState, size: min(16, height - 6)).frame(width: 24, height: height)
            case .empty:
                UnifiedBarsGlyph(mode: .idle, size: glyphSize, tint: IslandStatus.idle)
            }
            if let low { LowDeviceBadge(device: low) }
        }
        .capsuleLine(height: height)
    }

    @ViewBuilder
    private var attention: some View {
        UnifiedBarsGlyph(
            mode: .waiting,
            size: glyphSize,
            tint: IslandStatus.tint(for: session?.phase ?? .waitingForApproval)
        )
        .padding(.horizontal, -3) // the bars leave that much room inside their box
        HugWidth(max: 320) {
            Text(session?.spotlightWorkspaceName ?? "Claude").fontWeight(.semibold)
                + Text(" \(session?.attentionText ?? "needs approval")")
        }
        if attentionCount > 1 {
            Text("1/\(attentionCount)")
                .monospacedDigit()
                .foregroundStyle(V6Palette.paper.opacity(0.6))
                .accessibilityLabel("\(attentionCount) requests are waiting")
        }
    }

    @ViewBuilder
    private func sessions(_ count: Int, besideMusic: Bool) -> some View {
        UnifiedBarsGlyph(mode: .running, size: glyphSize, tint: IslandStatus.running)
            .padding(.horizontal, -3)
        if besideMusic {
            Text(running?.progress ?? "\(count)").monospacedDigit().accessibilityLabel("\(count) running")
        } else if let running {
            HugWidth(max: 200) { Text(running.title) }
            if let progress = running.progress {
                Text(progress).monospacedDigit().foregroundStyle(V6Palette.paper.opacity(0.6))
            }
        } else {
            Text("\(count) running").monospacedDigit()
        }
    }
}

/// Volume, brightness, keyboard backlight and microphone, on one line.
struct CapsuleHUD: View {
    var type: SneakContentType
    @Binding var value: CGFloat
    var icon: String
    /// Whose brightness this is. Nil when there is nothing to tell apart.
    var displayName: String?
    var height: CGFloat
    /// Nil makes the bar read-only.
    var onChange: ((CGFloat) -> Void)?

    @Default(.showClosedNotchHUDPercentage) private var showValue

    private var symbol: String {
        switch type {
        case .volume where !icon.isEmpty: return icon
        case .volume:
            if value <= 0 { return "speaker.slash.fill" }
            return value < 0.34 ? "speaker.wave.1.fill" : value < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
        case .brightness: return value < 0.5 ? "sun.min.fill" : "sun.max.fill"
        case .backlight: return value > 0.5 ? "light.max" : "light.min"
        case .mic: return value > 0 ? "mic.fill" : "mic.slash.fill"
        default: return "circle"
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            // Fixed width: the capsule must not change size while the value does.
            Image(systemName: symbol)
                .contentTransition(.interpolate)
                .frame(width: 18)
            if let displayName {
                HugWidth(max: 160) { Text(displayName) }.foregroundStyle(V6Palette.paper.opacity(0.7))
            }
            if type == .mic {
                Text(value > 0 ? "Mic unmuted" : "Mic muted")
            } else {
                DraggableProgressBar(value: $value, onChange: onChange)
                    .frame(width: 110)
                    .allowsHitTesting(onChange != nil)
                if showValue {
                    Text("\(Int((value * 100).rounded()))")
                        .monospacedDigit()
                        .frame(width: 24, alignment: .trailing)
                }
            }
        }
        .capsuleLine(height: height)
    }
}

extension View {
    /// Shared look of every capsule line.
    func capsuleLine(height: CGFloat) -> some View {
        font(.system(size: 12))
            .foregroundStyle(V6Palette.paper)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 10)
            .frame(height: height)
    }
}

/// Takes the width its content needs, up to a limit. `frame(maxWidth:)` would
/// take the whole limit even for a short text.
struct HugWidth: Layout {
    var max: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = Swift.min(max, proposal.width ?? max)
        return subviews.first?.sizeThatFits(ProposedViewSize(width: width, height: proposal.height)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

// MARK: - Music pieces, shared with `V8ClosedPill`

/// Morphs into the opened player's cover through `namespace`.
struct ClosedAlbumArt: View {
    @ObservedObject private var musicManager = MusicManager.shared
    var namespace: Namespace.ID
    var side: CGFloat = 20

    var body: some View {
        Image(nsImage: musicManager.albumArt)
            .resizable()
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: MusicPlayerImageSizes.cornerRadiusInset.closed))
            .matchedGeometryEffect(id: "albumArt", in: namespace)
            .frame(width: side, height: side)
    }
}

/// Title and artist as one text, so the artist is what gets cut first.
struct ClosedSongText: View {
    @ObservedObject private var musicManager = MusicManager.shared

    var body: some View {
        let title = Text(musicManager.songTitle)
        if musicManager.artistName.isEmpty {
            title
        } else {
            title + Text("  \(musicManager.artistName)").foregroundColor(V6Palette.paper.opacity(0.6))
        }
    }
}

struct ClosedSpectrum: View {
    @ObservedObject private var musicManager = MusicManager.shared
    @Default(.useMusicVisualizer) private var useMusicVisualizer
    @Default(.coloredSpectrogram) private var coloredSpectrogram

    var body: some View {
        if useMusicVisualizer {
            Rectangle()
                .fill(
                    coloredSpectrogram
                        ? Color(nsColor: musicManager.avgColor).gradient
                        : Color.gray.gradient
                )
                .frame(width: 16, height: 12)
                .mask {
                    AudioSpectrumView(isPlaying: $musicManager.isPlaying)
                        .frame(width: 16, height: 12)
                }
        } else {
            LottieAnimationContainer()
                .frame(width: 16, height: 12)
        }
    }
}
