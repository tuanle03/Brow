//
//  DeviceBatteryCenter.swift
//  Brow
//
//  Keeps the last known levels of phones and accessories, and decides which one is
//  low enough to stay in the closed island.
//

import AppKit
import Combine
import Defaults

@MainActor
final class DeviceBatteryCenter: ObservableObject {
    static let shared = DeviceBatteryCenter()

    /// Phones first, then whatever runs out first.
    @Published private(set) var devices: [DeviceBattery] = []
    /// The device the closed island shows.
    @Published private(set) var low: DeviceBattery?
    /// When `devices` was last looked at, for the age of a reading.
    @Published private(set) var now: Date
    /// False when macOS no longer lets Brow find a phone it does not know yet.
    @Published private(set) var canFindPhones = true

    private static let recent: TimeInterval = 60
    /// Phones are read every fifth time, accessories every time.
    private static let tick: Duration = .seconds(60)
    private static let phoneTicks = 5
    private static let droppedAfter: TimeInterval = 24 * 3600

    private let accessoryReader: AccessoryBatteryReading
    private let wiredReader: PhoneWiredReading
    /// Made when it is first needed: that brings up the permission question.
    private let makeBluetoothReader: @MainActor () -> PhoneBluetoothReading
    private lazy var bluetoothReader = makeBluetoothReader()
    private let timeout: Duration
    private let clock: () -> Date

    private var accessories: [DeviceBattery] = []
    private var phones: [String: PhoneState] = [:]
    /// Phones that did not answer to the identifier they had.
    private var lostOnBluetooth: Set<String> = []

    private var accessoriesTriedAt = Date.distantPast
    private var phonesTriedAt = Date.distantPast
    private var isReadingPhones = false
    private var readPhonesAgain = false
    private var isWiredBusy = false
    private var tickTask: Task<Void, Never>?
    private var subscriptions: Set<AnyCancellable> = []

    init(
        accessories: AccessoryBatteryReading = AccessoryBatteryReader(),
        wired: PhoneWiredReading = MobileDeviceReader(),
        bluetooth: (@MainActor () -> PhoneBluetoothReading)? = nil,
        timeout: Duration = .seconds(10),
        clock: @escaping () -> Date = { Date() }
    ) {
        accessoryReader = accessories
        wiredReader = wired
        makeBluetoothReader = bluetooth ?? { PhoneBluetoothReader() }
        self.timeout = timeout
        self.clock = clock
        now = clock()
    }

