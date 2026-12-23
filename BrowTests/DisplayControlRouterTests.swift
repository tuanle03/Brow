import XCTest
@testable import Brow

private final class FakeWriter: LevelWriter {
    private(set) var values: [UInt16] = []
    func submit(_ value: UInt16) { values.append(value) }
}

@MainActor
private final class FakeEnvironment: DisplayControlEnvironment {
    var activeID: CGDirectDisplayID?
    var displays: [ExternalDisplay] = []
    var output: AudioOutputInfo?
    private(set) var gamma: [(level: Double, id: CGDirectDisplayID)] = []  // level = visible fraction
    private(set) var persisted: [String: Double] = [:]
    private(set) var huds: [(type: SneakContentType, value: Double)] = []
    private(set) var builtinDeltas: [Float] = []
    private(set) var systemVolume: [(up: Bool, fine: Bool)] = []
    private(set) var systemMuteToggles = 0

    func activeDisplay() -> CGDirectDisplayID? { activeID }
    func externalDisplays() -> [ExternalDisplay] { displays }
    func defaultAudioOutput() -> AudioOutputInfo? { output }
    func applyDimming(factor: Double, to displayID: CGDirectDisplayID) { gamma.append((factor, displayID)) }
    func persistLevel(_ value: Double, key: String) { persisted[key] = value }
    func showHUD(_ type: SneakContentType, value: Double) { huds.append((type, value)) }
    func adjustBuiltinBrightness(delta: Float) { builtinDeltas.append(delta) }
    func adjustSystemVolume(up: Bool, fine: Bool) { systemVolume.append((up, fine)) }
    func toggleSystemMute() { systemMuteToggles += 1 }
}

@MainActor
final class DisplayControlRouterTests: XCTestCase {
    private var env: FakeEnvironment!
    private var router: DisplayControlRouter!
    private var display: ExternalDisplay!
    private var brightnessWriter: FakeWriter!
    private var volumeWriter: FakeWriter!

    override func setUp() async throws {
        env = FakeEnvironment()
        router = DisplayControlRouter(environment: env)
        brightnessWriter = FakeWriter()
        volumeWriter = FakeWriter()
        display = ExternalDisplay(id: 2, uuid: "UUID-2", name: "DELL S2421H",
                                  brightnessWriter: brightnessWriter, volumeWriter: volumeWriter,
                                  brightness: 0.5, volume: 0.4, softwareLevel: 1)
        env.displays = [display]
        env.activeID = 2
        env.output = AudioOutputInfo(name: "DELL S2421H", isDisplayAudio: true)
    }

    // MARK: Brightness

    func testBrightnessUpWritesDDCAndShowsHUD() {
        router.perform(.brightnessUp, fine: false)
        XCTAssertEqual(display.brightness, 0.5625, accuracy: 1e-9)
        XCTAssertEqual(brightnessWriter.values, [50]) // position 0.5625 → hardware (0.5625-0.125)/0.875 = 0.5
        XCTAssertEqual(env.huds.last?.type, .brightness)
        XCTAssertEqual(env.huds.last?.value ?? -1, 0.5625, accuracy: 1e-9)
        XCTAssertEqual(env.persisted["UUID-2.brightness"] ?? -1, 0.5625, accuracy: 1e-9)
    }

    func testFineStep() {
        router.perform(.brightnessUp, fine: true)
        XCTAssertEqual(brightnessWriter.values, [45]) // position 0.515625 → hardware 0.446
    }

    func testBrightnessClampsAtBounds() {
        display.brightness = 1
        router.perform(.brightnessUp, fine: false)
        XCTAssertEqual(brightnessWriter.values, [100])
        display.brightness = 0.03
        router.perform(.brightnessDown, fine: false)
        XCTAssertEqual(brightnessWriter.values.last, 0)
        XCTAssertEqual(display.brightness, 0)
    }

    // MARK: Brightness below the monitor's hardware minimum (hardware + software dimming)

    func testBrightnessScaleMapping() {
        XCTAssertEqual(BrightnessScale.hardware(atPosition: 0.125), 0, accuracy: 1e-9)
        XCTAssertEqual(BrightnessScale.hardware(atPosition: 1), 1, accuracy: 1e-9)
        XCTAssertEqual(BrightnessScale.hardware(atPosition: 0), 0, accuracy: 1e-9)
        XCTAssertEqual(BrightnessScale.software(atPosition: 0.125), 1, accuracy: 1e-9)
        XCTAssertEqual(BrightnessScale.software(atPosition: 0.0625), 0.6, accuracy: 1e-9)
        XCTAssertEqual(BrightnessScale.software(atPosition: 0), BrightnessScale.softwareFloor, accuracy: 1e-9)
        XCTAssertEqual(BrightnessScale.position(hardware: 0.5), 0.5625, accuracy: 1e-9)
    }

