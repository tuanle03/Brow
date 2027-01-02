//
//  DockSceneController.swift
//  Brow
//
//  Keeps the Dock scene behind the Dock: when it shows, when it moves, and when
//  nothing at all has to run.
//

import AppKit
import Combine
import Defaults

@MainActor
final class DockSceneController: NSObject, ObservableObject {
    /// Why there is no scene although it is switched on.
    enum Problem {
        case needsAccessibility
        case dockOnTheSide
    }

    static let shared = DockSceneController()

    @Published private(set) var problem: Problem?
    private(set) var mode = DockSceneMode.hidden
    private(set) var window: NSWindow?
    private(set) var view: DockSceneView?

    /// How far above the Dock the pointer still counts as being on it.
    private static let pointerMargin = 5.0
    /// How near to the edge of the screen the pointer brings up a hidden Dock.
    private static let edge = 6.0
    /// A busy Dock misses a question once in a while. The scene waits this long for the next answer.
    private static let patience = 0.3

    private let reader: DockReading
    private let isTrusted: () -> Bool
    private let hidesItself: () -> Bool
    private let pointer: () -> CGPoint

    private var isOn = false
    private var subscriptions: Set<AnyCancellable> = []
    private var windowSubscription: AnyCancellable?
    private var monitors: [Any] = []
    /// Notices a Dock that comes up, moves or changes without the pointer.
    private var timer: Timer?
    /// Runs only while something moves, or is about to.
    private var displayLink: CADisplayLink?
    private var lastFrame = 0.0
    private var awakeUntil = 0.0

    private var dock: DockState?
    private var dockChanged = 0.0
    private var readsIconsUntil = 0.0
    private var unansweredSince: Double?
    private var lastPointer = CGPoint.zero
    private var movingSince: Double?
    private var stillPicture: DockState?

    init(
        reader: DockReading = DockTracker(), isTrusted: @escaping () -> Bool = { AXIsProcessTrusted() },
        hidesItself: @escaping () -> Bool = { DockTracker.hidesItself },
        pointer: @escaping () -> CGPoint = { NSEvent.mouseLocation }
    ) {
        self.reader = reader
        self.isTrusted = isTrusted
        self.hidesItself = hidesItself
        self.pointer = pointer
    }

    // MARK: On and off

