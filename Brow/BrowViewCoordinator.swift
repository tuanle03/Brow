//
//  BrowViewCoordinator.swift
//  Brow
//
//  Created by Alexander on 2024-11-20.
//

import AppKit
import Combine
import Defaults
import SwiftUI

enum SneakContentType {
    case brightness
    case volume
    case backlight
    case music
    case mic
    case battery
    case download
}

struct sneakPeek {
    var show: Bool = false
    var type: SneakContentType = .music
    var value: CGFloat = 0
    var icon: String = ""
    /// Screen UUID the HUD belongs to; nil = shown on every screen.
    var targetScreenUUID: String?
}

struct SharedSneakPeek: Codable {
    var show: Bool
    var type: String
    var value: String
    var icon: String
}

enum BrowserType {
    case chromium
    case safari
}

struct ExpandedItem {
    var show: Bool = false
    var type: SneakContentType = .battery
    var value: CGFloat = 0
    var browser: BrowserType = .chromium
}

@MainActor
class BrowViewCoordinator: ObservableObject {
    static let shared = BrowViewCoordinator()

    @Published var currentView: NotchViews = .home
    @Published var helloAnimationRunning: Bool = false

    /// Set while a Claude Code event (pending approval or transient toast)
    /// is driving the notch open by itself. Used so we can collapse it back
    /// — and restore the tab the user was on — once the queue empties.
    /// These two live on the singleton because they describe *global* UI
    /// state (selected tab is shared across screens). The per-screen
    /// "was the notch already open?" memo lives on each `ContentView` so
    /// every screen can independently decide whether to close itself.
    @Published var aiAutoExpanded: Bool = false
    @Published var viewBeforeAIAutoExpansion: NotchViews?
    private var sneakPeekDispatch: DispatchWorkItem?
    private var expandingViewDispatch: DispatchWorkItem?
    private var hudEnableTask: Task<Void, Never>?

    @AppStorage("firstLaunch") var firstLaunch: Bool = true
    @AppStorage("showWhatsNew") var showWhatsNew: Bool = true
    @AppStorage("musicLiveActivityEnabled") var musicLiveActivityEnabled: Bool = true
    @AppStorage("currentMicStatus") var currentMicStatus: Bool = true

    @AppStorage("alwaysShowTabs") var alwaysShowTabs: Bool = true {
        didSet {
            if !alwaysShowTabs {
                openLastTabByDefault = false
                if ShelfStateViewModel.shared.isEmpty || !Defaults[.openShelfByDefault] {
                    currentView = .home
                }
            }
        }
    }

    @AppStorage("openLastTabByDefault") var openLastTabByDefault: Bool = false {
        didSet {
            if openLastTabByDefault {
                alwaysShowTabs = true
            }
        }
    }
    
    @Default(.hudReplacement) var hudReplacement: Bool
    
    // Legacy storage for migration
    @AppStorage("preferred_screen_name") private var legacyPreferredScreenName: String?
    
    // New UUID-based storage
    @AppStorage("preferred_screen_uuid") var preferredScreenUUID: String? {
        didSet {
            if let uuid = preferredScreenUUID {
                selectedScreenUUID = uuid
            }
            NotificationCenter.default.post(name: Notification.Name.selectedScreenChanged, object: nil)
        }
    }

    @Published var selectedScreenUUID: String = NSScreen.main?.displayUUID ?? ""

    /// The set of display UUIDs the user wants the notch to render on.
    /// Persisted to UserDefaults so disconnecting and reconnecting a
    /// monitor remembers the previous selection. Empty set = no notch
    /// anywhere (a deliberate user choice).
    @Published var enabledScreenUUIDs: Set<String> = [] {
        didSet {
            guard oldValue != enabledScreenUUIDs else { return }
            persistEnabledScreens()
            NotificationCenter.default.post(name: Notification.Name.selectedScreenChanged, object: nil)
        }
    }

    private static let enabledScreensKey = "enabled_screen_uuids"

    @Published var optionKeyPressed: Bool = true
    private var accessibilityObserver: Any?
    private var hudReplacementCancellable: AnyCancellable?
    private var externalDisplayControlCancellable: AnyCancellable?