    func testBrightnessBelowHardwareZeroUsesGamma() {
        display.brightness = 0.125 // hardware already at 0
        router.perform(.brightnessDown, fine: false)
        XCTAssertEqual(display.brightness, 0.0625, accuracy: 1e-9)
        XCTAssertEqual(brightnessWriter.values.last, 0)
        XCTAssertEqual(env.gamma.last?.id, 2)
        XCTAssertEqual(env.gamma.last?.level ?? -1, 0.6, accuracy: 1e-9)
        XCTAssertEqual(env.huds.last?.value ?? -1, 0.0625, accuracy: 1e-9)
    }

    func testBrightnessZeroReachesSoftwareFloor() {
        display.brightness = 0.0625
        router.perform(.brightnessDown, fine: false)
        XCTAssertEqual(display.brightness, 0, accuracy: 1e-9)
        XCTAssertEqual(env.gamma.last?.level ?? -1, BrightnessScale.softwareFloor, accuracy: 1e-9)
    }

    func testBrightnessUpLeavingSoftwareZoneRestoresGamma() {
        display.brightness = 0.0625
        display.dimFactor = 0.6 // applied when we entered the zone
        router.perform(.brightnessUp, fine: false)
        XCTAssertEqual(display.brightness, 0.125, accuracy: 1e-9)
        XCTAssertEqual(env.gamma.last?.level ?? -1, 1, accuracy: 1e-9)
    }

    func testNormalBrightnessDoesNotTouchGamma() {
        router.perform(.brightnessUp, fine: false)
        XCTAssertTrue(env.gamma.isEmpty)
    }

    func testCursorOnBuiltinUsesBrightnessManagerPath() {
        env.activeID = 1
        router.perform(.brightnessDown, fine: false)
        XCTAssertEqual(env.builtinDeltas, [-0.0625])
        XCTAssertTrue(brightnessWriter.values.isEmpty)
    }

    func testNoCursorDisplayUsesBuiltinPath() {
        env.activeID = nil
        router.perform(.brightnessUp, fine: false)
        XCTAssertEqual(env.builtinDeltas, [0.0625])
    }

    func testThreeFailuresSwitchToGamma() {
        for _ in 0..<ExternalDisplay.failureThreshold { display.recordWriteResult(false) }
        XCTAssertFalse(display.ddcAvailable)

        router.perform(.brightnessDown, fine: false)
        XCTAssertEqual(env.gamma.last?.id, 2)
        XCTAssertEqual(env.gamma.last?.level ?? -1, 0.95, accuracy: 1e-9)
        XCTAssertEqual(env.persisted["UUID-2.software"] ?? -1, 0.9375, accuracy: 1e-9)
        XCTAssertEqual(env.huds.last?.type, .brightness)
        XCTAssertTrue(brightnessWriter.values.isEmpty)
    }

    func testSuccessResetsFailureCount() {
        display.recordWriteResult(false)
        display.recordWriteResult(false)
        display.recordWriteResult(true)
        display.recordWriteResult(false)
        XCTAssertTrue(display.ddcAvailable)
    }

    func testDisplayWithoutDDCUsesGammaImmediately() {
        let noDDC = ExternalDisplay(id: 3, uuid: "UUID-3", name: "TV", brightnessWriter: nil, volumeWriter: nil,
                                    brightness: 0.5, volume: 0.5, softwareLevel: 1)
        env.displays = [noDDC]
        env.activeID = 3
        router.perform(.brightnessDown, fine: false)
        XCTAssertEqual(env.gamma.last?.id, 3)
    }

    // MARK: Is the monitor following?

    private func reading(_ current: UInt16, max: UInt16 = 100) -> DDCReading { DDCReading(current: current, max: max) }

    func testVerdicts() {
        XCTAssertEqual(DDCVerdict.judge(requested: 40, before: 50, after: reading(40)), .confirmed)
        XCTAssertEqual(DDCVerdict.judge(requested: 40, before: 50, after: reading(50)), .ignored)
        XCTAssertEqual(DDCVerdict.judge(requested: 40, before: nil, after: reading(40)), .confirmed)
        XCTAssertEqual(DDCVerdict.judge(requested: 0, before: 50, after: reading(20)), .confirmed, "still on its way")
    }

    func testSilentMonitorCountsAsIgnoring() {
        XCTAssertEqual(DDCVerdict.judge(requested: 40, before: 50, after: nil), .ignored)
        XCTAssertEqual(DDCVerdict.judge(requested: 40, before: nil, after: nil), .ignored)
    }

    func testAStepTooSmallToTellIsInconclusive() {
        XCTAssertEqual(DDCVerdict.judge(requested: 53, before: 50, after: reading(50)), .inconclusive)
    }

