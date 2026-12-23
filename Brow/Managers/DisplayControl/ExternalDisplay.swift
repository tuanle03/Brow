//
//  ExternalDisplay.swift
//  Brow
//
//  Per-monitor state for external display control. Mutated on the main
//  actor only; DDC writes go through the writers on the DDC queue.
//

import CoreGraphics
import Defaults

/// How the user wants a display's brightness changed.
enum BrightnessMethod: String, CaseIterable, Defaults.Serializable {
    case auto, ddc, software
}

/// What reading the brightness back says about the write before it.
enum DDCVerdict: Equatable {
    case confirmed, ignored, inconclusive

    /// `before` is the last value read, if any. A monitor may round to its own
    /// steps, so anything within one key step of the request counts as reached.
    static func judge(requested: UInt16, before: UInt16?, after: DDCReading?) -> DDCVerdict {
        // Accepting writes but never answering looks the same as ignoring them.
        guard let after else { return .ignored }
        let tolerance = max(1, Int(after.max) / 16)
        func near(_ a: UInt16, _ b: UInt16) -> Bool { abs(Int(a) - Int(b)) <= tolerance }

        if near(after.current, requested) {
            // Already there before the write: that proves nothing.
            if let before, near(before, requested) { return .inconclusive }
            return .confirmed
        }
        if let before, !near(after.current, before) { return .confirmed }
        return .ignored
    }
}

@MainActor
final class ExternalDisplay: Identifiable {
    enum LevelKind: String {
        case brightness, volume, software
    }

    /// Why automatic control gave up on the monitor's own brightness.
    enum Fallback {
        case writesFail, writesIgnored
    }

    enum CheckOutcome {
        case done, tryAgain, fellBack
    }

    static let failureThreshold = 3
    static let ignoredThreshold = 2

    nonisolated let id: CGDirectDisplayID
    let uuid: String
    let name: String
    let brightnessWriter: LevelWriter?
    let volumeWriter: LevelWriter?

    /// Position on the hardware axis, see `BrightnessScale`.
    var brightness: Double
    var volume: Double
    /// Level when dimming in software only.
    var softwareLevel: Double
    /// Dimming currently applied to the picture, 1 = none.
    var dimFactor = 1.0
    var volumeBeforeMute: Double?
    var brightnessMax: UInt16 = 100
    var volumeMax: UInt16 = 100
    var brightnessTouched = false
    var volumeTouched = false

    private(set) var method: BrightnessMethod
    private(set) var fallback: Fallback?
    /// The monitor has been seen to follow a brightness write.
    private(set) var brightnessConfirmed = false
    /// Hardware brightness last read or, once confirmed, last written.
    private(set) var hardwareBrightness: UInt16?
    /// Written but not checked yet.
    private(set) var requestedBrightness: UInt16?
    /// Sum of the key presses made before the monitor was confirmed; replayed in
    /// software if it turns out to ignore them.
    var unconfirmedDelta = 0.0
    private var consecutiveFailures = 0
    private var ignoredChecks = 0

    init(id: CGDirectDisplayID, uuid: String, name: String,
         brightnessWriter: LevelWriter?, volumeWriter: LevelWriter?,
         brightness: Double, volume: Double, softwareLevel: Double,
         method: BrightnessMethod = .auto, fallback: Fallback? = nil) {
        self.id = id
        self.uuid = uuid
        self.name = name
        self.brightnessWriter = brightnessWriter
        self.volumeWriter = volumeWriter
        self.brightness = brightness
        self.volume = volume
        self.softwareLevel = softwareLevel
        self.method = method
        self.fallback = fallback
    }

    /// The channel itself works. Speakers may use it even when the monitor
    /// ignores brightness.
    var ddcAvailable: Bool { brightnessWriter != nil && fallback != .writesFail }

    var usesHardwareBrightness: Bool {
        switch method {
        case .auto: brightnessWriter != nil && fallback == nil
        case .ddc: brightnessWriter != nil
        case .software: false
        }
    }

    /// What the HUD and the slider show.
    var level: Double { usesHardwareBrightness ? brightness : softwareLevel }

    // MARK: Does the hardware follow?

    var needsCheck: Bool {
        method == .auto && fallback == nil && !brightnessConfirmed && requestedBrightness != nil
    }

    func submitBrightness(_ value: UInt16) {
        requestedBrightness = value
        if brightnessConfirmed || method == .ddc { hardwareBrightness = value }
        brightnessWriter?.submit(value)
    }