    func start() {
        guard tickTask == nil else { return }
        Defaults.publisher(.showPhoneBattery)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in Task { await self?.phoneSettingChanged() } }
            .store(in: &subscriptions)
        Defaults.publisher(.showAccessoryBatteries, options: [])
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in Task { await self?.accessorySettingChanged() } }
            .store(in: &subscriptions)
        Defaults.publisher(.keepLowDevicesInNotch, options: [])
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in Task { @MainActor in self?.publish() } }
            .store(in: &subscriptions)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            // Wi-Fi and Bluetooth need a moment to come back.
            .delay(for: .seconds(5), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in Task { @MainActor in self?.refresh() } }
            .store(in: &subscriptions)
        accessoryReader.start { [weak self] in
            Task { @MainActor in await self?.refreshAccessories() }
        }
        tickTask = Task { [weak self] in
            var count = 0
            while !Task.isCancelled {
                self?.refresh(phones: count % Self.phoneTicks == 0)
                count += 1
                try? await Task.sleep(for: Self.tick, tolerance: .seconds(10))
            }
        }
    }

    /// The panel shows the last levels at once, and new ones as they come in.
    func panelOpened() {
        let now = clock()
        publish()
        if now.timeIntervalSince(accessoriesTriedAt) > Self.recent { Task { await refreshAccessories() } }
        if now.timeIntervalSince(phonesTriedAt) > Self.recent { Task { await refreshPhones() } }
    }

    private func refresh(phones: Bool = true) {
        Task { await refreshAccessories() }
        if phones { Task { await refreshPhones() } }
    }

    // MARK: - Settings

    func phoneSettingChanged() async {
        if Defaults[.showPhoneBattery] {
            canFindPhones = wiredReader.start { [weak self] in
                Task { @MainActor in await self?.phoneAttached() }
            }
            await refreshPhones()
        } else {
            phones = [:]
            publish()
        }
    }

    func accessorySettingChanged() async {
        if !Defaults[.showAccessoryBatteries] {
            accessories = []
            publish()
        }
        await refreshAccessories()
    }

    // MARK: - Accessories

    func refreshAccessories() async {
        guard Defaults[.showAccessoryBatteries] else { return }
        accessoriesTriedAt = clock()
        let found = await accessoryReader.read()
        guard Defaults[.showAccessoryBatteries] else { return }
        // Nil means the read failed, not that everything was disconnected.
        if let found { accessories = found }
        publish()
    }

    // MARK: - Phones

    func phoneAttached() async {
        if isReadingPhones { readPhonesAgain = true } else { await refreshPhones() }
    }

    func refreshPhones() async {
        guard Defaults[.showPhoneBattery], !isReadingPhones else { return }
        isReadingPhones = true
        repeat {
            readPhonesAgain = false
            phonesTriedAt = clock()
            await readPhones()
        } while readPhonesAgain && Defaults[.showPhoneBattery]
        isReadingPhones = false
    }

    /// Wi-Fi and USB answer first and know whether the phone charges. Bluetooth is for
    /// the phones that did not answer, and once for each new one to learn its identifier.
    private func readPhones() async {
        let wired = await readWired()
        guard Defaults[.showPhoneBattery] else { return }
        wired.forEach(remember)
        publish()

        for phone in Defaults[.knownPhones] {
            let answered = wired.contains { $0.id == phone.id }
            if answered, phone.bluetoothID != nil { continue }
            let found = await bluetoothReader.read(phone)
            guard Defaults[.showPhoneBattery] else { return }
            if let found {
                lostOnBluetooth.remove(phone.id)
                update(phone.id) {
                    $0.bluetoothID = found.bluetoothID
                    $0.seenAt = clock()
                }
                if !answered { record(phone.id, level: found.level, charging: nil) }
            } else if phone.bluetoothID != nil {
                lostOnBluetooth.insert(phone.id)
            }
            publish()
        }
    }

    /// Gives up on a phone that went away in the middle of an answer.
    private func readWired() async -> [WiredPhone] {
        guard !isWiredBusy else { return [] }
        isWiredBusy = true
        return await withCheckedContinuation { continuation in
            var waiting: CheckedContinuation<[WiredPhone], Never>? = continuation
            let timeoutTask = Task { @MainActor in
                try? await Task.sleep(for: timeout)
                waiting?.resume(returning: [])
                waiting = nil
            }
            Task { @MainActor in
                let phones = await wiredReader.read()
                isWiredBusy = false
                timeoutTask.cancel()
                waiting?.resume(returning: phones)
                waiting = nil
            }
        }
    }

    private func remember(_ phone: WiredPhone) {
        var known = KnownPhone(id: phone.id, name: phone.name, model: phone.model, seenAt: clock())
        let old = Defaults[.knownPhones].first { $0.id == phone.id }
        // It is here, so an identifier it did not answer to is out of date.
        if lostOnBluetooth.remove(phone.id) == nil { known.bluetoothID = old?.bluetoothID }
        Defaults[.knownPhones] = Defaults[.knownPhones].filter {
            $0.id != phone.id && clock().timeIntervalSince($0.seenAt) < KnownPhone.forgottenAfter
        } + [known]
        record(phone.id, level: phone.level, charging: phone.isCharging)
    }

    private func update(_ id: String, _ change: (inout KnownPhone) -> Void) {
        guard let index = Defaults[.knownPhones].firstIndex(where: { $0.id == id }) else { return }
        change(&Defaults[.knownPhones][index])
    }

    private func record(_ id: String, level: Int, charging: Bool?) {
        phones[id] = phones[id]?.next(level: level, charging: charging, at: clock())
            ?? PhoneState(level: level, charging: charging, at: clock())
    }

    // MARK: - Result

    private func publish() {
        let time = clock()
        phones = phones.filter { time.timeIntervalSince($0.value.readAt) < Self.droppedAfter }
        let known = Defaults[.knownPhones]
        let all = (accessories + phones.compactMap { id, state in
            guard let phone = known.first(where: { $0.id == id }) else { return nil }
            return DeviceBattery(
                id: id, name: phone.name, kind: .phone, level: state.level, isCharging: state.isCharging, readAt: state.readAt
            )
        }).ordered
        if all != devices { devices = all }
        if !all.isEmpty { now = time }
        let lowest = Defaults[.keepLowDevicesInNotch] ? all.lowest(at: time) : nil
        if lowest != low { low = lowest }
    }
}
