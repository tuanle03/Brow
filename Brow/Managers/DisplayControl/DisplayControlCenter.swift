//
//  DisplayControlCenter.swift
//  Brow
//
//  Owns the external-display list, rebuilds it on hot-plug and wake, and is
//  the production DisplayControlEnvironment for the router.
//

import AppKit
import Combine
import Defaults

/// C callback — a nonisolated free function, since C function pointers
/// cannot carry actor isolation.
private func displayReconfigured(_ display: CGDirectDisplayID, _ flags: CGDisplayChangeSummaryFlags, _ userInfo: UnsafeMutableRawPointer?) {
    guard !flags.contains(.beginConfigurationFlag) else { return }
    DispatchQueue.main.async {
        MainActor.assumeIsolated { DisplayControlCenter.shared.scheduleRebuild(after: 1) }
    }
}

@MainActor
final class DisplayControlCenter: ObservableObject, DisplayControlEnvironment {
    static let shared = DisplayControlCenter()

    @Published private(set) var displays: [ExternalDisplay] = []
    /// Normalised names of HDMI/DP audio devices, for the Settings status column.
    @Published private(set) var displayAudioNames: Set<String> = []

    private(set) lazy var router = DisplayControlRouter(environment: self)

    /// After the last write, before asking the monitor whether it followed.
    private static let checkDelay: TimeInterval = 0.3
    private static let probeInterval: TimeInterval = 300

    private let dimmer = GammaDimmer(applier: CoreGraphicsGammaApplier())
    private let overlay = DimmingOverlay()
    private var overlayDisplays = Set<CGDirectDisplayID>()
    private var channels: [CGDirectDisplayID: DDCChannel] = [:]
    private var checks: [CGDirectDisplayID: DispatchWorkItem] = [:]
    /// Displays found to ignore brightness writes. Kept across sleep and
    /// replugging so their dimming survives; forgotten when Brow quits.
    private var ignoringDisplays = Set<String>()
    private var probeTimer: Timer?
    private let ddcQueue = DispatchQueue(label: "Brow.DisplayControl.DDC", qos: .userInitiated)
    private var isRunning = false
    private var rebuildGeneration = 0
    private var rebuildWorkItem: DispatchWorkItem?
    private var wakeObserver: NSObjectProtocol?

    private init() {}

    // MARK: - Lifecycle

