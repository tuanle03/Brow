//
//  PhoneBluetoothReader.swift
//  Brow
//
//  Reads the level of a known iPhone over Bluetooth. That also works while the phone
//  is locked and not charging, when it often leaves the Wi-Fi.
//

import CoreBluetooth
import Foundation

struct BluetoothPhoneLevel: Equatable, Sendable {
    var level: Int
    var bluetoothID: UUID
}

@MainActor
protocol PhoneBluetoothReading: AnyObject {
    /// Nil when the phone is not near, or Bluetooth is off or not allowed.
    func read(_ phone: KnownPhone) async -> BluetoothPhoneLevel?
}

/// One phone at a time. macOS asks for the Bluetooth permission at the first read.
@MainActor
final class PhoneBluetoothReader: NSObject, PhoneBluetoothReading {
    private static let batteryService = CBUUID(string: "180F")
    private static let batteryLevel = CBUUID(string: "2A19")
    private static let infoService = CBUUID(string: "180A")
    private static let modelNumber = CBUUID(string: "2A24")

    private let timeout: Duration
    private var central: CBCentralManager?
    private var phone: KnownPhone?
    private var peripheral: CBPeripheral?
    /// Devices with the phone's name that turned out to be something else.
    private var rejected: Set<UUID> = []
    private var continuation: CheckedContinuation<BluetoothPhoneLevel?, Never>?
    private var timeoutTask: Task<Void, Never>?

    init(timeout: Duration = .seconds(10)) {
        self.timeout = timeout
    }

    func read(_ phone: KnownPhone) async -> BluetoothPhoneLevel? {
        guard continuation == nil else { return nil }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            self.phone = phone
            timeoutTask = Task { [weak self, timeout] in
                try? await Task.sleep(for: timeout)
                if !Task.isCancelled { self?.finish(nil) }
            }
            if let central {
                begin(central)
            } else {
                // Reports its state, and with it the permission, to the delegate.
                central = CBCentralManager(delegate: self, queue: .main)
            }
        }
    }

    private func begin(_ central: CBCentralManager) {
        guard let phone, continuation != nil else { return }
        switch central.state {
        case .poweredOn: break
        // The answer comes with the next state.
        case .unknown, .resetting: return
        default: return finish(nil)
        }
        if let id = phone.bluetoothID, let known = central.retrievePeripherals(withIdentifiers: [id]).first {
            connect(known, with: central)
        } else {
            central.scanForPeripherals(withServices: nil)
        }
    }

    private func connect(_ peripheral: CBPeripheral, with central: CBCentralManager) {
        self.peripheral = peripheral
        peripheral.delegate = self
        central.connect(peripheral)
    }

    /// Not the phone: go on looking for it.
    private func reject(_ peripheral: CBPeripheral) {
        guard peripheral === self.peripheral, let central else { return }
        rejected.insert(peripheral.identifier)
        self.peripheral = nil
        central.cancelPeripheralConnection(peripheral)
        if continuation != nil { central.scanForPeripherals(withServices: nil) }
    }

    private func finish(_ result: BluetoothPhoneLevel?) {
        timeoutTask?.cancel()
        timeoutTask = nil
        if let central, central.state == .poweredOn {
            central.stopScan()
            if let peripheral { central.cancelPeripheralConnection(peripheral) }
        }
        peripheral = nil
        phone = nil
        rejected = []
        continuation?.resume(returning: result)
        continuation = nil
    }
}

// The manager delivers on the main queue.
extension PhoneBluetoothReader: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        begin(central)
    }

    func centralManager(
        _ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any], rssi: NSNumber
    ) {
        guard self.peripheral == nil, let phone, peripheral.name == phone.name,
              !rejected.contains(peripheral.identifier) else { return }
        central.stopScan()
        connect(peripheral, with: central)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === self.peripheral else { return }
        peripheral.discoverServices([Self.infoService, Self.batteryService])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if peripheral === self.peripheral { finish(nil) }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if peripheral === self.peripheral { finish(nil) }
    }
}

extension PhoneBluetoothReader: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let info = peripheral.services?.first(where: { $0.uuid == Self.infoService }) else { return reject(peripheral) }
        peripheral.discoverCharacteristics([Self.modelNumber], for: info)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let characteristic = service.characteristics?.first(where: { [Self.modelNumber, Self.batteryLevel].contains($0.uuid) })
        else { return reject(peripheral) }
        peripheral.readValue(for: characteristic)
    }

    /// The model comes first. Only the right one is asked for its battery.
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, let phone else { return }
        if characteristic.uuid == Self.modelNumber {
            let model = characteristic.value.map { String(decoding: $0, as: UTF8.self) }?
                .trimmingCharacters(in: .controlCharacters)
            guard model == phone.model,
                  let battery = peripheral.services?.first(where: { $0.uuid == Self.batteryService }) else {
                return reject(peripheral)
            }
            peripheral.discoverCharacteristics([Self.batteryLevel], for: battery)
        } else if let level = characteristic.value?.first, level <= 100 {
            finish(BluetoothPhoneLevel(level: Int(level), bluetoothID: peripheral.identifier))
        } else {
            finish(nil)
        }
    }
}
