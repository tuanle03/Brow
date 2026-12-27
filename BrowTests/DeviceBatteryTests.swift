import XCTest
@testable import Brow

final class DeviceBatteryTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000_000)
    private func ago(minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }

    private func device(
        _ level: Int, _ name: String = "d", _ kind: DeviceBattery.Kind = .mouse, charging: Bool = false, minutesOld: Double = 0
    ) -> DeviceBattery {
        DeviceBattery(id: name, name: name, kind: kind, level: level, isCharging: charging, readAt: ago(minutes: minutesOld))
    }

    // MARK: - Low

    func testLowFromTwentyPercentUnlessCharging() {
        XCTAssertFalse(device(21).isLow(at: now))
        XCTAssertTrue(device(20).isLow(at: now))
        XCTAssertFalse(device(5, charging: true).isLow(at: now))
        XCTAssertFalse(device(11).isCritical)
        XCTAssertTrue(device(10).isCritical)
    }

    func testOldPhoneReadingIsNotLow() {
        XCTAssertTrue(device(15, "p", .phone, minutesOld: 119).isLow(at: now))
        XCTAssertFalse(device(15, "p", .phone, minutesOld: 121).isLow(at: now))
    }

    func testLowestIsTheOneThatRunsOutFirst() {
        let all = [device(18, "phone", .phone), device(9, "mouse", .mouse), device(60, "keys", .keyboard)]
        XCTAssertEqual(all.lowest(at: now)?.name, "mouse")
        XCTAssertNil([device(60)].lowest(at: now))
    }

    func testPhonesComeFirstThenTheLowestLevel() {
        let all = [device(80, "b", .mouse), device(30, "a", .headphones), device(90, "p", .phone)]
        XCTAssertEqual(all.ordered.map(\.name), ["p", "a", "b"])
    }

    func testAge() {
        XCTAssertNil(device(50, "p", .phone, minutesOld: 10).age(at: now))
        XCTAssertEqual(device(50, "p", .phone, minutesOld: 25).age(at: now), "25 min")
        XCTAssertEqual(device(50, "p", .phone, minutesOld: 200).age(at: now), "3 h")
    }

    // MARK: - Charging

    func testUnpluggedPhoneOnBluetoothIsNotCharging() {
        let charging = PhoneState(level: 18, charging: true, at: ago(minutes: 5))
        XCTAssertTrue(charging.isCharging)
        XCTAssertFalse(charging.next(level: 18, charging: nil, at: now).isCharging)
        XCTAssertFalse(charging.next(level: 17, charging: nil, at: now).isCharging)
    }

    func testRisingLevelOnBluetoothIsCharging() {
        let first = PhoneState(level: 30, charging: nil, at: ago(minutes: 20))
        XCTAssertFalse(first.isCharging)
        let rose = first.next(level: 32, charging: nil, at: ago(minutes: 15))
        XCTAssertTrue(rose.isCharging)
        // Read again a minute later: too soon for another percent.
        let same = rose.next(level: 32, charging: nil, at: ago(minutes: 14))
        XCTAssertTrue(same.isCharging)
        XCTAssertFalse(same.next(level: 32, charging: nil, at: now).isCharging)
        XCTAssertFalse(rose.next(level: 31, charging: nil, at: ago(minutes: 14)).isCharging)
    }

    func testStateFromWiFiWins() {
        let rose = PhoneState(level: 30, charging: nil, at: ago(minutes: 6)).next(level: 32, charging: nil, at: ago(minutes: 5))
        let unplugged = rose.next(level: 32, charging: false, at: ago(minutes: 1))
        XCTAssertFalse(unplugged.isCharging)
        XCTAssertFalse(unplugged.next(level: 32, charging: nil, at: now).isCharging)
    }

    // MARK: - Accessories

    private func source(_ name: String, _ category: String, _ level: Int, part: String = "Single", charging: Bool = false) -> [String: Any] {
        ["Type": "Accessory Source", "Name": name, "Accessory Category": category, "Part Identifier": part, "Is Present": true,
         "Current Capacity": level, "Max Capacity": 100, "Is Charging": charging]
    }

    private func found(_ sources: [String: Any]...) -> [DeviceBattery] {
        AccessoryBatteryReader.devices(from: sources, at: now).ordered
    }

    func testAccessories() {
        XCTAssertEqual(found(source("ULT WEAR", "Headset", 60), source("Magic Keyboard", "Keyboard", 80, charging: true)), [
            DeviceBattery(id: "ULT WEAR", name: "ULT WEAR", kind: .headphones, level: 60, readAt: now),
            DeviceBattery(id: "Magic Keyboard", name: "Magic Keyboard", kind: .keyboard, level: 80, isCharging: true, readAt: now)
        ])
    }

    /// As macOS lists a Logitech M720: nothing about parts, presence or charging.
    func testAccessoryWithFewDetails() {
        let mouse = found([
            "Type": "Accessory Source", "Name": "M720 Triathlon", "Accessory Category": "Mouse", "Transport Type": "Bluetooth LE",
            "Current Capacity": 100, "Max Capacity": 100, "Power Source State": "Battery Power"
        ])
        XCTAssertEqual(mouse, [DeviceBattery(id: "M720 Triathlon", name: "M720 Triathlon", kind: .mouse, level: 100, readAt: now)])
    }

    func testAirPodsShowTheLowerBudAndNotTheCase() {
        let pods = found(
            source("AirPods Pro", "Headphone", 70, part: "Left"), source("AirPods Pro", "Headphone", 55, part: "Right"),
            source("AirPods Pro", "Audio Battery Case", 5, part: "Case")
        )
        XCTAssertEqual(pods.map(\.level), [55])
        XCTAssertEqual(pods.first?.kind, .airpods)
        XCTAssertEqual(found(source("AirPods Pro", "Headphone", 5, part: "Case")), [])
    }

    func testOtherPowerSourcesAreLeftOut() {
        XCTAssertEqual(found(
            ["Type": "InternalBattery", "Name": "InternalBattery-0", "Current Capacity": 90, "Max Capacity": 100],
            ["Type": "Accessory Source", "Name": "No level"],
            source("Watch", "Watch", 40)
        ), [])
    }
}
