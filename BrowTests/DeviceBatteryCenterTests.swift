import Defaults
import XCTest
@testable import Brow

private final class FakeAccessories: AccessoryBatteryReading, @unchecked Sendable {
    var result: [DeviceBattery]? = []
    /// Runs in the middle of a read.
    var during: (@MainActor () async -> Void)?
    func start(onChange: @escaping @Sendable () -> Void) {}
    func read() async -> [DeviceBattery]? {
        let result = result
        await during?()
        return result
    }
}

private final class FakeWired: PhoneWiredReading, @unchecked Sendable {
    var phones: [WiredPhone] = []
    var hangs = false
    var reads = 0
    func start(onAttach: @escaping @Sendable () -> Void) -> Bool { true }
    func read() async -> [WiredPhone] {
        reads += 1
        if hangs { try? await Task.sleep(for: .seconds(1)) }
        return phones
    }
}

@MainActor
private final class FakeBluetooth: PhoneBluetoothReading {
    var level: Int?
    var id = UUID()
    /// What was looked for, in order.
    var asked: [KnownPhone] = []
    func read(_ phone: KnownPhone) async -> BluetoothPhoneLevel? {
        asked.append(phone)
        return level.map { BluetoothPhoneLevel(level: $0, bluetoothID: id) }
    }
}

@MainActor
final class DeviceBatteryCenterTests: XCTestCase {
    private var time = Date(timeIntervalSince1970: 1_000_000)
    private let accessories = FakeAccessories()
    private let wired = FakeWired()
    private var bluetooth: FakeBluetooth!
    private var center: DeviceBatteryCenter!

    override func setUp() async throws {
        Defaults.reset(.showPhoneBattery, .showAccessoryBatteries, .keepLowDevicesInNotch, .knownPhones)
        let bluetooth = FakeBluetooth()
        self.bluetooth = bluetooth
        center = DeviceBatteryCenter(
            accessories: accessories, wired: wired, bluetooth: { bluetooth }, timeout: .milliseconds(50), clock: { [unowned self] in time }
        )
    }

    override func tearDown() async throws {
        Defaults.reset(.showPhoneBattery, .showAccessoryBatteries, .keepLowDevicesInNotch, .knownPhones)
    }

    private func phone(_ level: Int, charging: Bool = false) -> WiredPhone {
        WiredPhone(id: "p", name: "My iPhone", model: "iPhone14,2", level: level, isCharging: charging)
    }

    private func mouse(_ level: Int) -> DeviceBattery {
        DeviceBattery(id: "m", name: "Mouse", kind: .mouse, level: level, readAt: time)
    }

    // MARK: - Phones

    func testBluetoothTakesOverWhenThePhoneLeavesTheWiFi() async {
        wired.phones = [phone(19, charging: true)]
        bluetooth.level = 19
        await center.refreshPhones()
        XCTAssertEqual(center.devices.map(\.isCharging), [true])
        XCTAssertNil(center.low)

        wired.phones = []
        bluetooth.level = 18
        time += 300
        await center.refreshPhones()
        XCTAssertEqual(center.devices.first?.level, 18)
        XCTAssertEqual(center.low?.name, "My iPhone")
    }

    func testBluetoothIsUsedOnceToLearnTheIdentifierThenOnlyWhenNeeded() async {
        wired.phones = [phone(80)]
        bluetooth.level = 80
        await center.refreshPhones()
        await center.refreshPhones()
        XCTAssertEqual(bluetooth.asked.map(\.bluetoothID), [nil])

        wired.phones = []
        await center.refreshPhones()
        XCTAssertEqual(bluetooth.asked.last?.bluetoothID, bluetooth.id)
    }

    func testIdentifierIsLearnedAgainWhenThePhoneNoLongerAnswersToIt() async {
        wired.phones = [phone(80)]
        bluetooth.level = 80
        await center.refreshPhones()
        wired.phones = []
        bluetooth.level = nil
        await center.refreshPhones()
        wired.phones = [phone(79)]
        await center.refreshPhones()
        XCTAssertNil(bluetooth.asked.last?.bluetoothID)
    }

    func testNoPhoneMeansNoBluetooth() async {
        // Making the reader is what brings up the permission question.
        let center = DeviceBatteryCenter(accessories: accessories, wired: wired, bluetooth: {
            XCTFail("asks for Bluetooth before there is a phone")
            return FakeBluetooth()
        })
        await center.refreshPhones()
    }

    func testReadThatHangsIsGivenUp() async {
        wired.phones = [phone(80)]
        bluetooth.level = 80
        await center.refreshPhones()
        wired.hangs = true
        bluetooth.level = 70
        await center.refreshPhones()
        await center.refreshPhones()
        XCTAssertEqual(center.devices.first?.level, 70)
        XCTAssertEqual(wired.reads, 2, "a hanging read must not be joined by more")
    }

    func testPhoneThatWentAwayKeepsItsLevelForADay() async {
        wired.phones = [phone(15)]
        await center.refreshPhones()
        XCTAssertNotNil(center.low)
        wired.phones = []
        time += 3 * 3600
        await center.refreshPhones()
        XCTAssertEqual(center.devices.first?.level, 15)
        XCTAssertNil(center.low)
        time += 24 * 3600
        await center.refreshPhones()
        XCTAssertTrue(center.devices.isEmpty)
    }

    // MARK: - Accessories

    func testFailedReadKeepsAccessories() async {
        accessories.result = [mouse(40)]
        await center.refreshAccessories()
        accessories.result = nil
        await center.refreshAccessories()
        XCTAssertEqual(center.devices.map(\.level), [40])
    }

    func testDisconnectedAccessoryLeaves() async {
        accessories.result = [mouse(12)]
        await center.refreshAccessories()
        XCTAssertEqual(center.low?.id, "m")
        accessories.result = []
        await center.refreshAccessories()
        XCTAssertTrue(center.devices.isEmpty)
        XCTAssertNil(center.low)
    }

    // MARK: - Settings

    func testReadThatEndsAfterSwitchingOffIsDropped() async {
        accessories.result = [mouse(12)]
        accessories.during = { [center] in
            Defaults[.showAccessoryBatteries] = false
            await center?.accessorySettingChanged()
        }
        await center.refreshAccessories()
        XCTAssertTrue(center.devices.isEmpty)
    }

    func testSwitchingPhonesOffClearsThem() async {
        wired.phones = [phone(15)]
        await center.refreshPhones()
        Defaults[.showPhoneBattery] = false
        await center.phoneSettingChanged()
        XCTAssertTrue(center.devices.isEmpty)
        XCTAssertNil(center.low)
    }

    func testLowDevicesCanBeKeptOutOfTheClosedNotch() async {
        Defaults[.keepLowDevicesInNotch] = false
        accessories.result = [mouse(12)]
        await center.refreshAccessories()
        XCTAssertEqual(center.devices.count, 1)
        XCTAssertNil(center.low)
    }
}