    /// Returns whether this result made automatic control give up on hardware.
    @discardableResult
    func recordWriteResult(_ ok: Bool) -> Bool {
        if ok {
            consecutiveFailures = 0
            if fallback == .writesFail { fallback = nil }
            return false
        }
        consecutiveFailures += 1
        guard consecutiveFailures == Self.failureThreshold else { return false }
        let wasHardware = usesHardwareBrightness
        fallback = .writesFail
        return wasHardware && !usesHardwareBrightness
    }

    func recordCheck(_ after: DDCReading?) -> CheckOutcome {
        guard needsCheck, let requested = requestedBrightness else { return .done }
        let verdict = DDCVerdict.judge(requested: requested, before: hardwareBrightness, after: after)
        if let after { hardwareBrightness = after.current }
        switch verdict {
        case .inconclusive:
            return .done
        case .confirmed:
            brightnessConfirmed = true
            unconfirmedDelta = 0
            return .done
        case .ignored:
            ignoredChecks += 1
            guard ignoredChecks >= Self.ignoredThreshold else { return .tryAgain }
            fallback = .writesIgnored
            return .fellBack
        }
    }

    /// The channel answers again after `writesFail`.
    func recordRecovery(_ reading: DDCReading) {
        forgetVerdict()
        brightnessMax = reading.max
        hardwareBrightness = reading.current
    }

    func choose(_ method: BrightnessMethod) {
        self.method = method
        forgetVerdict()
    }

    private func forgetVerdict() {
        fallback = nil
        brightnessConfirmed = false
        requestedBrightness = nil
        unconfirmedDelta = 0
        consecutiveFailures = 0
        ignoredChecks = 0
    }

    /// First DDC read after (re)connecting. Values the user already changed win.
    func applyInitialReadings(brightness b: DDCReading?, volume v: DDCReading?) {
        if let b {
            brightnessMax = b.max
            if hardwareBrightness == nil { hardwareBrightness = b.current }
            if !brightnessTouched { brightness = BrightnessScale.position(hardware: Double(b.current) / Double(b.max)) }
        }
        if let v {
            volumeMax = v.max
            if !volumeTouched { volume = Double(v.current) / Double(v.max) }
        }
    }

    func levelKey(_ kind: LevelKind) -> String {
        Self.levelKey(uuid: uuid, kind: kind)
    }

    static func levelKey(uuid: String, kind: LevelKind) -> String {
        "\(uuid).\(kind.rawValue)"
    }

    /// CoreAudio names HDMI/DP audio after the EDID product name, which is
    /// also `NSScreen.localizedName` — compare case- and whitespace-insensitively.
    static func normalizedName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    func statusLabel(hasSpeakers: Bool) -> String {
        guard usesHardwareBrightness else { return "Software dimming" }
        return hasSpeakers && volumeWriter != nil ? "DDC + speakers" : "DDC"
    }

    /// Why a display the user left on automatic is dimmed in software.
    var fallbackExplanation: String? {
        guard method == .auto, !usesHardwareBrightness else { return nil }
        switch fallback {
        case .writesIgnored: return "This monitor doesn't respond to brightness commands."
        case .writesFail: return "The monitor stopped answering. Brow tries again every few minutes."
        case nil: return "This display offers no brightness control."
        }
    }
}

/// One brightness axis for a DDC monitor: position 1 → hardware max, down to
/// `softwareZone` → hardware minimum (VCP 0x10 = 0, which on many panels is
/// still readable), then gamma dimming takes over down to `softwareFloor`.
enum BrightnessScale {
    static let softwareZone = 0.125
    static let softwareFloor = 0.2

    static func hardware(atPosition p: Double) -> Double {
        max(0, (p - softwareZone) / (1 - softwareZone))
    }

    static func software(atPosition p: Double) -> Double {
        p >= softwareZone ? 1 : softwareFloor + (1 - softwareFloor) * (max(0, p) / softwareZone)
    }

    static func position(hardware h: Double) -> Double {
        softwareZone + h * (1 - softwareZone)
    }

    /// Dimming for a display that has no hardware axis at all.
    static func software(atLevel level: Double) -> Double {
        softwareFloor + (1 - softwareFloor) * min(1, max(0, level))
    }

    static func level(ofSoftware factor: Double) -> Double {
        (factor - softwareFloor) / (1 - softwareFloor)
    }
}