    private init() {
        // Perform migration from name-based to UUID-based storage
        if preferredScreenUUID == nil, let legacyName = legacyPreferredScreenName {
            // Try to find screen by name and migrate to UUID
            if let screen = NSScreen.screens.first(where: { $0.localizedName == legacyName }),
               let uuid = screen.displayUUID {
                preferredScreenUUID = uuid
                NSLog("✅ Migrated display preference from name '\(legacyName)' to UUID '\(uuid)'")
            } else {
                // Fallback to main screen if legacy screen not found
                preferredScreenUUID = NSScreen.main?.displayUUID
                NSLog("⚠️ Could not find display named '\(legacyName)', falling back to main screen")
            }
            // Clear legacy value after migration
            legacyPreferredScreenName = nil
        } else if preferredScreenUUID == nil {
            // No legacy value, use main screen
            preferredScreenUUID = NSScreen.main?.displayUUID
        }
        
        selectedScreenUUID = preferredScreenUUID ?? NSScreen.main?.displayUUID ?? ""

        // Load enabled-screens subset, or migrate from the legacy
        // `showOnAllDisplays` + `preferredScreenUUID` settings on first
        // run after the multi-select feature ships.
        if let data = UserDefaults.standard.data(forKey: Self.enabledScreensKey),
           let stored = try? JSONDecoder().decode(Set<String>.self, from: data) {
            enabledScreenUUIDs = stored
        } else {
            let migrated: Set<String>
            if Defaults[.showOnAllDisplays] {
                migrated = Set(NSScreen.screens.compactMap { $0.displayUUID })
            } else if let preferred = preferredScreenUUID {
                migrated = [preferred]
            } else if let main = NSScreen.main?.displayUUID {
                migrated = [main]
            } else {
                migrated = []
            }
            enabledScreenUUIDs = migrated
            // didSet doesn't reliably fire from init() — persist by hand.
            if let data = try? JSONEncoder().encode(migrated) {
                UserDefaults.standard.set(data, forKey: Self.enabledScreensKey)
            }
        }
        // Everything below talks to the live system: it asks for Accessibility,
        // installs the key tap and switches `hudReplacement` off when refused.
        // The test host shares its bundle ID, and so its permission and its
        // settings, with the installed Brow and must not touch either.
        guard !AppRuntime.isRunningTests else { return }

        // Observe changes to accessibility authorization and react accordingly
        accessibilityObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name.accessibilityAuthorizationChanged,
            object: nil,
            queue: .main
        ) { note in
            let granted = note.userInfo?["granted"] as? Bool ?? false
            Task { @MainActor in
                // macOS drops every key that passes through the tap of an app
                // that lost the permission, so the tap has to go at once. Dimming
                // goes with it: without keys it could not be undone.
                guard granted else {
                    MediaKeyInterceptor.shared.stop()
                    DisplayControlCenter.shared.stop()
                    return
                }
                if Defaults[.externalDisplayControl] {
                    DisplayControlCenter.shared.start()
                }
                if Defaults[.hudReplacement] || Defaults[.externalDisplayControl] {
                    await MediaKeyInterceptor.shared.start(promptIfNeeded: false)
                }
            }
        }

        XPCHelperClient.shared.watchAccessibilityPermission()

        // Observe changes to hudReplacement
        hudReplacementCancellable = Defaults.publisher(.hudReplacement)
            .sink { [weak self] change in
                Task { @MainActor in
                    guard let self = self else { return }

                    self.hudEnableTask?.cancel()
                    self.hudEnableTask = nil

                    if change.newValue {
                        self.hudEnableTask = Task { @MainActor in
                            let granted = await XPCHelperClient.shared.ensureAccessibilityAuthorization(promptIfNeeded: true)
                            if Task.isCancelled { return }

                            if granted {
                                await MediaKeyInterceptor.shared.start()
                            } else {
                                Defaults[.hudReplacement] = false
                            }
                        }
                    } else if !Defaults[.externalDisplayControl] {
                        MediaKeyInterceptor.shared.stop()
                    }
                }
            }

        // `options: []` — no initial emission, so launch never prompts for Accessibility.
        externalDisplayControlCancellable = Defaults.publisher(.externalDisplayControl, options: [])
            .sink { change in
                Task { @MainActor in
                    if change.newValue {
                        DisplayControlCenter.shared.start()
                        let granted = await XPCHelperClient.shared.ensureAccessibilityAuthorization(promptIfNeeded: true)
                        if granted {
                            await MediaKeyInterceptor.shared.start()
                        } else {
                            Defaults[.externalDisplayControl] = false
                        }
                    } else {
                        DisplayControlCenter.shared.stop()
                        if !Defaults[.hudReplacement] {
                            MediaKeyInterceptor.shared.stop()
                        }
                    }
                }
            }