    func start() {
        guard !isRunning else { return }
        isRunning = true
        CGDisplayRegisterReconfigurationCallback(displayReconfigured, nil)
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            // IOAVService handles go stale across sleep; the bus needs a moment after wake.
            MainActor.assumeIsolated { DisplayControlCenter.shared.scheduleRebuild(after: 2) }
        }
        rebuild()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        CGDisplayRemoveReconfigurationCallback(displayReconfigured, nil)
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
        rebuildWorkItem?.cancel()
        clearDisplays()
        displays = []
    }

    private func clearDisplays() {
        dimmer.restoreAll()
        overlay.removeAll()
        checks.values.forEach { $0.cancel() }
        checks = [:]
        channels = [:]
        probeTimer?.invalidate()
        probeTimer = nil
    }

    func scheduleRebuild(after delay: TimeInterval) {
        guard isRunning else { return }
        rebuildWorkItem?.cancel()
        let item = DispatchWorkItem { MainActor.assumeIsolated { DisplayControlCenter.shared.rebuild() } }
        rebuildWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func rebuild() {
        rebuildGeneration &+= 1
        let generation = rebuildGeneration
        ddcQueue.async {
            let ids = DisplayRegistry.externalDisplayIDs()
            let matches = DisplayRegistry.match(displayIDs: ids)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let center = DisplayControlCenter.shared
                    guard center.isRunning, center.rebuildGeneration == generation else { return }
                    center.install(displayIDs: ids, matches: matches)
                }
            }
        }
    }

    private func install(displayIDs: [CGDirectDisplayID], matches: [CGDirectDisplayID: Arm64DDCTransport]) {
        clearDisplays()
        overlayDisplays = Set(displayIDs.filter(DisplayRegistry.isVirtual))
        channels = matches.mapValues { DDCChannel(transport: $0) }
        let levels = Defaults[.externalDisplayLevels]
        let methods = Defaults[.externalDisplayMethods]
        let queue = ddcQueue

        displays = displayIDs.map { id in
            let uuid = Self.uuid(for: id)
            let channel = channels[id]
            let ignoresBrightness = ignoringDisplays.contains(uuid)
            let method = methods[uuid] ?? .auto
            let brightnessWriter = channel.map { DDCWriteCoalescer(vcp: DDCVCP.brightness, channel: $0, executor: { queue.async(execute: $0) }) }
            let volumeWriter = channel.map { DDCWriteCoalescer(vcp: DDCVCP.volume, channel: $0, executor: { queue.async(execute: $0) }) }

            let display = ExternalDisplay(
                id: id, uuid: uuid, name: Self.name(for: id),
                brightnessWriter: brightnessWriter, volumeWriter: volumeWriter,
                brightness: levels[ExternalDisplay.levelKey(uuid: uuid, kind: .brightness)] ?? 0.5,
                volume: levels[ExternalDisplay.levelKey(uuid: uuid, kind: .volume)] ?? 0.5,
                softwareLevel: levels[ExternalDisplay.levelKey(uuid: uuid, kind: .software)] ?? 1,
                method: method,
                fallback: ignoresBrightness ? .writesIgnored : nil
            )
            brightnessWriter?.onResult = Self.resultHandler(for: display, isBrightness: true)
            volumeWriter?.onResult = Self.resultHandler(for: display, isBrightness: false)
            // Rebuilding cleared all dimming; bring back what the user had set.
            if !display.usesHardwareBrightness { router.setBrightness(display.softwareLevel, on: display) }
            if let channel {
                readInitialLevels(of: display, over: channel)
            }
            return display
        }
        displayAudioNames = Set(CoreAudioOutputs.displayAudioDeviceNames().map(ExternalDisplay.normalizedName))
        print("🔍 [DisplayControl] " + displays.map { "\($0.name) [\($0.ddcAvailable ? "ddc" : "gamma")]" }.joined(separator: ", "))
    }

    /// Runs on the DDC queue; everything it leads to happens on the main actor.
    private static func resultHandler(for display: ExternalDisplay, isBrightness: Bool) -> (Bool) -> Void {
        { [weak display] ok in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let display else { return }
                    DisplayControlCenter.shared.noteWrite(on: display, ok: ok, isBrightness: isBrightness)
                }
            }
        }
    }

    // MARK: - Does the monitor follow?

    private func noteWrite(on display: ExternalDisplay, ok: Bool, isBrightness: Bool) {
        guard isCurrent(display) else { return }
        if display.recordWriteResult(ok) {
            print("⚠️ [DisplayControl] \(display.name): writes fail, dimming in software")
            router.enterSoftware(display, showHUD: true)
            startProbing()
        } else if ok, isBrightness {
            scheduleCheck(of: display)
        }
        objectWillChange.send()
    }

    /// Restarted by every write, so it runs once the keys are let go.
    private func scheduleCheck(of display: ExternalDisplay) {
        checks[display.id]?.cancel()
        guard display.needsCheck, let channel = channels[display.id] else { return }
        let requested = display.requestedBrightness
        let queue = ddcQueue
        let check = DispatchWorkItem { [weak display] in
            queue.async {
                let reading = channel.read(vcp: DDCVCP.brightness)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        // A newer write has its own check on the way.
                        guard let display, display.requestedBrightness == requested else { return }
                        DisplayControlCenter.shared.finishCheck(of: display, reading: reading)
                    }
                }
            }
        }
        checks[display.id] = check
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.checkDelay, execute: check)
    }

    private func finishCheck(of display: ExternalDisplay, reading: DDCReading?) {
        guard isCurrent(display) else { return }
        switch display.recordCheck(reading) {
        case .done:
            break
        case .tryAgain:
            if let requested = display.requestedBrightness { display.submitBrightness(requested) }
        case .fellBack:
            print("⚠️ [DisplayControl] \(display.name): ignores brightness writes, dimming in software")
            ignoringDisplays.insert(display.uuid)
            router.enterSoftware(display, showHUD: true)
        }
        objectWillChange.send()
    }

    /// Asks failed displays now and then whether they are back.
    private func startProbing() {
        guard probeTimer == nil else { return }
        let timer = Timer(timeInterval: Self.probeInterval, repeats: true) { _ in
            MainActor.assumeIsolated { DisplayControlCenter.shared.probeFailedDisplays() }
        }
        timer.tolerance = Self.probeInterval / 10
        RunLoop.main.add(timer, forMode: .common)
        probeTimer = timer
    }

    private func probeFailedDisplays() {
        let failed = displays.filter { $0.fallback == .writesFail }
        guard !failed.isEmpty else {
            probeTimer?.invalidate()
            probeTimer = nil
            return
        }
        for display in failed {
            guard let channel = channels[display.id] else { continue }
            ddcQueue.async { [weak display] in
                guard let reading = channel.read(vcp: DDCVCP.brightness) else { return }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        let center = DisplayControlCenter.shared
                        guard let display, center.isCurrent(display), display.fallback == .writesFail else { return }
                        display.recordRecovery(reading)
                        if display.usesHardwareBrightness { center.router.leaveSoftware(display) }
                        center.objectWillChange.send()
                    }
                }
            }
        }
    }

    /// Results can arrive after the display list was rebuilt.
    private func isCurrent(_ display: ExternalDisplay) -> Bool {
        displays.contains { $0 === display }
    }

    // MARK: - Settings

    func setBrightness(_ level: Double, on display: ExternalDisplay) {
        router.setBrightness(level, on: display)
        objectWillChange.send()
    }

    func setMethod(_ method: BrightnessMethod, on display: ExternalDisplay) {
        let wasHardware = display.usesHardwareBrightness
        display.choose(method)
        ignoringDisplays.remove(display.uuid)
        Defaults[.externalDisplayMethods][display.uuid] = method == .auto ? nil : method
        switch (wasHardware, display.usesHardwareBrightness) {
        case (true, false): router.enterSoftware(display, showHUD: false)
        case (false, true): router.leaveSoftware(display)
        default: break
        }
        objectWillChange.send()
    }

    private func readInitialLevels(of display: ExternalDisplay, over channel: DDCChannel) {
        let name = display.name
        ddcQueue.async { [weak display] in
            let brightness = channel.read(vcp: DDCVCP.brightness)
            let volume = channel.read(vcp: DDCVCP.volume)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    display?.applyInitialReadings(brightness: brightness, volume: volume)
                    DisplayControlCenter.shared.objectWillChange.send()
                    print("🔍 [DisplayControl] \(name) brightness=\(String(describing: brightness)) volume=\(String(describing: volume))")
                }
            }
        }
    }

    // MARK: - Display identity

    private static func uuid(for id: CGDirectDisplayID) -> String {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id) else { return "\(id)" }
        return CFUUIDCreateString(nil, uuid.takeRetainedValue()) as String
    }

    private static func name(for id: CGDirectDisplayID) -> String {
        NSScreen.screens.first { $0.displayID == id }?.localizedName ?? "Display \(id)"
    }

    // MARK: - DisplayControlEnvironment

    /// The screen of the window that has keyboard focus (`NSScreen.main`) —
    /// not the pointer. Falls back to the pointer's screen if there is none.
    func activeDisplay() -> CGDirectDisplayID? {
        activeScreen()?.displayID
    }

    private func activeScreen() -> NSScreen? {
        NSScreen.main ?? NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
    }

    func externalDisplays() -> [ExternalDisplay] { displays }

    func defaultAudioOutput() -> AudioOutputInfo? { CoreAudioOutputs.defaultOutput() }

    func applyDimming(factor: Double, to displayID: CGDirectDisplayID) {
        if !overlayDisplays.contains(displayID), dimmer.setLevel(factor, for: displayID) { return }
        overlayDisplays.insert(displayID)
        overlay.setLevel(factor, for: displayID)
    }

    func persistLevel(_ value: Double, key: String) {
        Defaults[.externalDisplayLevels][key] = value
    }

    func showHUD(_ type: SneakContentType, value: Double) {
        // Only the active screen shows the HUD.
        let screen = activeScreen()
        BrowViewCoordinator.shared.toggleSneakPeek(status: true, type: type, value: CGFloat(value), force: true, screenUUID: screen?.displayUUID)
        objectWillChange.send()
    }

    func adjustBuiltinBrightness(delta: Float) {
        BrightnessManager.shared.setRelative(delta: delta)
    }

    func adjustSystemVolume(up: Bool, fine: Bool) {
        let divisor: Float = fine ? 4 : 1
        if up {
            VolumeManager.shared.increase(stepDivisor: divisor)
        } else {
            VolumeManager.shared.decrease(stepDivisor: divisor)
        }
    }

    func toggleSystemMute() {
        VolumeManager.shared.toggleMuteAction()
    }
}