    /// Follows the setting from now on.
    func start() {
        guard subscriptions.isEmpty else { return }
        Defaults.publisher(.showDockScene, options: [])
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.followSetting() } }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: .accessibilityAuthorizationChanged)
            .sink { [weak self] _ in Task { @MainActor in self?.check() } }
            .store(in: &subscriptions)
        followSetting()
    }

    func stop() {
        subscriptions = []
        switchOff()
    }

    /// True when there is nothing left that could use power.
    var isIdle: Bool { window == nil && timer == nil && displayLink == nil && monitors.isEmpty }
    var isAwake: Bool { displayLink != nil }

    private func followSetting() {
        Defaults[.showDockScene] ? switchOn() : switchOff()
    }

    private func switchOn() {
        guard !isOn else { return }
        isOn = true
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        let moved = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerMoved() }
        }
        let clicked = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerClicked() }
        }
        monitors = [moved, clicked].compactMap { $0 }
        check()
    }

    private func switchOff() {
        isOn = false
        timer?.invalidate()
        timer = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        sleep()
        hide()
        windowSubscription = nil
        window = nil
        view = nil
        dock = nil
        unansweredSince = nil
        report(nil)
    }

    private func report(_ problem: Problem?) {
        if self.problem != problem { self.problem = problem }
    }

    // MARK: Awake or asleep

    private func wake() {
        guard displayLink == nil, let screen = dock.flatMap({ DockTracker.screen(under: $0.bar) }) ?? NSScreen.main else {
            return
        }
        let link = screen.displayLink(target: self, selector: #selector(frame(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        displayLink = link
        lastFrame = CACurrentMediaTime()
    }

    private func sleep() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func frame(_ link: CADisplayLink) {
        lastFrame = CACurrentMediaTime()
        advance(to: lastFrame)
    }

    /// Runs twice a second while the scene is switched on.
    func check(at now: Double = CACurrentMediaTime()) {
        guard isOn else { return }
        guard isTrusted() else {
            sleep()
            hide()
            return report(.needsAccessibility)
        }
        if now - lastFrame > 1 { sleep() } // the screen it belonged to is gone
        advance(to: now)
    }

    func pointerMoved() {
        let place = pointer()
        let isAtEdge = NSScreen.screens.contains { screen in
            NSMouseInRect(place, screen.frame, false) && place.y < screen.frame.minY + Self.edge
        }
        guard isOn, isAtEdge || isOnDock(place) else { return }
        awakeUntil = CACurrentMediaTime() + 1.5
        if problem == nil { wake() }
    }

    private func pointerClicked() {
        let place = pointer()
        guard mode == .moving, isOnDock(place), let window else { return }
        view?.click(at: place.x - window.frame.minX)
    }

    private func isOnDock(_ place: CGPoint) -> Bool {
        guard mode != .hidden, let dock else { return false }
        let bar = dock.bar
        // A magnified icon is part of the Dock, the window above it is not.
        let top = dock.items.reduce(bar.maxY) { max($0, DockGround.iconTop($1, in: bar)) }
        return bar.minX < place.x && place.x < bar.maxX
            && bar.minY - 10 < place.y && place.y < top + Self.pointerMargin
    }

    // MARK: One step

    /// Looks at the Dock and draws what is needed.
    func advance(to time: Double) {
        guard isOn else { return }
        guard let dock = currentDock(at: time) else {
            sleep()
            return hide()
        }
        guard dock.bar.width > dock.bar.height else {
            sleep()
            hide()
            return report(.dockOnTheSide)
        }
        report(nil)
        if dock != self.dock {
            self.dock = dock
            dockChanged = time
        }
        guard let screen = DockTracker.screen(under: dock.bar), dock.bar.maxY > screen.frame.minY + 1 else {
            hide()
            if time > awakeUntil { sleep() }
            return
        }
        if mode == .hidden { mode = .still } // from here on the pointer can be on it
        mode = DockSceneMode.decide(
            dock: dock, isOnScreen: true, hidesItself: hidesItself(), pointerOnDock: isOnDock(pointer()),
            scenePlaying: view?.isPlaying ?? false,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        draw(dock, on: screen, at: time)

        let isSettled = mode == .still && time > dockChanged + 0.5 && time > awakeUntil
        isSettled ? sleep() : wake()
    }

    private func currentDock(at time: Double) -> DockState? {
        if let state = readDock(at: time) {
            unansweredSince = nil
            return state
        }
        let since = unansweredSince ?? time
        unansweredSince = since
        return time - since < Self.patience ? dock : nil
    }

    /// Icons only change with the bar or with the pointer, and it takes several times as long to read them.
    private func readDock(at time: Double) -> DockState? {
        let place = pointer(), pointerMoved = place != lastPointer && isOnDock(place)
        lastPointer = place
        if let dock, time >= readsIconsUntil, !pointerMoved {
            guard let bar = reader.read(items: false)?.bar else { return nil }
            if bar == dock.bar { return dock }
        }
        let state = reader.read(items: true)
        if state != dock { readsIconsUntil = time + 0.3 }
        return state
    }

    private func draw(_ dock: DockState, on screen: NSScreen, at time: Double) {
        let window = self.window ?? makeWindow()
        // As wide as the screen, so that it can stay as it is while the Dock grows.
        let height = dock.bar.height + 5 + DockSceneView.headroom(forBarHeight: dock.bar.height)
        let frame = CGRect(x: screen.frame.minX, y: screen.frame.minY, width: screen.frame.width, height: height)
        if window.frame != frame { window.setFrame(frame, display: false) }

        func local(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: -frame.minX, dy: -frame.minY) }
        let local = DockState(bar: local(dock.bar), items: dock.items.map(local))
        if mode == .moving {
            let place = pointer(), since = movingSince ?? time
            movingSince = since
            stillPicture = nil
            view?.update(
                local, pointer: isOnDock(place) ? place.x - frame.minX : nil, time: time, sinceShown: time - since)
        } else if stillPicture != local {
            movingSince = nil
            stillPicture = local
            view?.drawStill(local)
        }
        if !window.isVisible { window.orderFrontRegardless() }
    }

    private func hide() {
        window?.orderOut(nil)
        mode = .hidden
        movingSince = nil
        stillPicture = nil
    }

    /// The same as for the notch.
    static func sharingType(isHidden: Bool) -> NSWindow.SharingType { isHidden ? .none : .readWrite }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 100, height: 100), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = NSWindow.Level(Int(CGWindowLevelForKey(.dockWindow)) - 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.setAccessibilityElement(false)
        window.setAccessibilityHidden(true)
        let view = DockSceneView(frame: .zero)
        window.contentView = view
        windowSubscription = Defaults.publisher(.hideFromScreenRecording)
            .sink { [weak window] in window?.sharingType = Self.sharingType(isHidden: $0.newValue) }
        self.window = window
        self.view = view
        return window
    }
}
