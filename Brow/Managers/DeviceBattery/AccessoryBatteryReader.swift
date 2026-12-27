//
//  AccessoryBatteryReader.swift
//  Brow
//
//  Levels of the connected accessories, from the same list `pmset -g accps` prints.
//  It needs no permission. `system_profiler` does not know the level of every headset
//  that is in this list.
//

import Foundation
import IOKit.ps
import notify

protocol AccessoryBatteryReading: AnyObject, Sendable {
    /// Calls `onChange` when an accessory comes, goes or reports another level.
    func start(onChange: @escaping @Sendable () -> Void)
    /// Nil when the levels could not be read.
    func read() async -> [DeviceBattery]?
}

final class AccessoryBatteryReader: AccessoryBatteryReading, @unchecked Sendable {
    /// Private. The public call leaves accessories out.
    private typealias CopySources = @convention(c) (Int32) -> Unmanaged<CFTypeRef>?
    private static let accessorySources: Int32 = 4
    private static let copySources = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "IOPSCopyPowerSourcesByType")
        .map { unsafeBitCast($0, to: CopySources.self) }

    private var tokens: [Int32] = []

    func start(onChange: @escaping @Sendable () -> Void) {
        guard tokens.isEmpty else { return }
        for event in ["attach", "source", "timeremaining"] {
            var token: Int32 = 0
            let status = notify_register_dispatch("com.apple.system.accpowersources.\(event)", &token, .main) { _ in onChange() }
            if status == NOTIFY_STATUS_OK { tokens.append(token) }
        }
    }

    func read() async -> [DeviceBattery]? {
        guard let blob = Self.copySources?(Self.accessorySources)?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        return Self.devices(
            from: sources.compactMap { IOPSGetPowerSourceDescription(blob, $0)?.takeUnretainedValue() as? [String: Any] },
            at: Date()
        )
    }

    /// Earbuds are listed once per part. The lower bud counts, the case does not.
    static func devices(from sources: [[String: Any]], at now: Date) -> [DeviceBattery] {
        let parts = sources.compactMap { source -> DeviceBattery? in
            let category = source["Accessory Category"] as? String ?? ""
            guard source["Type"] as? String == "Accessory Source", source["Is Present"] as? Bool != false,
                  source["Part Identifier"] as? String != "Case", !["Audio Battery Case", "Battery Case", "Watch"].contains(category),
                  let name = source["Name"] as? String, let level = source["Current Capacity"] as? Int,
                  let most = source["Max Capacity"] as? Int, most > 0, (0...most).contains(level) else { return nil }
            return DeviceBattery(
                id: name, name: name, kind: kind(name: name, category: category),
                level: level * 100 / most, isCharging: source["Is Charging"] as? Bool ?? false, readAt: now
            )
        }
        return Dictionary(grouping: parts, by: \.name).values.compactMap { $0.min { $0.level < $1.level } }
    }

    private static func kind(name: String, category: String) -> DeviceBattery.Kind {
        if name.localizedCaseInsensitiveContains("airpods") { return .airpods }
        switch category {
        case "Headphone", "Headset", "HearingAid": return .headphones
        case "Mouse": return .mouse
        case "Keyboard": return .keyboard
        case "Trackpad": return .trackpad
        case "Game Controller", "Gamepad", "Controller": return .gamepad
        case "Speaker": return .speaker
        default: return .other
        }
    }
}
