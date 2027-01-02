//
//  DockTracker.swift
//  Brow
//
//  Reads where the macOS Dock and its icons are, through Accessibility. It never
//  changes anything.
//

import AppKit

protocol DockReading {
    /// nil when there is no Dock that can be read.
    /// - Parameter items: the icons take longer to read than the bar.
    func read(items: Bool) -> DockState?
}

final class DockTracker: DockReading {
    /// A fully raised Dock is drawn this much lower than the frame it reports.
    private static let drop = 5.0
    /// A Dock that hangs must not take Brow with it. It usually answers within 2 ms.
    private static let timeout: Float = 0.05

    private var list: AXUIElement?

    /// "Automatically hide and show the Dock" in System Settings, as it is now.
    static var hidesItself: Bool {
        CFPreferencesGetAppBooleanValue("autohide" as CFString, "com.apple.dock" as CFString, nil)
    }

    func read(items: Bool) -> DockState? {
        guard let list = findList(), let frame = Self.frame(of: list), let main = NSScreen.screens.first else {
            self.list = nil // after a restart the Dock has a new one
            return nil
        }
        func flipped(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: main.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        }
        let bar = flipped(frame), floor = Self.screen(under: bar)?.frame.minY ?? 0
        let raised = min(1, max(0, (bar.maxY - floor) / bar.height))
        func drawn(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: 0, dy: -Self.drop * raised) }

        var icons: [CGRect] = []
        if items, let children = Self.value(list, kAXChildrenAttribute) as? [AXUIElement] {
            icons = children.compactMap { icon in
                AXUIElementSetMessagingTimeout(icon, Self.timeout)
                return Self.frame(of: icon).map { drawn(flipped($0)) }
            }
        }
        return DockState(bar: drawn(bar), items: icons)
    }

    /// The screen whose lower edge a Dock belongs to. A hidden Dock is just below it.
    static func screen(under bar: CGRect) -> NSScreen? {
        NSScreen.screens
            .filter { $0.frame.minX <= bar.midX && bar.midX < $0.frame.maxX }
            .min { abs($0.frame.minY - bar.minY) < abs($1.frame.minY - bar.minY) }
    }

    private func findList() -> AXUIElement? {
        if let list { return list }
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            return nil
        }
        let application = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(application, Self.timeout)
        list = (Self.value(application, kAXChildrenAttribute) as? [AXUIElement])?.first { child in
            AXUIElementSetMessagingTimeout(child, Self.timeout)
            return Self.value(child, kAXRoleAttribute) as? String == kAXListRole
        }
        return list
    }

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        return result == .success ? value : nil
    }

    /// Top left corner first, as Accessibility counts.
    private static func frame(of element: AXUIElement) -> CGRect? {
        var values: CFArray?
        let attributes = [kAXPositionAttribute, kAXSizeAttribute] as CFArray
        guard AXUIElementCopyMultipleAttributeValues(element, attributes, [], &values) == .success,
            let parts = values as? [AnyObject], parts.count == 2,
            parts.allSatisfy({ CFGetTypeID($0) == AXValueGetTypeID() })
        else { return nil }
        var frame = CGRect.zero
        guard AXValueGetValue(parts[0] as! AXValue, .cgPoint, &frame.origin),
            AXValueGetValue(parts[1] as! AXValue, .cgSize, &frame.size)
        else { return nil }
        return frame
    }
}
