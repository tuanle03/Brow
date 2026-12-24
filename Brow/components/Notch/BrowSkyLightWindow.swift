//
//  BrowSkyLightWindow.swift
//  Brow
//
//  Created by Alexander on 2025-10-20.
//

import Cocoa
import SkyLightWindow
import Defaults
import Combine

extension SkyLightOperator {
    func undelegateWindow(_ window: NSWindow) {
        typealias F_SLSRemoveWindowsFromSpaces = @convention(c) (Int32, CFArray, CFArray) -> Int32
        
        let handler = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_NOW)
        guard let SLSRemoveWindowsFromSpaces = unsafeBitCast(
            dlsym(handler, "SLSRemoveWindowsFromSpaces"),
            to: F_SLSRemoveWindowsFromSpaces?.self
        ) else {
            return
        }
        
        // Remove the window from the SkyLight space
        _ = SLSRemoveWindowsFromSpaces(
            connection,
            [window.windowNumber] as CFArray,
            [space] as CFArray
        )
    }
}

class BrowSkyLightWindow: NSPanel {
    private var isSkyLightEnabled: Bool = false
    
    override init(
        contentRect: NSRect,
        styleMask: NSWindow.StyleMask,
        backing: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(
            contentRect: contentRect,
            styleMask: styleMask,
            backing: backing,
            defer: flag
        )
        
        configureWindow()
        setupObservers()
    }
    
    private func configureWindow() {
        isFloatingPanel = true
        isOpaque = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        backgroundColor = .clear
        isMovable = false
        level = .mainMenu + 3
        hasShadow = false
        isReleasedWhenClosed = false
        // AppKit fades panels of this style in and out, see `returnKeyboard`.
        animationBehavior = .none
        
        // Force dark appearance regardless of system setting
        appearance = NSAppearance(named: .darkAqua)
        
        collectionBehavior = [
            .fullScreenAuxiliary,
            .stationary,
            .canJoinAllSpaces,
            .ignoresCycle,
        ]
        
        // Apply initial sharing type setting
        updateSharingType()
    }
    
    private func setupObservers() {
        // Listen for changes to the hideFromScreenRecording setting
        Defaults.publisher(.hideFromScreenRecording)
            .sink { [weak self] _ in
                self?.updateSharingType()
            }
            .store(in: &observers)
    }
    
    private func updateSharingType() {
        if Defaults[.hideFromScreenRecording] {
            sharingType = .none
        } else {
            sharingType = .readWrite
        }
    }
    
    func enableSkyLight() {
        if !isSkyLightEnabled {
            SkyLightOperator.shared.delegateWindow(self)
            isSkyLightEnabled = true
        }
    }
    
    func disableSkyLight() {
        if isSkyLightEnabled {
            SkyLightOperator.shared.undelegateWindow(self)
            isSkyLightEnabled = false
        }
    }
    
    private var observers: Set<AnyCancellable> = []
    
    // `.nonactivatingPanel` (set in the styleMask at creation, see
    // `BrowApp.createBrowNotchWindow`) lets a panel become key WITHOUT
    // activating Brow or deactivating whatever app is currently frontmost —
    // that's the whole point of the style. So `canBecomeKey` can safely be
    // `true`: SwiftUI controls (TextField, etc.) need a key window to
    // receive keyboard events at all. `canBecomeMain` stays `false` — the
    // notch should never become the app's main window.
    override var canBecomeKey: Bool { Self.mayBecomeKey }
    override var canBecomeMain: Bool { false }

    /// Off while an island gives the keyboard back. AppKit would hand it to the
    /// island on another display.
    private static var mayBecomeKey = true

    /// Gives the keyboard back to the app in front. A click makes the panel key, and
    /// it stays key until it leaves the screen, so what the user types next would
    /// go nowhere. Activating the other app does not help: it is active all along.
    /// Out and in again within one pass of the run loop is never drawn.
    func returnKeyboard() {
        // On the lock screen the window lives in a space it would drop out of.
        guard isKeyWindow, !isSkyLightEnabled else { return }
        Self.mayBecomeKey = false
        orderOut(nil)
        orderFrontRegardless()
        // As when the window was made: leaving the screen can end the membership.
        let space = NotchSpaceManager.shared.notchSpace
        if space.windows.remove(self) != nil { space.windows.insert(self) }
        DispatchQueue.main.async { Self.mayBecomeKey = true }
    }
}
