//
//  DimmingOverlay.swift
//  Brow
//
//  Dims displays that ignore gamma tables (DisplayLink, AirPlay, Sidecar) with
//  a black, click-through window above everything else.
//

import AppKit

@MainActor
final class DimmingOverlay {
    private var windows: [CGDirectDisplayID: NSWindow] = [:]

    func setLevel(_ factor: Double, for displayID: CGDirectDisplayID) {
        guard factor < 1 else {
            windows.removeValue(forKey: displayID)?.orderOut(nil)
            return
        }
        guard let window = windows[displayID] ?? makeWindow(for: displayID) else { return }
        windows[displayID] = window
        window.alphaValue = 1 - max(BrightnessScale.softwareFloor, factor)
        window.orderFrontRegardless()
    }

    func removeAll() {
        windows.values.forEach { $0.orderOut(nil) }
        windows.removeAll()
    }

    private func makeWindow(for displayID: CGDirectDisplayID) -> NSWindow? {
        guard let screen = NSScreen.screens.first(where: { $0.displayID == displayID }) else { return nil }
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.setAccessibilityElement(false)
        return window
    }
}