        Task { @MainActor in
            helloAnimationRunning = firstLaunch

            DisplayKeyCarbonGuard.install()
            // Without Accessibility the tap cannot run, so the feature stays fully inert —
            // no DDC traffic, and no gamma dimming the user could not undo.
            if Defaults[.externalDisplayControl], await XPCHelperClient.shared.isAccessibilityAuthorized() {
                DisplayControlCenter.shared.start()
                await MediaKeyInterceptor.shared.start(promptIfNeeded: false)
            }

            if Defaults[.hudReplacement] {
                let authorized = await XPCHelperClient.shared.isAccessibilityAuthorized()
                if !authorized {
                    Defaults[.hudReplacement] = false
                } else {
                    await MediaKeyInterceptor.shared.start(promptIfNeeded: false)
                }
            }
        }
    }
    
    @objc func sneakPeekEvent(_ notification: Notification) {
        let decoder = JSONDecoder()
        if let decodedData = try? decoder.decode(
            SharedSneakPeek.self, from: notification.userInfo?.first?.value as! Data)
        {
            let contentType =
                decodedData.type == "brightness"
                ? SneakContentType.brightness
                : decodedData.type == "volume"
                    ? SneakContentType.volume
                    : decodedData.type == "backlight"
                        ? SneakContentType.backlight
                        : decodedData.type == "mic"
                            ? SneakContentType.mic : SneakContentType.brightness

            let formatter = NumberFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.numberStyle = .decimal
            let value = CGFloat((formatter.number(from: decodedData.value) ?? 0.0).floatValue)
            let icon = decodedData.icon

            print("Decoded: \(decodedData), Parsed value: \(value)")

            toggleSneakPeek(status: decodedData.show, type: contentType, value: value, icon: icon)

        } else {
            print("Failed to decode JSON data")
        }
    }

    func toggleSneakPeek(
        status: Bool, type: SneakContentType, duration: TimeInterval = 1.5, value: CGFloat = 0,
        icon: String = "", force: Bool = false, screenUUID: String? = nil
    ) {
        sneakPeekDuration = duration
        if type != .music {
            // close()
            if !Defaults[.hudReplacement] && !force {
                return
            }
        }
        Task { @MainActor in
            withAnimation(.smooth) {
                self.sneakPeek.show = status
                self.sneakPeek.type = type
                self.sneakPeek.value = value
                self.sneakPeek.icon = icon
                self.sneakPeek.targetScreenUUID = screenUUID
            }
        }

        if type == .mic {
            currentMicStatus = value == 1
        }
    }

    private var sneakPeekDuration: TimeInterval = 1.5
    private var sneakPeekTask: Task<Void, Never>?

    // Helper function to manage sneakPeek timer using Swift Concurrency
    private func scheduleSneakPeekHide(after duration: TimeInterval) {
        sneakPeekTask?.cancel()

        sneakPeekTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard let self = self, !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation {
                    self.toggleSneakPeek(status: false, type: .music)
                    self.sneakPeekDuration = 1.5
                }
            }
        }
    }

    @Published var sneakPeek: sneakPeek = .init() {
        didSet {
            if sneakPeek.show {
                scheduleSneakPeekHide(after: sneakPeekDuration)
            } else {
                sneakPeekTask?.cancel()
            }
        }
    }

    func toggleExpandingView(
        status: Bool,
        type: SneakContentType,
        value: CGFloat = 0,
        browser: BrowserType = .chromium
    ) {
        Task { @MainActor in
            withAnimation(.smooth) {
                self.expandingView.show = status
                self.expandingView.type = type
                self.expandingView.value = value
                self.expandingView.browser = browser
            }
        }
    }

    private var expandingViewTask: Task<Void, Never>?

    @Published var expandingView: ExpandedItem = .init() {
        didSet {
            if expandingView.show {
                expandingViewTask?.cancel()
                let duration: TimeInterval = (expandingView.type == .download ? 2 : 3)
                let currentType = expandingView.type
                expandingViewTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(duration))
                    guard let self = self, !Task.isCancelled else { return }
                    self.toggleExpandingView(status: false, type: currentType)
                }
            } else {
                expandingViewTask?.cancel()
            }
        }
    }
    
    func showEmpty() {
        currentView = .home
    }

    // MARK: - Enabled screens

    private func persistEnabledScreens() {
        if let data = try? JSONEncoder().encode(enabledScreenUUIDs) {
            UserDefaults.standard.set(data, forKey: Self.enabledScreensKey)
        }
    }

    /// Toggle a single screen on/off in the user's notch selection.
    func setScreenEnabled(_ uuid: String, _ enabled: Bool) {
        var s = enabledScreenUUIDs
        if enabled { s.insert(uuid) } else { s.remove(uuid) }
        enabledScreenUUIDs = s
    }

    /// True if the user wants the notch on this display.
    func isScreenEnabled(_ uuid: String) -> Bool {
        enabledScreenUUIDs.contains(uuid)
    }
}