    func testRoundedValueCounts() {
        XCTAssertEqual(DDCVerdict.judge(requested: 44, before: 60, after: reading(40)), .confirmed)
    }

    /// Reads 50, whatever is written.
    private func makeStuck() {
        display.applyInitialReadings(brightness: reading(50), volume: nil)
    }

    func testIgnoringMonitorIsWrittenTwiceThenDimmedInSoftware() {
        makeStuck()
        router.perform(.brightnessDown, fine: false)
        XCTAssertTrue(display.needsCheck)
        router.perform(.brightnessDown, fine: false)
        XCTAssertEqual(display.recordCheck(reading(50)), .tryAgain)
        XCTAssertEqual(display.recordCheck(reading(50)), .fellBack)
        XCTAssertFalse(display.usesHardwareBrightness)

        router.enterSoftware(display, showHUD: true)
        XCTAssertEqual(display.softwareLevel, 0.875, accuracy: 1e-9, "both presses count")
        XCTAssertEqual(env.gamma.last?.level ?? -1, 0.9, accuracy: 1e-9)
        XCTAssertEqual(env.huds.last?.value ?? -1, 0.875, accuracy: 1e-9)
        XCTAssertNotNil(display.fallbackExplanation)
    }

    func testFallingBackAfterBrightnessUpStaysAtFull() {
        makeStuck()
        router.perform(.brightnessUp, fine: false)
        router.perform(.brightnessUp, fine: false)
        _ = display.recordCheck(reading(50))
        _ = display.recordCheck(reading(50))
        router.enterSoftware(display, showHUD: true)
        XCTAssertEqual(display.softwareLevel, 1)
        XCTAssertTrue(env.gamma.isEmpty, "nothing to dim")
    }

    func testConfirmedMonitorIsNotCheckedAgain() {
        makeStuck()
        router.perform(.brightnessDown, fine: false)
        XCTAssertEqual(display.recordCheck(reading(44)), .done)
        router.perform(.brightnessDown, fine: false)
        XCTAssertEqual(display.recordCheck(reading(36)), .done)
        XCTAssertTrue(display.brightnessConfirmed)
        router.perform(.brightnessDown, fine: false)
        XCTAssertFalse(display.needsCheck)
    }

    func testVolumeStillUsesDDCWhenOnlyBrightnessIsIgnored() {
        makeStuck()
        router.perform(.brightnessDown, fine: false)
        _ = display.recordCheck(nil)
        _ = display.recordCheck(nil)
        router.perform(.volumeUp, fine: false)
        XCTAssertEqual(volumeWriter.values, [46])
        XCTAssertTrue(env.systemVolume.isEmpty)
    }

    func testForcedDDCNeverFallsBack() {
        display.choose(.ddc)
        router.perform(.brightnessDown, fine: false)
        XCTAssertFalse(display.needsCheck)
        for _ in 0..<5 { XCTAssertFalse(display.recordWriteResult(false)) }
        XCTAssertTrue(display.usesHardwareBrightness)
    }

    func testChoosingSoftwareKeepsThePictureAndTheMonitorAlone() {
        makeStuck()
        display.choose(.software)
        router.enterSoftware(display, showHUD: false)
        XCTAssertEqual(display.level, 1)
        XCTAssertTrue(brightnessWriter.values.isEmpty)
        XCTAssertTrue(env.gamma.isEmpty)
        router.perform(.brightnessDown, fine: false)
        XCTAssertEqual(env.gamma.last?.level ?? -1, 0.95, accuracy: 1e-9)
        XCTAssertNil(display.fallbackExplanation, "the user chose this")
    }

    func testReturningToHardwareKeepsTheVisibleBrightness() {
        makeStuck()
        display.choose(.software)
        router.setBrightness(0.375, on: display) // shows half
        display.choose(.auto)
        router.leaveSoftware(display)
        XCTAssertEqual(brightnessWriter.values, [25], "half of the monitor's 50")
        XCTAssertEqual(env.gamma.last?.level, 1)
        XCTAssertEqual(display.level, 0.34375, accuracy: 1e-9)
    }

    func testReturningToHardwareUndimmedWritesNothing() {
        for _ in 0..<ExternalDisplay.failureThreshold { display.recordWriteResult(false) }
        router.enterSoftware(display, showHUD: false)
        display.recordRecovery(reading(80))
        router.leaveSoftware(display)
        XCTAssertTrue(display.usesHardwareBrightness)
        XCTAssertTrue(brightnessWriter.values.isEmpty)
        XCTAssertEqual(display.level, BrightnessScale.position(hardware: 0.8), accuracy: 1e-9)
    }

