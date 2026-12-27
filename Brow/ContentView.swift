//
//  ContentView.swift
//  BrowApp
//
//  Created by Harsh Vardhan Goswami  on 02/08/24
//  Modified by Richard Kunkli on 24/08/2024.
//

import AVFoundation
import Combine
import Defaults
import KeyboardShortcuts
import SwiftUI
import SwiftUIIntrospect

@MainActor
struct ContentView: View {
    @EnvironmentObject var vm: BrowViewModel
    @ObservedObject var webcamManager = WebcamManager.shared

    @ObservedObject var coordinator = BrowViewCoordinator.shared
    @ObservedObject var musicManager = MusicManager.shared
    @ObservedObject var batteryModel = BatteryStatusViewModel.shared
    @ObservedObject private var deviceBatteries = DeviceBatteryCenter.shared
    @ObservedObject var brightnessManager = BrightnessManager.shared
    @ObservedObject var volumeManager = VolumeManager.shared
    @ObservedObject private var claudeStore = ClaudeCodeStore.shared
    @State private var hoverTask: Task<Void, Never>?
    @State private var isHovering: Bool = false
    @State private var anyDropDebounceTask: Task<Void, Never>?
    @ObservedObject private var attention = AttentionCenter.shared
    /// The tab to go back to once the panel is no longer needed. Set only while
    /// this display's panel shows something the user did not open it for.
    @State private var viewBeforeAttention: NotchViews?
    /// Whether that opened the panel, or it was open already.
    @State private var openedForAttention = false
    /// When the open panel last changed what its AI tab shows.
    @State private var surfaceShownAt = Date.distantPast

    /// External-display HUDs carry the UUID of the screen under the pointer;
    /// every other sneak peek has no target and shows on all screens.
    private var sneakPeekTargetsThisScreen: Bool {
        guard let target = coordinator.sneakPeek.targetScreenUUID else { return true }
        return target == vm.screenUUID
    }

    /// Task 2.7: brief `.approved`/`.denied` flash for the v8 closed pill's
    /// `.mascot` case, set from `claudeStore.recentlyResolved` (still the
    /// live source of truth for decisions) and self-cleared back to nil
    /// (→ `.idle`) after `mascotFlashDuration`.
    @State private var mascotFlashState: BrowMascot.MascotState?
    @State private var mascotFlashTask: Task<Void, Never>?
    private let mascotFlashDuration: Duration = .seconds(1.2)

    @State private var gestureProgress: CGFloat = .zero

    @State private var haptics: Bool = false

    @Namespace var albumArtNamespace

    @Default(.useMusicVisualizer) var useMusicVisualizer

    @Default(.showNotHumanFace) var showNotHumanFace

    // Shared interactive spring for movement/resizing to avoid conflicting animations
    private let animationSpring = Animation.interactiveSpring(response: 0.38, dampingFraction: 0.8, blendDuration: 0)

    private let extendedHoverPadding: CGFloat = 30
    /// Between the header, the tab and the device row.
    private let layoutSpacing: CGFloat = 8
    private let zeroHeightHoverPadding: CGFloat = 10

    private var topCornerRadius: CGFloat {
       ((vm.notchState == .open) && Defaults[.cornerRadiusScaling])
                ? cornerRadiusInsets.opened.top
                : cornerRadiusInsets.closed.top
    }

    private var bottomCornerRadius: CGFloat {
        if vm.notchState == .open && Defaults[.cornerRadiusScaling] { return cornerRadiusInsets.opened.bottom }
        if vm.notchState == .closed && vm.islandStyle == .capsule { return capsule.height / 2 }
        return cornerRadiusInsets.closed.bottom
    }

    private var currentNotchShape: IslandShape {
        IslandShape(style: vm.islandStyle, topCornerRadius: topCornerRadius, bottomCornerRadius: bottomCornerRadius)
    }

    private var computedChinWidth: CGFloat {
        var chinWidth: CGFloat = vm.closedNotchSize.width

        if coordinator.expandingView.type == .battery && coordinator.expandingView.show
            && vm.notchState == .closed && Defaults[.showPowerStatusNotifications]
        {
            chinWidth = 640
        } else if (!coordinator.expandingView.show || coordinator.expandingView.type == .music)
            && vm.notchState == .closed && (musicManager.isPlaying || !musicManager.isPlayerIdle)
            && coordinator.musicLiveActivityEnabled && !vm.hideOnClosed
        {
            chinWidth += (2 * max(0, vm.effectiveClosedNotchHeight - 12) + 20)
        } else if !coordinator.expandingView.show && vm.notchState == .closed
            && (!musicManager.isPlaying && musicManager.isPlayerIdle) && Defaults[.showNotHumanFace]
            && !vm.hideOnClosed
        {
            chinWidth += (2 * max(0, vm.effectiveClosedNotchHeight - 12) + 20)
        }

        return chinWidth
    }

    /// Height of the opened header lane (`BrowHeader`), matching the frame in
    /// `NotchLayout`'s open branch.
    private var openHeaderHeight: CGFloat { max(24, vm.effectiveClosedNotchHeight) }

