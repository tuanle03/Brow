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

    // MARK: - system_profiler

    private func parse(_ devices: String) -> [DeviceBattery]? {
        AccessoryBatteryReader.parse(Data(#"{"SPBluetoothDataType":[{\#(devices)}]}"#.utf8), at: now)
    }

    func testConnectedAccessories() {
        let found = parse("""
        "device_connected":[
          {"WH-1000XM4":{"device_address":"AA:01","device_minorType":"Headset","device_batteryLevelMain":"62%"}},
          {"Magic Keyboard":{"device_address":"AA:02","device_minorType":"Keyboard","device_batteryLevelMain":"80%"}},
          {"No level":{"device_address":"AA:03","device_minorType":"Mouse"}}
        ],
        "device_not_connected":[{"M720":{"device_address":"AA:04","device_minorType":"Mouse","device_batteryLevelMain":"50%"}}]
        """)
        XCTAssertEqual(found, [
            DeviceBattery(id: "AA:01", name: "WH-1000XM4", kind: .headphones, level: 62, readAt: now),
            DeviceBattery(id: "AA:02", name: "Magic Keyboard", kind: .keyboard, level: 80, readAt: now)
        ])
    }

    func testAirPodsShowTheLowerBudAndNotTheCase() {
        let found = parse("""
        "device_connected":[{"Tuan's AirPods Pro":{"device_address":"AA:01","device_minorType":"Headphones",
        "device_batteryLevelLeft":"70 %","device_batteryLevelRight":"55 %","device_batteryLevelCase":"5 %"}}]
        """)
        XCTAssertEqual(found?.first?.level, 55)
        XCTAssertEqual(found?.first?.kind, .airpods)
        // Both buds in the case: only its level is left, and that is not shown.
        XCTAssertEqual(parse(#""device_connected":[{"AirPods":{"device_batteryLevelCase":"5%"}}]"#), [])
    }

    func testNothingConnectedIsNotAFailure() {
        XCTAssertEqual(parse(#""controller_properties":{}"#), [])
        XCTAssertNil(AccessoryBatteryReader.parse(Data("no json".utf8), at: now))
        XCTAssertNil(AccessoryBatteryReader.parse(Data(), at: now))
    }
}