    func testEverySoftwareStepIsVisible() {
        display.choose(.software)
        let shown = stride(from: 1.0, through: 0, by: -DisplayControlRouter.step).map(BrightnessScale.software(atLevel:))
        XCTAssertEqual(shown.first, 1)
        XCTAssertEqual(shown.last ?? -1, 0.2, accuracy: 1e-9)
        XCTAssertEqual(Set(shown).count, 17)
    }

    // MARK: Volume

    func testVolumeUpOnMonitorAudioWritesDDC() {
        env.output = AudioOutputInfo(name: " dell s2421h ", isDisplayAudio: true)
        router.perform(.volumeUp, fine: false)
        XCTAssertEqual(volumeWriter.values, [46]) // 0.4625
        XCTAssertEqual(env.huds.last?.type, .volume)
        XCTAssertTrue(env.systemVolume.isEmpty)
    }

    func testVolumeOnBluetoothUsesSystemVolume() {
        env.output = AudioOutputInfo(name: "ULT WEAR", isDisplayAudio: false)
        router.perform(.volumeDown, fine: true)
        XCTAssertEqual(env.systemVolume.count, 1)
        XCTAssertEqual(env.systemVolume.first?.up, false)
        XCTAssertEqual(env.systemVolume.first?.fine, true)
        XCTAssertTrue(volumeWriter.values.isEmpty)
    }

    func testVolumeOnUnmatchedHDMIUsesSystemVolume() {
        env.output = AudioOutputInfo(name: "LG TV", isDisplayAudio: true)
        router.perform(.volumeUp, fine: false)
        XCTAssertEqual(env.systemVolume.count, 1)
    }

    func testVolumeWhenMonitorHasNoDDCUsesSystemVolume() {
        for _ in 0..<ExternalDisplay.failureThreshold { display.recordWriteResult(false) }
        router.perform(.volumeUp, fine: false)
        XCTAssertEqual(env.systemVolume.count, 1)
    }

    func testMuteAndUnmuteMonitor() {
        router.perform(.volumeMute, fine: false)
        XCTAssertEqual(volumeWriter.values, [0])
        XCTAssertEqual(env.huds.last?.value, 0)

        router.perform(.volumeMute, fine: false)
        XCTAssertEqual(volumeWriter.values, [0, 40])
        XCTAssertEqual(env.huds.last?.value ?? -1, 0.4, accuracy: 1e-9)
    }

    func testMuteAtZeroUnmutesToFallback() {
        display.volume = 0
        router.perform(.volumeMute, fine: false)
        router.perform(.volumeMute, fine: false)
        XCTAssertEqual(volumeWriter.values.last, 25)
    }

    func testVolumeUpWhileMutedRestoresThenSteps() {
        router.perform(.volumeMute, fine: false)
        router.perform(.volumeUp, fine: false)
        XCTAssertEqual(volumeWriter.values, [0, 46])
        XCTAssertNil(display.volumeBeforeMute)
    }

    func testMuteOnNonMonitorOutputTogglesSystemMute() {
        env.output = nil
        router.perform(.volumeMute, fine: false)
        XCTAssertEqual(env.systemMuteToggles, 1)
    }

    // MARK: Media-key claims

    func testClaimsMediaKeys() {
        XCTAssertTrue(router.claimsMediaKey(.brightnessUp))
        XCTAssertTrue(router.claimsMediaKey(.volumeUp))

        env.activeID = 1
        env.output = AudioOutputInfo(name: "MacBook Pro Speakers", isDisplayAudio: false)
        XCTAssertFalse(router.claimsMediaKey(.brightnessUp))
        XCTAssertFalse(router.claimsMediaKey(.volumeMute))
    }

    // MARK: ExternalDisplay

    func testInitialReadingsRespectUserChanges() {
        router.perform(.brightnessUp, fine: false)
        display.applyInitialReadings(brightness: DDCReading(current: 20, max: 200), volume: DDCReading(current: 30, max: 100))
        XCTAssertEqual(display.brightness, 0.5625, accuracy: 1e-9, "user already pressed a key — keep their value")
        XCTAssertEqual(display.brightnessMax, 200)
        XCTAssertEqual(display.volume, 0.3, accuracy: 1e-9)
    }

    func testInitialBrightnessReadingMapsIntoScale() {
        display.applyInitialReadings(brightness: DDCReading(current: 50, max: 100), volume: nil)
        XCTAssertEqual(display.brightness, 0.5625, accuracy: 1e-9)
    }

    func testStatusLabel() {
        XCTAssertEqual(display.statusLabel(hasSpeakers: true), "DDC + speakers")
        XCTAssertEqual(display.statusLabel(hasSpeakers: false), "DDC")
        for _ in 0..<ExternalDisplay.failureThreshold { display.recordWriteResult(false) }
        XCTAssertEqual(display.statusLabel(hasSpeakers: true), "Software dimming")
    }
}