    /// Cap the auto-height AI surface content grows to before it scrolls.
    /// `maxOpenNotchHeight` minus the header and the panel's bottom padding /
    /// margin, so header + content + padding stays within the window.
    private var openSurfaceMaxHeight: CGFloat {
        max(120, maxOpenNotchHeight - openHeaderHeight - 24 - openHeaderInset - deviceRowSpace)
    }

    /// What the row with the device batteries adds to the opened panel.
    private var deviceRowSpace: CGFloat {
        deviceBatteries.devices.isEmpty ? 0 : DeviceBatteryRow.height + layoutSpacing
    }

    /// Height for the opened `mainLayout`:
    /// - AI tab → `nil`, so the panel auto-sizes to header + the measured,
    ///   capped surface content (the single `NotchShape` fill/clip hugs it).
    /// - home / shelf → the fixed `openNotchSize.height`, plus the device row.
    /// - closed → `nil` (intrinsic closed-pill size).
    private var openPanelHeight: CGFloat? {
        guard vm.notchState == .open else { return nil }
        return coordinator.currentView == .ai ? nil : openNotchSize.height + openHeaderInset + deviceRowSpace
    }

    // MARK: - Capsule (display without a notch)

    private var capsule: CapsuleMetrics { CapsuleMetrics(stripHeight: vm.closedNotchSize.height) }

    /// The opened capsule panel is rounded at the top too, so its header sits a
    /// little lower.
    private var openHeaderInset: CGFloat {
        vm.islandStyle == .capsule && vm.notchState == .open ? CapsuleMetrics.openedHeaderInset : 0
    }

    /// Gap between the island and the screen edge.
    private var topGap: CGFloat {
        guard vm.islandStyle == .capsule else { return 0 }
        if vm.notchState == .open { return CapsuleMetrics.openedGap }
        return capsuleItem == nil ? 0 : capsule.gap
    }

    /// Space between the island's edge and its content.
    private var horizontalInset: CGFloat {
        guard vm.notchState == .open else {
            return vm.islandStyle == .capsule ? 0 : cornerRadiusInsets.closed.bottom
        }
        let shoulder = Defaults[.cornerRadiusScaling] ? cornerRadiusInsets.opened.top : cornerRadiusInsets.opened.bottom
        // A capsule has no shoulders; `openedSideMargin` is outside its edge.
        return vm.islandStyle == .capsule ? shoulder - CapsuleMetrics.openedSideMargin : shoulder
    }

    /// What the closed capsule shows; nil when it is hidden, or on a notch.
    private var capsuleItem: CapsuleItem? {
        guard vm.islandStyle == .capsule, vm.notchState == .closed, !coordinator.helloAnimationRunning else { return nil }
        // Volume and brightness also show in full screen, where the rest hides.
        if hudShowsHere { return .hud }
        guard vm.effectiveClosedNotchHeight > 0 else { return nil }
        if coordinator.expandingView.show, coordinator.expandingView.type == .battery,
           Defaults[.showPowerStatusNotifications] {
            return .battery
        }
        let content = v8ClosedPillContent
        if content == .empty, deviceBatteries.low == nil, Defaults[.selectedIdleVisualizer] != nil,
           !musicManager.isPlaying, musicManager.isPlayerIdle {
            return .idleAnimation
        }
        return .pill(content)
    }

    private var hudShowsHere: Bool {
        guard coordinator.sneakPeek.show, sneakPeekTargetsThisScreen else { return false }
        switch coordinator.sneakPeek.type {
        case .volume, .brightness, .backlight, .mic: return true
        default: return false
        }
    }

    @ViewBuilder
    private func capsuleContent(_ item: CapsuleItem) -> some View {
        switch item {
        case .hud:
            // Reads a copy: hiding the HUD resets the value, and the bar would
            // drop to zero while it fades out.
            let value = coordinator.sneakPeek.value
            CapsuleHUD(
                type: coordinator.sneakPeek.type,
                value: Binding(get: { value }, set: { coordinator.sneakPeek.value = $0 }),
                icon: coordinator.sneakPeek.icon,
                displayName: hudScreen?.localizedName,
                height: capsule.height,
                onChange: hudAction
            )
        case .battery:
            HStack(spacing: 8) {
                Text(batteryModel.statusText)
                BrowBatteryView(
                    batteryWidth: 30,
                    isCharging: batteryModel.isCharging,
                    isInLowPowerMode: batteryModel.isInLowPowerMode,
                    isPluggedIn: batteryModel.isPluggedIn,
                    levelBattery: batteryModel.levelBattery,
                    isForNotification: true
                )
            }
            .capsuleLine(height: capsule.height)
        case .idleAnimation:
            if let animation = Defaults[.selectedIdleVisualizer] {
                LottieView(url: animation.url, speed: animation.speed, loopMode: .loop)
                    .scaleEffect(animation.scale, anchor: .center)
                    .frame(width: capsule.height - 4, height: capsule.height - 4)
                    .clipped()
                    .capsuleLine(height: capsule.height)
            }
        case let .pill(content):
            CapsulePill(
                content: content,
                height: capsule.height,
                albumArtNamespace: albumArtNamespace,
                session: v8AttentionSession(for: content),
                attentionCount: AIAppModel.shared.waitingCount,
                running: AIAppModel.shared.onlyRunning,
                mascotState: mascotFlashState ?? .idle,
                low: deviceBatteries.low
            )
        }
    }

