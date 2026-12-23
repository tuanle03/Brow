//
//  DisplayControlRouter.swift
//  Brow
//
//  Decides where a brightness/volume key goes: built-in display
//  (BrightnessManager), external DDC, gamma fallback, or system audio
//  (VolumeManager). Hardware access lives behind DisplayControlEnvironment.
//

import CoreGraphics

@MainActor
protocol DisplayControlEnvironment: AnyObject {
    func activeDisplay() -> CGDirectDisplayID?
    func externalDisplays() -> [ExternalDisplay]
    func defaultAudioOutput() -> AudioOutputInfo?
    /// Shows the display at `factor` of its normal brightness, 1 = undimmed.
    func applyDimming(factor: Double, to displayID: CGDirectDisplayID)
    func persistLevel(_ value: Double, key: String)
    func showHUD(_ type: SneakContentType, value: Double)
    func adjustBuiltinBrightness(delta: Float)
    func adjustSystemVolume(up: Bool, fine: Bool)
    func toggleSystemMute()
}

@MainActor
final class DisplayControlRouter {
    static let step = 1.0 / 16.0
    static let fineStep = 1.0 / 64.0
    static let unmuteFallbackVolume = 0.25

    private unowned let env: DisplayControlEnvironment

    init(environment: DisplayControlEnvironment) {
        self.env = environment
    }

    /// Whether an NX media key should be taken away from macOS.
    func claimsMediaKey(_ action: DisplayKeyAction) -> Bool {
        switch action {
        case .brightnessDown, .brightnessUp: activeDisplay() != nil
        case .volumeMute, .volumeDown, .volumeUp: speakerDisplay() != nil
        }
    }

    func perform(_ action: DisplayKeyAction, fine: Bool) {
        let step = fine ? Self.fineStep : Self.step
        switch action {
        case .brightnessUp: adjustBrightness(delta: step)
        case .brightnessDown: adjustBrightness(delta: -step)
        case .volumeUp: adjustVolume(delta: step, up: true, fine: fine)
        case .volumeDown: adjustVolume(delta: -step, up: false, fine: fine)
        case .volumeMute: toggleMute()
        }
    }

    // MARK: - Targets

    private func activeDisplay() -> ExternalDisplay? {
        guard let id = env.activeDisplay() else { return nil }
        return env.externalDisplays().first { $0.id == id }
    }

    /// The monitor whose speakers are the current default output, if we can drive them.
    private func speakerDisplay() -> ExternalDisplay? {
        guard let output = env.defaultAudioOutput(), output.isDisplayAudio else { return nil }
        let name = ExternalDisplay.normalizedName(output.name)
        return env.externalDisplays().first {
            $0.ddcAvailable && $0.volumeWriter != nil && ExternalDisplay.normalizedName($0.name) == name
        }
    }

    // MARK: - Brightness

    private func adjustBrightness(delta: Double) {
        guard let display = activeDisplay() else {
            env.adjustBuiltinBrightness(delta: Float(delta))
            return
        }
        setBrightness(display.level + delta, on: display)
        env.showHUD(.brightness, value: display.level)
    }

    /// Moves the display to `level`, by whichever means it currently uses.
    func setBrightness(_ level: Double, on display: ExternalDisplay) {
        let level = clamp(level)
        if display.usesHardwareBrightness {
            if !display.brightnessConfirmed { display.unconfirmedDelta += level - display.brightness }
            display.brightness = level
            display.brightnessTouched = true
            display.submitBrightness(Self.ddcValue(BrightnessScale.hardware(atPosition: level), max: display.brightnessMax))
            dim(display, to: BrightnessScale.software(atPosition: level))
            env.persistLevel(level, key: display.levelKey(.brightness))
        } else {
            display.softwareLevel = level
            dim(display, to: BrightnessScale.software(atLevel: level))
            env.persistLevel(level, key: display.levelKey(.software))
        }
    }

    /// Call after the display stopped using its hardware brightness. That stays
    /// where it is, so dimming starts from what is on screen now, minus what the
    /// user already asked for without effect.
    func enterSoftware(_ display: ExternalDisplay, showHUD: Bool) {
        let pending = display.unconfirmedDelta
        display.unconfirmedDelta = 0
        setBrightness(min(1 + pending, BrightnessScale.level(ofSoftware: display.dimFactor)), on: display)
        if showHUD { env.showHUD(.brightness, value: display.level) }
    }

    /// Call after the display went back to its hardware brightness, to keep the
    /// picture as bright as it was.
    func leaveSoftware(_ display: ExternalDisplay) {
        let factor = display.dimFactor
        if let current = display.hardwareBrightness {
            let hardware = Double(current) / Double(display.brightnessMax)
            display.brightness = BrightnessScale.position(hardware: hardware)
            // Nothing dimmed, nothing to hand over.
            if factor < 1 { setBrightness(BrightnessScale.position(hardware: hardware * factor), on: display) }
        }
        dim(display, to: BrightnessScale.software(atPosition: display.brightness))
        display.softwareLevel = 1
        display.unconfirmedDelta = 0
    }

    private func dim(_ display: ExternalDisplay, to factor: Double) {
        // Leave the gamma table alone while undimmed: other apps use it too.
        guard factor < 1 || display.dimFactor < 1 else { return }
        display.dimFactor = factor
        env.applyDimming(factor: factor, to: display.id)
    }

    // MARK: - Volume

    private func adjustVolume(delta: Double, up: Bool, fine: Bool) {
        guard let display = speakerDisplay(), let writer = display.volumeWriter else {
            env.adjustSystemVolume(up: up, fine: fine)
            return
        }
        if let restored = display.volumeBeforeMute {
            display.volume = restored
            display.volumeBeforeMute = nil
        }
        setVolume(clamp(display.volume + delta), on: display, writer: writer)
    }

    private func toggleMute() {
        guard let display = speakerDisplay(), let writer = display.volumeWriter else {
            env.toggleSystemMute()
            return
        }
        if let restored = display.volumeBeforeMute {
            display.volumeBeforeMute = nil
            setVolume(restored, on: display, writer: writer)
        } else {
            // VCP 0x8D mute is rarely implemented — remember the level and write 0.
            display.volumeBeforeMute = display.volume > 0 ? display.volume : Self.unmuteFallbackVolume
            display.volume = 0
            display.volumeTouched = true
            writer.submit(0)
            env.showHUD(.volume, value: 0)
        }
    }

    private func setVolume(_ value: Double, on display: ExternalDisplay, writer: LevelWriter) {
        display.volume = value
        display.volumeTouched = true
        writer.submit(Self.ddcValue(value, max: display.volumeMax))
        env.persistLevel(value, key: display.levelKey(.volume))
        env.showHUD(.volume, value: value)
    }

    // MARK: - Helpers

    static func ddcValue(_ level: Double, max: UInt16) -> UInt16 {
        UInt16((level * Double(max)).rounded())
    }

    private func clamp(_ value: Double) -> Double {
        min(1, max(0, value))
    }
}
