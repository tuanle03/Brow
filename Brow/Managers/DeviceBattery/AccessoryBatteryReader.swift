//
//  AccessoryBatteryReader.swift
//  Brow
//
//  Levels of the connected Bluetooth accessories, as macOS itself knows them.
//  `system_profiler` needs no permission and takes about 0.1 s.
//

import Foundation

protocol AccessoryBatteryReading: Sendable {
    /// Nil when the levels could not be read.
    func read() async -> [DeviceBattery]?
}

struct AccessoryBatteryReader: AccessoryBatteryReading {
    func read() async -> [DeviceBattery]? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: Self.run().flatMap { Self.parse($0, at: Date()) })
            }
        }
    }

    private static func run() -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPBluetoothDataType", "-json", "-timeout", "10"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = try? output.fileHandleForReading.readToEnd()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }

    static func parse(_ data: Data, at now: Date) -> [DeviceBattery]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sections = root["SPBluetoothDataType"] as? [[String: Any]] else { return nil }
        return sections
            .flatMap { $0["device_connected"] as? [[String: [String: Any]]] ?? [] }
            .flatMap { $0 }
            .compactMap { name, details in
                func level(_ part: String) -> Int? {
                    guard let text = details["device_batteryLevel\(part)"] as? String,
                          let level = Int(text.filter(\.isNumber)), (0...100).contains(level) else { return nil }
                    return level
                }
                guard let level = level("Main") ?? [level("Left"), level("Right")].compactMap({ $0 }).min() else { return nil }
                return DeviceBattery(
                    id: details["device_address"] as? String ?? name,
                    name: name,
                    kind: kind(name: name, type: details["device_minorType"] as? String ?? ""),
                    level: level,
                    readAt: now
                )
            }
    }

    private static func kind(name: String, type: String) -> DeviceBattery.Kind {
        if name.localizedCaseInsensitiveContains("airpods") { return .airpods }
        switch type.lowercased() {
        case "headphones", "headset": return .headphones
        case "mouse": return .mouse
        case "keyboard": return .keyboard
        case "trackpad": return .trackpad
        case "gamepad", "joystick": return .gamepad
        case "speaker", "loudspeaker": return .speaker
        default: return .other
        }
    }
}
