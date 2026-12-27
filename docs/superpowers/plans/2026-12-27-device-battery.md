# Device Battery Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** The battery of the iPhone and of Bluetooth accessories in the opened notch, and a low device always in the closed one.

**Architecture:** Three readers (MobileDevice, CoreBluetooth, IOKit's accessory list) feed `DeviceBatteryCenter`, which keeps the last levels and decides what is low. `ContentView` draws a row under the open panel's content and hands the low device to the closed pills.

**Tech Stack:** Swift 5, SwiftUI, CoreBluetooth, Defaults, XCTest. No new dependency.

**Spec:** `docs/superpowers/specs/2026-12-27-device-battery-design.md`

## Global Constraints

- macOS 14+. Nothing is added to the header with the tabs.
- Low: 20 % or less, red from 10 %. Stale: older than 10 minutes. An iPhone reading older than 2 hours is never low.
- Brow never pairs with a phone and connects only to one whose name and model it learned over Wi-Fi or USB.
- Tests run under their own bundle ID, never the installed app's.

## Review Focus

- A phone unplugged at 18 % must become low although its last Wi-Fi state was charging: `testUnpluggedPhoneOnBluetoothIsNotCharging`.
- A phone left at home must leave the closed notch: `testOldPhoneReadingIsNotLow`.
- A phone that vanishes in the middle of a read must not block later reads: `testReadThatHangsIsGivenUp`.
- An accessory that disconnects must leave, but a failed read must not empty the list: `testFailedReadKeepsAccessories`, `testDisconnectedAccessoryLeaves`.
- Turning a setting off must clear the devices at once, also when a read is still running: `testReadThatEndsAfterSwitchingOffIsDropped`.

---

### Task 1: Rules

**Files:** Create `Brow/Managers/DeviceBattery/DeviceBattery.swift`, `tools/xcodeproj/add_device_battery_files.rb`; test `BrowTests/DeviceBatteryTests.swift`

**Produces:** `DeviceBattery { id, name, kind, level: Int, isCharging, readAt }` with `isLow(at:)`, `isStale(at:)`, `age(at:)`, `static ordered(_:)`, `static lowest(of:at:)`; `KnownPhone { id, name, model, bluetoothID: UUID?, seenAt }`; `PhoneState.next(level:charging:at:)`

- [x] Order: phones first, then lowest level. Age: "25 min", "3 h".
- [x] A reading without a charging state counts as charging only if the level rose between two such readings in the last 10 minutes.

### Task 2: Readers

**Files:** Create `AccessoryBatteryReader.swift`, `MobileDeviceReader.swift`, `PhoneBluetoothReader.swift` in `Brow/Managers/DeviceBattery/`; test `BrowTests/DeviceBatteryTests.swift`

**Produces:** `AccessoryBatteryReader.devices(from: [[String: Any]], at: Date) -> [DeviceBattery]`; protocols `AccessoryBatteryReading`, `PhoneWiredReading`, `PhoneBluetoothReading`

- [x] Left and right give the lower one; the case is ignored; no level, no entry.
- [x] Read the real iPhone with the real Bluetooth reader.
- [x] The same over USB and Wi-Fi with `MobileDeviceReader`, as one phone.

### Task 3: Center and settings

**Files:** Create `DeviceBatteryCenter.swift`; modify `Constants.swift`, `BrowApp.swift`, `SettingsView.swift`, `project.pbxproj` (`NSBluetoothAlwaysUsageDescription`); test `BrowTests/DeviceBatteryCenterTests.swift`

**Produces:** `DeviceBatteryCenter.shared` with `devices`, `low`, `now`, `start()`, `panelOpened()`; keys `showPhoneBattery`, `showAccessoryBatteries`, `keepLowDevicesInNotch`

- [x] Accessories every minute, phones every 5 minutes, all after wake and when the panel opens with a reading older than a minute.
- [x] A phone read over Wi-Fi or USB is not read over Bluetooth in the same round, except once to learn its identifier.

### Task 4: Views

**Files:** Create `Brow/components/Notch/DeviceBatteryViews.swift`; modify `ContentView.swift`, `V8ClosedPill.swift`, `CapsulePill.swift`; test `OpenIslandSizingTests.swift`

**Produces:** `DeviceBatteryRow(devices:now:)` with `static height`; `LowDeviceBadge(device:)` with `static width`; `low:` on both closed pills

- [x] Render every state to an image, both styles, and look at them.

### Task 5: Prove it

- [x] All tests pass with empty settings.
- [x] CoreBluetooth and MobileDevice work with the hardened runtime and Brow's entitlements.
- [ ] The installed app gets the Bluetooth permission (needs the user).
- [x] A real headset (Sony ULT WEAR).
- [x] A real Bluetooth mouse (Logitech M720).
- [ ] A real Bluetooth keyboard and AirPods.
- [x] CPU at rest.
