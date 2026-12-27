//
//  DeviceBatteryViews.swift
//  Brow
//
//  Battery levels of phones and accessories: a row at the bottom of the opened
//  panel, and a badge for a low device in the closed island.
//

import SwiftUI

extension DeviceBattery {
    var symbol: String {
        switch kind {
        case .phone: "iphone"
        case .airpods: "airpods"
        case .headphones: "headphones"
        case .mouse: "computermouse.fill"
        case .keyboard: "keyboard.fill"
        case .trackpad: "rectangle.and.hand.point.up.left.fill"
        case .gamepad: "gamecontroller.fill"
        case .speaker: "hifispeaker.fill"
        case .other: "dot.radiowaves.right"
        }
    }

    fileprivate var lowTint: Color { isCritical ? .red : IslandStatus.waiting }
}

struct DeviceBatteryRow: View {
    static let height: CGFloat = 20
    /// With more devices there is no room for names worth reading.
    private static let mostWithNames = 4
    private static let most = 8

    var devices: [DeviceBattery]
    var now: Date

    var body: some View {
        HStack(spacing: 18) {
            ForEach(devices.prefix(Self.most)) {
                DeviceBatteryLabel(device: $0, now: now, showsName: devices.count <= Self.mostWithNames)
            }
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(V6Palette.paper)
        .lineLimit(1)
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
    }
}

private struct DeviceBatteryLabel: View {
    var device: DeviceBattery
    var now: Date
    var showsName: Bool

    var body: some View {
        let age = device.age(at: now)
        HStack(spacing: 5) {
            Image(systemName: device.symbol)
            if showsName {
                Text(device.name)
                    .truncationMode(.tail)
                    .foregroundStyle(V6Palette.paper.opacity(0.65))
            }
            Text("\(device.level)%")
                .monospacedDigit()
                .fontWeight(.semibold)
                .foregroundStyle(device.isLow(at: now) ? device.lowTint : V6Palette.paper)
                .fixedSize()
            if device.isCharging {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(IslandStatus.completed)
            }
            if let age {
                Text("· \(age)").fixedSize()
            }
        }
        .opacity(age == nil ? 1 : 0.55)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(device.name), \(device.level) percent" + (device.isCharging ? ", charging" : "") + (age.map { ", \($0) ago" } ?? "")
        )
    }
}

struct LowDeviceBadge: View {
    /// Room for the widest symbol and "20%". Around a cutout both lanes need it.
    static let width: CGFloat = 46

    var device: DeviceBattery

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: device.symbol)
            Text("\(device.level)%").monospacedDigit()
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(device.lowTint)
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(device.name) battery low, \(device.level) percent")
    }
}
