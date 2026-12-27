//
//  DeviceBattery.swift
//  Brow
//
//  The battery of a phone or accessory, and the rules for what is shown.
//

import Defaults
import Foundation

struct DeviceBattery: Equatable, Identifiable {
    enum Kind: Equatable {
        case phone, airpods, headphones, mouse, keyboard, trackpad, gamepad, speaker, other
    }

    static let lowLevel = 20
    static let criticalLevel = 10
    /// After this long the level is shown with its age.
    static let staleAfter: TimeInterval = 10 * 60
    /// A phone that was not heard of for this long may be charging elsewhere.
    static let phoneCountsAsLowFor: TimeInterval = 2 * 3600

    var id: String
    var name: String
    var kind: Kind
    var level: Int
    /// Accessories do not say, so for them this is always false.
    var isCharging = false
    var readAt: Date

    func isLow(at now: Date) -> Bool {
        guard level <= Self.lowLevel, !isCharging else { return false }
        return kind != .phone || now.timeIntervalSince(readAt) <= Self.phoneCountsAsLowFor
    }

    var isCritical: Bool { level <= Self.criticalLevel }

    /// How old the reading is, once that is worth saying.
    func age(at now: Date) -> String? {
        let seconds = now.timeIntervalSince(readAt)
        guard seconds > Self.staleAfter else { return nil }
        return seconds < 3600 ? "\(Int(seconds / 60)) min" : "\(Int(seconds / 3600)) h"
    }
}

extension [DeviceBattery] {
    /// Phones first, then whatever runs out first.
    var ordered: [DeviceBattery] {
        sorted {
            if ($0.kind == .phone) != ($1.kind == .phone) { return $0.kind == .phone }
            return $0.level == $1.level ? $0.name < $1.name : $0.level < $1.level
        }
    }

    func lowest(at now: Date) -> DeviceBattery? {
        ordered.filter { $0.isLow(at: now) }.min { $0.level < $1.level }
    }
}

/// A phone that trusts this Mac. The name and model were read over Wi-Fi or USB,
/// so that Bluetooth never has to try someone else's phone.
struct KnownPhone: Codable, Equatable, Defaults.Serializable {
    /// Not tried any more after this long without a sign of it.
    static let forgottenAfter: TimeInterval = 30 * 24 * 3600

    var id: String
    var name: String
    /// For example "iPhone14,2".
    var model: String
    /// This Mac's Bluetooth identifier for the phone, once it was found.
    var bluetoothID: UUID?
    var seenAt: Date
}

/// The last level of a phone, and whether it is charging. Bluetooth does not tell,
/// so there a level that went up has to do.
struct PhoneState: Equatable {
    private static let riseCountsFor: TimeInterval = 10 * 60

    private(set) var level: Int
    private(set) var isCharging: Bool
    private(set) var readAt: Date
    private var roseAt: Date?

    init(level: Int, charging: Bool?, at now: Date) {
        self.level = level
        isCharging = charging ?? false
        readAt = now
    }

    /// `charging` is nil when the source does not know.
    func next(level: Int, charging: Bool?, at now: Date) -> PhoneState {
        var next = PhoneState(level: level, charging: charging, at: now)
        guard charging == nil else { return next }
        if level >= self.level { next.roseAt = level > self.level ? now : roseAt }
        next.isCharging = next.roseAt.map { now.timeIntervalSince($0) <= Self.riseCountsFor } ?? false
        return next
    }
}