    /// The external screen whose brightness the HUD is about.
    private var hudScreen: NSScreen? {
        guard coordinator.sneakPeek.type == .brightness, let target = coordinator.sneakPeek.targetScreenUUID,
              let screen = NSScreen.screen(withUUID: target), let id = screen.displayID,
              CGDisplayIsBuiltin(id) == 0 else { return nil }
        return screen
    }

    /// What dragging the HUD bar changes. Nil when it cannot be set from here.
    private var hudAction: ((CGFloat) -> Void)? {
        switch coordinator.sneakPeek.type {
        case .brightness:
            if let id = hudScreen?.displayID {
                return { level in
                    let center = DisplayControlCenter.shared
                    guard let display = center.externalDisplays().first(where: { $0.id == id }) else { return }
                    center.setBrightness(Double(level), on: display)
                }
            }
            return { BrightnessManager.shared.setAbsolute(value: Float32($0)) }
        case .volume where coordinator.sneakPeek.targetScreenUUID == nil:
            return { VolumeManager.shared.setAbsolute(Float32($0)) }
        default:
            return nil
        }
    }

    var body: some View {
        // Calculate scale based on gesture progress only
        let gestureScale: CGFloat = {
            guard gestureProgress != 0 else { return 1.0 }
            let scaleFactor = 1.0 + gestureProgress * 0.01
            return max(0.6, scaleFactor)
        }()
        
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                let mainLayout = NotchLayout()
                    .frame(alignment: .top)
                    .padding(.top, openHeaderInset)
                    .padding(.horizontal, horizontalInset)
                    .padding([.horizontal, .bottom], vm.notchState == .open ? 12 : 0)
                    // Single fill for the whole island (closed pill + open
                    // panel): `V6Palette.ink`, painted once here and clipped
                    // to `currentNotchShape`. v8 content views (`V8ClosedPill`,
                    // `IslandSurfaceView`) must NOT paint their own
                    // background/shape — a second nested fill drifts out of
                    // sync with this one (different padding/size) and shows
                    // up as a mismatched black frame around an inset panel.
                    .background(V6Palette.ink)
                    .clipShape(currentNotchShape)
                    .overlay {
                        // Animated rainbow halo — only while Claude Code
                        // is waiting on the user AND the notch is open.
                        // No border in closed state, no border once the
                        // queue is empty.
                        if !claudeStore.pending.isEmpty && vm.notchState == .open {
                            rainbowNotchHalo
                                .allowsHitTesting(false)
                                .transition(.opacity)
                        }
                    }
                    .overlay(alignment: .top) {
                        if vm.islandStyle == .notch {
                            Rectangle()
                                .fill(.black)
                                .frame(height: 1)
                                .padding(.horizontal, topCornerRadius)
                        }
                    }
                    .shadow(
                        color: ((vm.notchState == .open || isHovering) && Defaults[.enableShadow])
                            ? .black.opacity(0.7) : .clear, radius: Defaults[.cornerRadiusScaling] ? 6 : 4
                    )
                    .padding(
                        .bottom,
                        vm.effectiveClosedNotchHeight == 0 ? 10 : 0
                    )
                
                mainLayout
                    .frame(height: openPanelHeight)
                    .conditionalModifier(true) { view in
                        // Task 2.7: close timing aligned to the v8 spec's
                        // reference morph (open: spring 0.42/0.8, close:
                        // smooth 0.3s) — `currentNotchShape` is the single
                        // `NotchShape` instance both states clip through,
                        // so this animation interpolates its corner radii
                        // (`NotchShape.animatableData`) rather than
                        // cross-fading two shapes.
                        let openAnimation = Animation.spring(response: 0.42, dampingFraction: 0.8, blendDuration: 0)
                        let closeAnimation = Animation.smooth(duration: 0.3)
                        
                        return view
                            .animation(vm.notchState == .open ? openAnimation : closeAnimation, value: vm.notchState)
                            .animation(.smooth, value: gestureProgress)
                    }
                    .padding(
                        .horizontal,
                        vm.islandStyle == .capsule && vm.notchState == .open ? CapsuleMetrics.openedSideMargin : 0
                    )
                    .padding(.top, topGap)
                    .padding(.bottom, capsuleItem == nil ? 0 : capsule.gap + vm.chinHeight)
                    // The strip around a closed capsule, up to the screen edge,
                    // belongs to it. macOS only sends clicks to pixels that are
                    // not fully transparent.
                    .background(alignment: .top) {
                        if capsuleItem != nil {
                            Color.black.opacity(0.01)
                        } else if topGap > 0 {
                            Color.black.opacity(0.01).frame(height: topGap)
                        }
                    }
                    .animation(.smooth(duration: 0.3), value: capsuleItem)
                    .animation(.smooth(duration: 0.3), value: deviceBatteries.low?.id)
                    .contentShape(Rectangle())
                    .onGeometryChange(for: CGSize.self, of: \.size) { vm.islandSize = $0 }
                    .onHover { hovering in
                        handleHover(hovering)
                    }
                    .onTapGesture {
                        doOpen()
                    }
                    .conditionalModifier(Defaults[.enableGestures]) { view in
                        view
                            .panGesture(direction: .down) { translation, phase in
                                handleDownGesture(translation: translation, phase: phase)
                            }
                    }
                    // Close-on-swipe-up is a CLOSED-pill affordance only. macOS
                    // delivers mouse-wheel and two-finger trackpad scrolls as
                    // scrollWheel events, which `panGesture`'s ScrollMonitor
                    // can't tell apart from a swipe — so while the panel is
                    // OPEN, scrolling its (now scrollable) content would
                    // accumulate an up-swipe and collapse the island. Gate the
                    // up-monitor to the closed state so open-panel scrolls go to
                    // the ScrollView only; the opened panel is dismissed by
                    // click-outside / hover-away / auto-collapse instead.
                    .conditionalModifier(Defaults[.closeGestureEnabled] && Defaults[.enableGestures] && vm.notchState == .closed) { view in
                        view
                            .panGesture(direction: .up) { translation, phase in
                                handleUpGesture(translation: translation, phase: phase)
                            }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: .sharingDidFinish)) { _ in
                        if vm.notchState == .open && !isHovering && !vm.isBatteryPopoverActive {
                            hoverTask?.cancel()
                            hoverTask = Task {
                                try? await Task.sleep(for: .milliseconds(100))
                                guard !Task.isCancelled else { return }
                                await MainActor.run {
                                    if self.vm.notchState == .open && !self.isHovering && !self.vm.isBatteryPopoverActive && !SharingStateManager.shared.preventNotchClose {
                                        self.vm.close()
                                    }
                                }
                            }
                        }
                    }
                    .onChange(of: vm.notchState) { _, newState in
                        if newState == .closed && isHovering {
                            withAnimation {
                                isHovering = false
                            }
                        }
                    }
                    .onChange(of: vm.isBatteryPopoverActive) {
                        if !vm.isBatteryPopoverActive && !isHovering && vm.notchState == .open && !SharingStateManager.shared.preventNotchClose {
                            hoverTask?.cancel()
                            hoverTask = Task {
                                try? await Task.sleep(for: .milliseconds(100))
                                guard !Task.isCancelled else { return }
                                await MainActor.run {
                                    if !self.vm.isBatteryPopoverActive && !self.isHovering && self.vm.notchState == .open && !SharingStateManager.shared.preventNotchClose {
                                        self.vm.close()
                                    }
                                }
                            }
                        }
                    }
                    .sensoryFeedback(.alignment, trigger: haptics)
                    .contextMenu {
                        Button("Settings") {
                            DispatchQueue.main.async {
                                SettingsWindowController.shared.showWindow()
                            }
                        }
                        .keyboardShortcut(KeyEquivalent(","), modifiers: .command)
                        //                    Button("Edit") { // Doesnt work....
                        //                        let dn = DynamicNotch(content: EditPanelView())
                        //                        dn.toggle()
                        //                    }
                        //                    .keyboardShortcut("E", modifiers: .command)
                    }
                if vm.chinHeight > 0 && vm.islandStyle == .notch {
                    Rectangle()
                        .fill(Color.black.opacity(0.01))
                        .frame(width: computedChinWidth, height: vm.chinHeight)
                }
            }
        }
        .padding(.bottom, 8)
        .frame(maxWidth: windowSize.width, maxHeight: windowSize.height, alignment: .top)
        .compositingGroup()
        .scaleEffect(
            x: gestureScale,
            y: gestureScale,
            anchor: .top
        )
        .animation(.smooth, value: gestureProgress)
        .background(dragDetector)
        .preferredColorScheme(.dark)
        .environmentObject(vm)
        .onChange(of: attention.alerts) { openForAttention() }
        .onChange(of: attention.wantsPanel) { _, wantsPanel in
            if !wantsPanel { closeAfterAttention() }
        }
        .onChange(of: vm.notchState) { _, state in
            if state == .closed { panelClosed() } else { deviceBatteries.panelOpened() }
            surfaceShownAt = Date()
        }
        .onChange(of: currentIslandSurface) { surfaceShownAt = Date() }
        .onChange(of: AIAppModel.shared.isDrafting) { _, isDrafting in
            if !isDrafting { draftEnded() }
        }
        .onChange(of: claudeStore.recentlyResolved.first?.id) { _, newID in
            handleDecisionResolved(newID)
        }
        .onChange(of: vm.anyDropZoneTargeting) { _, isTargeted in
            anyDropDebounceTask?.cancel()

            if isTargeted {
                if vm.notchState == .closed {
                    coordinator.currentView = .shelf
                    doOpen()
                }
                return
            }

            anyDropDebounceTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }

                if vm.dropEvent {
                    vm.dropEvent = false
                    return
                }

                vm.dropEvent = false
                if !SharingStateManager.shared.preventNotchClose {
                    vm.close()
                }
            }
        }
    }

    @ViewBuilder
    func NotchLayout() -> some View {
        VStack(alignment: .leading, spacing: layoutSpacing) {
            VStack(alignment: .leading) {
                if coordinator.helloAnimationRunning {
                    Spacer()
                    HelloAnimation(onFinish: {
                        vm.closeHello()
                    }).frame(
                        width: getClosedNotchSize().width,
                        height: 80
                    )
                    .padding(.top, 40)
                    Spacer()
                } else if let item = capsuleItem {
                    capsuleContent(item)
                        .transition(.opacity)
                } else {
                    if coordinator.expandingView.type == .battery && coordinator.expandingView.show
                        && vm.notchState == .closed && Defaults[.showPowerStatusNotifications]
                    {
                        HStack(spacing: 0) {
                            HStack {
                                Text(batteryModel.statusText)
                                    .font(.subheadline)
                                    .foregroundStyle(.white)
                            }

                            Rectangle()
                                .fill(.black)
                                .frame(width: vm.closedNotchSize.width + 10)

                            HStack {
                                BrowBatteryView(
                                    batteryWidth: 30,
                                    isCharging: batteryModel.isCharging,
                                    isInLowPowerMode: batteryModel.isInLowPowerMode,
                                    isPluggedIn: batteryModel.isPluggedIn,
                                    levelBattery: batteryModel.levelBattery,
                                    isForNotification: true
                                )
                            }
                            .frame(width: 76, alignment: .trailing)
                        }
                        .frame(height: vm.effectiveClosedNotchHeight, alignment: .center)
                      } else if (coordinator.sneakPeek.show && sneakPeekTargetsThisScreen) && Defaults[.inlineHUD] && (coordinator.sneakPeek.type != .music) && (coordinator.sneakPeek.type != .battery) && vm.notchState == .closed {
                          InlineHUD(type: $coordinator.sneakPeek.type, value: $coordinator.sneakPeek.value, icon: $coordinator.sneakPeek.icon, hoverAnimation: $isHovering, gestureProgress: $gestureProgress)
                              .transition(.opacity)
                      } else if (!coordinator.expandingView.show || coordinator.expandingView.type == .music) && vm.notchState == .closed && !vm.hideOnClosed && (v8ClosedPillContent != .empty || deviceBatteries.low != nil) {
                          // The `|| type == .music` clause: still show while
                          // the dedicated music sneak-peek is expanding.
                          V8ClosedPill(
                              content: v8ClosedPillContent,
                              albumArtNamespace: albumArtNamespace,
                              attentionSession: v8AttentionSession(for: v8ClosedPillContent),
                              attentionCount: AIAppModel.shared.waitingCount,
                              progress: AIAppModel.shared.onlyRunning?.progress,
                              mascotState: mascotFlashState ?? .idle,
                              low: deviceBatteries.low,
                              height: vm.closedNotchSize.height,
                              // On a notched screen this IS the cutout width.
                              notchWidth: vm.closedNotchSize.width
                          )
                          .frame(alignment: .center)
                      } else if !coordinator.expandingView.show && vm.notchState == .closed && (!musicManager.isPlaying && musicManager.isPlayerIdle) && Defaults[.selectedIdleVisualizer] != nil && !vm.hideOnClosed {
                          IdleLottieActivity()
                       } else if vm.notchState == .open {
                           BrowHeader()
                               .frame(height: max(24, vm.effectiveClosedNotchHeight))
                               .opacity(gestureProgress != 0 ? 1.0 - min(abs(gestureProgress) * 0.1, 0.3) : 1.0)
                       } else {
                           Rectangle().fill(.clear).frame(width: vm.closedNotchSize.width - 20, height: vm.effectiveClosedNotchHeight)
                       }

                      if (coordinator.sneakPeek.show && sneakPeekTargetsThisScreen) {
                          if (coordinator.sneakPeek.type != .music) && (coordinator.sneakPeek.type != .battery) && !Defaults[.inlineHUD] && vm.notchState == .closed {
                              SystemEventIndicatorModifier(
                                  eventType: $coordinator.sneakPeek.type,
                                  value: $coordinator.sneakPeek.value,
                                  icon: $coordinator.sneakPeek.icon,
                                  sendEventBack: { newVal in
                                      switch coordinator.sneakPeek.type {
                                      case .volume:
                                          VolumeManager.shared.setAbsolute(Float32(newVal))
                                      case .brightness:
                                          BrightnessManager.shared.setAbsolute(value: Float32(newVal))
                                      default:
                                          break
                                      }
                                  }
                              )
                              .padding(.bottom, 10)
                              .padding(.leading, 4)
                              .padding(.trailing, 8)
                          }
                          // Old sneak peek music
                          else if coordinator.sneakPeek.type == .music {
                              if vm.notchState == .closed && !vm.hideOnClosed && Defaults[.sneakPeekStyles] == .standard {
                                  HStack(alignment: .center) {
                                      Image(systemName: "music.note")
                                      GeometryReader { geo in
                                          MarqueeText(.constant(musicManager.songTitle + " - " + musicManager.artistName),  textColor: Defaults[.playerColorTinting] ? Color(nsColor: musicManager.avgColor).ensureMinimumBrightness(factor: 0.6) : .gray, minDuration: 1, frameWidth: geo.size.width)
                                      }
                                  }
                                  .foregroundStyle(.gray)
                                  .padding(.bottom, 10)
                              }
                          }
                      }
                  }
              }
              .conditionalModifier(vm.islandStyle == .notch && (((coordinator.sneakPeek.show && sneakPeekTargetsThisScreen) && (coordinator.sneakPeek.type == .music) && vm.notchState == .closed && !vm.hideOnClosed && Defaults[.sneakPeekStyles] == .standard) || ((coordinator.sneakPeek.show && sneakPeekTargetsThisScreen) && (coordinator.sneakPeek.type != .music) && (vm.notchState == .closed)))) { view in
                  view
                      .fixedSize()
              }
              .zIndex(2)
            if vm.notchState == .open {
                VStack {
                    switch coordinator.currentView {
                    case .ai:
                        IslandSurfaceView(
                            surface: currentIslandSurface,
                            model: AIAppModel.shared,
                            onJump: { session in
                                Task {
                                    // On failure stay open: the panel shows why.
                                    if await TerminalJumpService.jump(to: session) { vm.close() }
                                }
                            },
                            maxContentHeight: openSurfaceMaxHeight
                        )
                    case .home:
                        NotchHomeView(albumArtNamespace: albumArtNamespace)
                    case .shelf:
                        ShelfView()
                    }
                }
                .transition(
                    .scale(scale: 0.8, anchor: .top)
                    .combined(with: .opacity)
                    .animation(.smooth(duration: 0.35))
                )
                .zIndex(1)
                .allowsHitTesting(vm.notchState == .open)
                .opacity(gestureProgress != 0 ? 1.0 - min(abs(gestureProgress) * 0.1, 0.3) : 1.0)
                if !deviceBatteries.devices.isEmpty {
                    DeviceBatteryRow(devices: deviceBatteries.devices, now: deviceBatteries.now)
                        .transition(.opacity)
                        // Above the glow around the album cover.
                        .zIndex(2)
                }
            }
        }
        .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .data], delegate: GeneralDropTargetDelegate(isTargeted: $vm.generalDropTargeting))
    }

    @ViewBuilder
    var dragDetector: some View {
        if Defaults[.boringShelf] && vm.notchState == .closed {
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        .onDrop(of: [.fileURL, .url, .utf8PlainText, .plainText, .data], isTargeted: $vm.dragDetectorTargeting) { providers in
            vm.dropEvent = true
            ShelfStateViewModel.shared.load(providers)
            return true
        }
        } else {
            EmptyView()
        }
    }

    private func doOpen() {
        // Whichever way the panel opens, a request or the news in the closed
        // island is what the user is after.
        if AIAppModel.shared.waitingCount > 0 || attention.finished != nil {
            coordinator.currentView = .ai
        }
        AIAppModel.shared.activities.prune(now: Date())
        attention.dismissFinished()
        withAnimation(animationSpring) {
            vm.open()
        }
    }

    // MARK: - Rainbow halo

    /// Same corner radii as `currentNotchShape` but as an open path —
    /// only the two concave shoulders + the bottom U, no top edge. A capsule
    /// is stroked all the way around.
    private var currentNotchBottomBorder: IslandShape {
        var shape = currentNotchShape
        shape.openTop = true
        return shape
    }

    /// Animated angular-gradient stroke that runs along the notch's
    /// visible outline (3 corners + bottom edge) whenever Claude Code is
    /// waiting on the user. Uses `TimelineView` so it ticks every
    /// animation frame without driving us through `@State`.
    @ViewBuilder
    private var rainbowNotchHalo: some View {
        TimelineView(.animation) { context in
            // 4-second loop. truncatingRemainder gives us a 0..<4 sawtooth
            // that we map onto a full 360° rotation of the gradient.
            let t = context.date.timeIntervalSinceReferenceDate
            let angle = Angle.degrees((t.truncatingRemainder(dividingBy: 4) / 4) * 360)
            let gradient = AngularGradient(
                gradient: Gradient(colors: [
                    .red, .orange, .yellow, .green, .cyan, .blue, .purple, .pink, .red
                ]),
                center: .center,
                angle: angle
            )
            ZStack {
                // Outer soft glow.
                currentNotchBottomBorder
                    .stroke(gradient, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    .blur(radius: 5)
                    .opacity(0.75)
                // Sharp inner stroke.
                currentNotchBottomBorder
                    .stroke(gradient, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    .opacity(0.95)
            }
        }
    }

    // MARK: - Opening for a request

    /// Opens on the display in use when the alert came. The others show it in the
    /// closed island.
    private func openForAttention() {
        guard attention.wantsPanel, attention.screenUUID == vm.screenUUID else { return }
        if viewBeforeAttention == nil { viewBeforeAttention = coordinator.currentView }
        withAnimation(.smooth) { coordinator.currentView = .ai }
        if vm.notchState == .closed {
            openedForAttention = true
            // Not `doOpen`: that is the user opening the panel.
            withAnimation(animationSpring) { vm.open() }
        }
    }

    /// Puts everything back the way it was before `openForAttention`.
    private func closeAfterAttention() {
        guard viewBeforeAttention != nil, vm.notchState == .open, !AIAppModel.shared.isDrafting else { return }
        // Someone reading what just finished closes the panel by leaving it.
        if isHovering, case .completionCard = currentIslandSurface { return }
        if openedForAttention {
            withAnimation(animationSpring) { vm.close() }
        } else {
            restoreView()
        }
    }

    /// The panel was held open for a text that is now sent or deleted.
    private func draftEnded() {
        guard vm.notchState == .open, !attention.wantsPanel else { return }
        if viewBeforeAttention != nil {
            closeAfterAttention()
        } else if !vm.isMouseHovering() {
            // Long enough to start over.
            handleHover(false, after: .seconds(1.5))
        }
    }

    private func restoreView() {
        if let view = viewBeforeAttention, coordinator.currentView == .ai {
            withAnimation(.smooth) { coordinator.currentView = view }
        }
        viewBeforeAttention = nil
        openedForAttention = false
    }

    private func panelClosed() {
        if let window = NSApp.keyWindow as? BrowSkyLightWindow, window.screen?.displayUUID == vm.screenUUID {
            window.returnKeyboard()
        }
        // The panel opens with a finished turn only until the user has seen it.
        // One that came up as the panel closed was not seen.
        if coordinator.currentView == .ai, Date().timeIntervalSince(surfaceShownAt) > 1,
           case let .completionCard(sessionID) = currentIslandSurface,
           let session = AIAppModel.shared.state.sessionsByID[sessionID] {
            AIAppModel.shared.dismissCompletion(session)
        }
        restoreView()
    }

    /// What the opened AI tab shows: the request that waits longest, else a turn
    /// that just finished, else the list.
    private var currentIslandSurface: IslandSurface {
        let model = AIAppModel.shared
        if let waiting = model.waitingSessions.first {
            return waiting.phase == .waitingForAnswer
                ? .questionCard(sessionID: waiting.id) : .approvalCard(sessionID: waiting.id)
        }
        if let completed = model.completionCardSession(now: Date()) {
            return .completionCard(sessionID: completed.id)
        }
        return .sessionList
    }

    /// Precedence-resolved content for the closed-notch `V8ClosedPill`.
    /// Reuses the coordinator/`Defaults` flags the old ad-hoc branches read
    /// (`musicLiveActivityEnabled` + `isPlaying`/`isPlayerIdle` for music,
    /// `showNotHumanFace` for the idle mascot) — `mascotEnabled` also
    /// requires no `selectedIdleVisualizer` chosen, preserving the old
    /// branch order where a custom Lottie idle visualizer always won over
    /// the built-in mascot (`IdleLottieActivity` stays a separate fallback
    /// below this pill for that case).
    private var v8ClosedPillContent: ClosedPillContent {
        // A capsule has no room below for the new-song peek, so it shows the
        // song itself for that long.
        let songPeek = vm.islandStyle == .capsule && coordinator.sneakPeek.show && coordinator.sneakPeek.type == .music
            && Defaults[.sneakPeekStyles] == .standard
        return AIAppModel.shared.closedPillContent(
            musicPlaying: songPeek
                || ((musicManager.isPlaying || !musicManager.isPlayerIdle) && coordinator.musicLiveActivityEnabled),
            mascotEnabled: showNotHumanFace && Defaults[.selectedIdleVisualizer] == nil,
            finished: attention.finished
        )
    }

    /// The session behind an `.attention` pill.
    private func v8AttentionSession(for content: ClosedPillContent) -> AgentSession? {
        guard case let .attention(sessionID) = content else { return nil }
        return AIAppModel.shared.state.sessionsByID[sessionID]
    }

    /// Fires a brief `.approved`/`.denied` mascot flash whenever a new
    /// entry lands at the head of `claudeStore.recentlyResolved` (a fresh
    /// decision, not merely `recentlyResolved` mutating in some other way —
    /// `newID` only changes when index 0 itself changes). Self-clears back
    /// to `nil` (→ `.idle`) after `mascotFlashDuration`, cancelling any
    /// still-pending clear from a previous flash so back-to-back decisions
    /// each get their own full window.
    private func handleDecisionResolved(_ newID: UUID?) {
        guard newID != nil, let outcome = claudeStore.recentlyResolved.first?.outcome else { return }
        let flash: BrowMascot.MascotState
        switch outcome {
        case .decided(.deny):  flash = .denied
        case .decided:         flash = .approved
        case .withdrawn:       return
        }
        mascotFlashTask?.cancel()
        mascotFlashState = flash
        mascotFlashTask = Task {
            try? await Task.sleep(for: mascotFlashDuration)
            guard !Task.isCancelled else { return }
            await MainActor.run { mascotFlashState = nil }
        }
    }

    // MARK: - Hover Management

    private func handleHover(_ hovering: Bool, after delay: Duration = .milliseconds(180)) {
        if coordinator.firstLaunch { return }
        hoverTask?.cancel()
        
        if hovering {
            withAnimation(animationSpring) {
                isHovering = true
            }
            
            if vm.notchState == .closed && Defaults[.enableHaptics] {
                haptics.toggle()
            }
            
            guard vm.notchState == .closed,
                  !coordinator.sneakPeek.show,
                  Defaults[.openNotchOnHover] else { return }
            
            hoverTask = Task {
                try? await Task.sleep(for: .seconds(Defaults[.minimumHoverDuration]))
                guard !Task.isCancelled else { return }
                
                await MainActor.run {
                    guard self.vm.notchState == .closed,
                          self.isHovering,
                          !self.coordinator.sneakPeek.show else { return }
                    
                    self.doOpen()
                }
            }
        } else {
            hoverTask = Task {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }

                await MainActor.run {
                    // Auto-height fix (commit bdc1377): the opened AI panel
                    // hugs its content, so a measurement/expand resizes the
                    // panel under a stationary pointer — a subview slides out
                    // from under the cursor and SwiftUI fires a spurious
                    // `.onHover(false)`. Acting on it closed the notch, the
                    // closed pill reappeared under the pointer, `.onHover(true)`
                    // reopened it → open/close flicker loop. Gate the close on
                    // the LIVE pointer actually being outside the island:
                    // `isMouseHovering()` hit-tests `notchSize`, which `open()`
                    // sets to `openNotchSize` while open — so this is the
                    // opened panel's rect. Still inside → the exit was
                    // spurious, keep the panel open and the hover state intact.
                    if self.vm.isMouseHovering() { return }

                    withAnimation(animationSpring) {
                        self.isHovering = false
                    }

                    if self.vm.notchState == .open && !self.vm.isBatteryPopoverActive && !SharingStateManager.shared.preventNotchClose
                        && !AIAppModel.shared.isDrafting {
                        self.vm.close()
                    }
                }
            }
        }
    }

    // MARK: - Gesture Handling

    private func handleDownGesture(translation: CGFloat, phase: NSEvent.Phase) {
        guard vm.notchState == .closed else { return }

        if phase == .ended {
            withAnimation(animationSpring) { gestureProgress = .zero }
            return
        }

        withAnimation(animationSpring) {
            gestureProgress = (translation / Defaults[.gestureSensitivity]) * 20
        }

        if translation > Defaults[.gestureSensitivity] {
            if Defaults[.enableHaptics] {
                haptics.toggle()
            }
            withAnimation(animationSpring) {
                gestureProgress = .zero
            }
            doOpen()
        }
    }

    private func handleUpGesture(translation: CGFloat, phase: NSEvent.Phase) {
        guard vm.notchState == .open && !vm.isHoveringCalendar else { return }

        withAnimation(animationSpring) {
            gestureProgress = (translation / Defaults[.gestureSensitivity]) * -20
        }

        if phase == .ended {
            withAnimation(animationSpring) {
                gestureProgress = .zero
            }
        }

        if translation > Defaults[.gestureSensitivity] {
            withAnimation(animationSpring) {
                isHovering = false
            }
            if !SharingStateManager.shared.preventNotchClose { 
                gestureProgress = .zero
                vm.close()
            }

            if Defaults[.enableHaptics] {
                haptics.toggle()
            }
        }
    }
}

struct FullScreenDropDelegate: DropDelegate {
    @Binding var isTargeted: Bool
    let onDrop: () -> Void

    func dropEntered(info _: DropInfo) {
        isTargeted = true
    }

    func dropExited(info _: DropInfo) {
        isTargeted = false
    }

    func performDrop(info _: DropInfo) -> Bool {
        isTargeted = false
        onDrop()
        return true
    }

}

struct GeneralDropTargetDelegate: DropDelegate {
    @Binding var isTargeted: Bool

    func dropEntered(info: DropInfo) {
        isTargeted = true
    }

    func dropExited(info: DropInfo) {
        isTargeted = false
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        return DropProposal(operation: .cancel)
    }

    func performDrop(info: DropInfo) -> Bool {
        return false
    }
}

#Preview {
    let vm = BrowViewModel()
    vm.open()
    return ContentView()
        .environmentObject(vm)
        .frame(width: vm.notchSize.width, height: vm.notchSize.height)
}
