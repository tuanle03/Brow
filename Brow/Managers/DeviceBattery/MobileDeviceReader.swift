//
//  MobileDeviceReader.swift
//  Brow
//
//  Reads iPhones that trust this Mac, over USB and Wi-Fi, through the private
//  framework Finder uses. It never pairs with a phone that does not trust the Mac.
//

import Foundation

struct WiredPhone: Equatable, Sendable {
    var id: String
    var name: String
    var model: String
    var level: Int
    var isCharging: Bool
}

protocol PhoneWiredReading: AnyObject, Sendable {
    /// Calls `onAttach` on any thread when a phone shows up. False when macOS
    /// does not offer this any more.
    func start(onAttach: @escaping @Sendable () -> Void) -> Bool
    /// Every phone that is there right now.
    func read() async -> [WiredPhone]
}

/// Everything about `MobileDevice` happens on one thread of its own: it wants a run
/// loop, and its calls block for as long as the phone takes to answer.
final class MobileDeviceReader: PhoneWiredReading, @unchecked Sendable {
    private typealias Device = UnsafeMutableRawPointer

    private struct Functions {
        typealias Notify = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Void
        typealias Subscribe = @convention(c) (
            Notify, UInt32, UInt32, UnsafeMutableRawPointer?, UnsafeMutablePointer<UnsafeMutableRawPointer?>
        ) -> Int32
        typealias Call = @convention(c) (Device) -> Int32
        typealias CopyIdentifier = @convention(c) (Device) -> Unmanaged<CFString>?
        typealias CopyValue = @convention(c) (Device, CFString?, CFString) -> Unmanaged<CFTypeRef>?

        let subscribe: Subscribe
        let interface, connect, disconnect, isPaired, validatePairing, startSession, stopSession: Call
        let copyIdentifier: CopyIdentifier
        let copyValue: CopyValue

        init?() {
            let path = "/System/Library/PrivateFrameworks/MobileDevice.framework/MobileDevice"
            guard let library = dlopen(path, RTLD_NOW) else { return nil }
            func load<T>(_ name: String, as type: T.Type) -> T? {
                dlsym(library, name).map { unsafeBitCast($0, to: type) }
            }
            guard let subscribe = load("AMDeviceNotificationSubscribe", as: Subscribe.self),
                  let interface = load("AMDeviceGetInterfaceType", as: Call.self),
                  let copyIdentifier = load("AMDeviceCopyDeviceIdentifier", as: CopyIdentifier.self),
                  let connect = load("AMDeviceConnect", as: Call.self),
                  let disconnect = load("AMDeviceDisconnect", as: Call.self),
                  let isPaired = load("AMDeviceIsPaired", as: Call.self),
                  let validatePairing = load("AMDeviceValidatePairing", as: Call.self),
                  let startSession = load("AMDeviceStartSession", as: Call.self),
                  let stopSession = load("AMDeviceStopSession", as: Call.self),
                  let copyValue = load("AMDeviceCopyValue", as: CopyValue.self) else { return nil }
            self.subscribe = subscribe
            self.interface = interface
            self.copyIdentifier = copyIdentifier
            self.connect = connect
            self.disconnect = disconnect
            self.isPaired = isPaired
            self.validatePairing = validatePairing
            self.startSession = startSession
            self.stopSession = stopSession
            self.copyValue = copyValue
        }
    }

    private static let attached: UInt32 = 1
    private static let detached: UInt32 = 2

    private var functions: Functions?
    private var runLoop: CFRunLoop?
    private var onAttach: (@Sendable () -> Void)?
    /// Only used on the reader's thread.
    private var devices: [Device] = []

    func start(onAttach: @escaping @Sendable () -> Void) -> Bool {
        if functions != nil { return true }
        guard let functions = Functions() else { return false }
        self.functions = functions
        self.onAttach = onAttach
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            runLoop = CFRunLoopGetCurrent()
            // The reader lives as long as the app, like the subscription.
            let context = Unmanaged.passRetained(self).toOpaque()
            var subscription: UnsafeMutableRawPointer?
            _ = functions.subscribe({ info, context in
                guard let info, let context else { return }
                Unmanaged<MobileDeviceReader>.fromOpaque(context).takeUnretainedValue().changed(info)
            }, 0, 0, context, &subscription)
            // Keeps the run loop alive when the subscription adds nothing to it.
            RunLoop.current.add(Port(), forMode: .default)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "Brow.MobileDevice"
        thread.qualityOfService = .utility
        thread.start()
        ready.wait()
        return true
    }

    func read() async -> [WiredPhone] {
        guard let runLoop else { return [] }
        return await withCheckedContinuation { continuation in
            CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue) { [self] in
                continuation.resume(returning: readAll())
            }
            CFRunLoopWakeUp(runLoop)
        }
    }

    /// `info` starts with the device, followed by what happened to it.
    private func changed(_ info: UnsafeMutableRawPointer) {
        guard let device = info.load(as: Device?.self) else { return }
        switch info.load(fromByteOffset: MemoryLayout<Device?>.size, as: UInt32.self) {
        case Self.attached where !devices.contains(device):
            _ = Unmanaged<AnyObject>.fromOpaque(device).retain()
            devices.append(device)
            onAttach?()
        case Self.detached:
            guard let index = devices.firstIndex(of: device) else { return }
            devices.remove(at: index)
            Unmanaged<AnyObject>.fromOpaque(device).release()
        default:
            break
        }
    }

    /// A phone on the cable is there a second time over Wi-Fi. The cable comes first.
    private func readAll() -> [WiredPhone] {
        guard let functions else { return [] }
        var phones: [WiredPhone] = []
        // 1 is USB, 2 is Wi-Fi.
        for device in devices.sorted(by: { functions.interface($0) < functions.interface($1) }) {
            guard let id = functions.copyIdentifier(device)?.takeRetainedValue() as String?,
                  !phones.contains(where: { $0.id == id }), let phone = read(device, id: id) else { continue }
            phones.append(phone)
        }
        return phones
    }

    private func read(_ device: Device, id: String) -> WiredPhone? {
        guard let functions, functions.connect(device) == 0 else { return nil }
        defer { _ = functions.disconnect(device) }
        guard functions.isPaired(device) == 1, functions.validatePairing(device) == 0,
              functions.startSession(device) == 0 else { return nil }
        defer { _ = functions.stopSession(device) }
        func value<T>(_ key: String, in domain: String? = nil) -> T? {
            functions.copyValue(device, domain as CFString?, key as CFString)?.takeRetainedValue() as? T
        }
        let battery = "com.apple.mobile.battery"
        guard let model: String = value("ProductType"), model.hasPrefix("iPhone"),
              let name: String = value("DeviceName"),
              let level: Int = value("BatteryCurrentCapacity", in: battery) else { return nil }
        let isCharging: Bool = value("BatteryIsCharging", in: battery) ?? false
        // Full, or held at a charge limit: on the cable, though not charging.
        let isPlugged: Bool = value("ExternalConnected", in: battery) ?? false
        return WiredPhone(id: id, name: name, model: model, level: level, isCharging: isCharging || isPlugged)
    }
}
