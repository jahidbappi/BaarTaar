import AppKit
import ApplicationServices

/// Geometry helpers. AppKit uses a bottom-left origin; CoreGraphics and Accessibility use top-left.
enum ScreenGeometry {
    static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    static func cgRect(_ rect: NSRect) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static func menuBarHeight(_ screen: NSScreen) -> CGFloat {
        max(NSStatusBar.system.thickness, screen.safeAreaInsets.top, screen.frame.maxY - screen.visibleFrame.maxY)
    }

    static func screen(containing p: NSPoint) -> NSScreen? {
        NSScreen.screens.first {
            p.x >= $0.frame.minX && p.x <= $0.frame.maxX && p.y >= $0.frame.minY && p.y <= $0.frame.maxY
        }
    }

    static func isInMenuBar(_ p: NSPoint) -> Bool {
        guard let screen = screen(containing: p) else { return false }
        return p.y >= screen.frame.maxY - menuBarHeight(screen)
    }
}

struct WindowInfo {
    let id: CGWindowID
    let pid: pid_t
    let owner: String
    let name: String?
    /// Top-left-origin global coordinates.
    let frame: CGRect
    let layer: Int

    static let statusLayer = Int(CGWindowLevelForKey(.statusWindow))
    static let popUpMenuLayer = Int(CGWindowLevelForKey(.popUpMenuWindow))

    static func list(onScreenOnly: Bool) -> [WindowInfo] {
        let options: CGWindowListOption = onScreenOnly ? [.optionOnScreenOnly, .excludeDesktopElements] : [.optionAll]
        guard let raw = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        return raw.compactMap { d in
            guard let id = d[kCGWindowNumber as String] as? CGWindowID,
                  let pid = d[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = d[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary)
            else { return nil }
            return WindowInfo(
                id: id, pid: pid,
                owner: d[kCGWindowOwnerName as String] as? String ?? "",
                name: d[kCGWindowName as String] as? String,
                frame: frame,
                layer: d[kCGWindowLayer as String] as? Int ?? 0)
        }
    }

    /// True while another app shows a menu or a popover hanging off the menu bar.
    static func menuOrPopoverIsOpen() -> Bool {
        let me = getpid()
        let barHeight = NSStatusBar.system.thickness
        return list(onScreenOnly: true).contains { w in
            guard w.pid != me, w.owner != "Window Server" else { return false }
            if w.layer == popUpMenuLayer { return true }
            return w.layer >= statusLayer && w.layer < popUpMenuLayer && w.frame.height > barHeight + 12
        }
    }
}

enum AX {
    /// `BT_NOAX=1` simulates a missing Accessibility grant, for diagnostics.
    static var trusted: Bool { ProcessInfo.processInfo.environment["BT_NOAX"] == nil && AXIsProcessTrusted() }

    static func requestTrust() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// Keeps a hung app from freezing BaarTaar during accessibility queries.
    static func configure() {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.3)
    }

    static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }

    static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let v = value(element, attribute), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    static func children(_ element: AXUIElement) -> [AXUIElement] {
        value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        value(element, attribute) as? String
    }

    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let p = value(element, kAXPositionAttribute), let s = value(element, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID()
        else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &point)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        return CGRect(origin: point, size: size)
    }

    static func label(_ element: AXUIElement) -> String {
        for attribute in [kAXDescriptionAttribute, kAXTitleAttribute, kAXHelpAttribute] {
            if let s = string(element, attribute)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                return s
            }
        }
        return ""
    }

    struct StatusElement {
        let element: AXUIElement
        let frame: CGRect
        let label: String
        let identifier: String?
    }

    struct StatusBar {
        var items: [StatusElement] = []
        var overflowButton: CGRect?
    }

    /// The status items ("menu extras") an app has put in the menu bar. On macOS 27 the system's
    /// items are wrapped in groups, and MenuBarAgent adds a button for the overflow.
    static func statusBar(pid: pid_t) -> StatusBar {
        var result = StatusBar()
        guard let bar = element(AXUIElementCreateApplication(pid), "AXExtrasMenuBar") else { return result }
        func collect(_ el: AXUIElement) {
            switch string(el, kAXRoleAttribute) {
            case kAXGroupRole:
                children(el).forEach(collect)
            case kAXButtonRole:
                result.overflowButton = frame(el)
            default:
                if let f = frame(el) {
                    result.items.append(StatusElement(element: el, frame: f, label: label(el),
                                                      identifier: string(el, "AXIdentifier")))
                }
            }
        }
        children(bar).forEach(collect)
        return result
    }

    /// Right edge of an app's own menus (File, Edit, …).
    static func menuBarRightEdge(pid: pid_t) -> CGFloat? {
        guard let bar = element(AXUIElementCreateApplication(pid), kAXMenuBarAttribute) else { return nil }
        return children(bar).compactMap(frame).map(\.maxX).max()
    }

    /// Whether the element on screen at `point` (top-left coordinates) belongs to this app.
    /// Unlike window frames, this reflects what macOS actually drew.
    static func ownElementIsVisible(at point: CGPoint) -> Bool {
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &element) == .success,
              let element
        else { return false }
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        return pid == getpid()
    }

    @discardableResult
    static func press(_ element: AXUIElement) -> Bool {
        AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }
}

enum SystemSettings {
    static func open(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}
