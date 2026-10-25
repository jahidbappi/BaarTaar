import AppKit
import ScreenCaptureKit

enum ItemSection: String, CaseIterable, Identifiable {
    case visible, hidden, alwaysHidden

    var id: String { rawValue }

    var title: String {
        switch self {
        case .visible: "Visible"
        case .hidden: "Hidden"
        case .alwaysHidden: "Always Hidden"
        }
    }

    var subtitle: String {
        switch self {
        case .visible: "Always shown in the menu bar."
        case .hidden: "Shown when you click the BaarTaar icon."
        case .alwaysHidden: "Shown only with ⌥-click or the shortcut."
        }
    }

    var symbol: String {
        switch self {
        case .visible: "eye"
        case .hidden: "eye.slash"
        case .alwaysHidden: "lock"
        }
    }
}

struct MenuBarItem: Identifiable, Equatable {
    /// Stable for the life of the item's app: bundle, identifier or label, and occurrence.
    let id: String
    let pid: pid_t
    let appName: String
    let bundleID: String?
    let label: String
    /// The accessibility identifier, e.g. "com.apple.menuextra.wifi".
    let identifier: String?
    /// Top-left-origin global coordinates.
    var frame: CGRect
    var section: ItemSection
    /// Tucked behind macOS's own "Show Hidden Menu Bar Items" button (macOS 27+).
    var isOverflowed: Bool

    /// "Wi‑Fi, connected, 3 bars" → "Wi‑Fi"; falls back to the app name.
    var name: String {
        let first = label.components(separatedBy: ", ").first?.trimmingCharacters(in: .whitespaces) ?? ""
        return first.isEmpty ? appName : first
    }

    var detail: String? {
        if name != appName { return appName }
        let rest = label.components(separatedBy: ", ").dropFirst().joined(separator: ", ")
        return rest.isEmpty ? nil : rest
    }

    /// macOS pins the clock and Control Center; they can't be ⌘-dragged.
    var isMovable: Bool {
        !["com.apple.menuextra.clock", "com.apple.menuextra.controlcenter"].contains(identifier ?? "")
    }

    var systemSymbol: String? {
        guard let identifier, identifier.hasPrefix("com.apple.menuextra.") else { return nil }
        let map = [
            "wifi": "wifi", "battery": "battery.75", "clock": "clock", "controlcenter": "switch.2",
            "audiovideo": "video", "bluetooth": "dot.radiowaves.left.and.right", "sound": "speaker.wave.2",
            "focusmodes": "moon", "display": "sun.max", "airdrop": "dot.radiowaves.up.forward",
            "siri": "waveform", "spotlight": "magnifyingglass", "timemachine": "clock.arrow.circlepath",
            "screenmirroring": "rectangle.on.rectangle", "nowplaying": "play.circle", "textinput": "keyboard",
            "user": "person.crop.circle", "vpn": "network.badge.shield.half.filled",
        ]
        return map[String(identifier.dropFirst("com.apple.menuextra.".count))] ?? "menubar.rectangle"
    }

    var appIcon: NSImage? { NSRunningApplication(processIdentifier: pid)?.icon }
}

/// Discovers the items in the menu bar through Accessibility and works out each one's section.
final class MenuBarItemStore: ObservableObject {
    struct Scan {
        var items: [MenuBarItem] = []
        var elements: [String: AXUIElement] = [:]
        /// macOS 27's "Show Hidden Menu Bar Items" button, when something has overflowed.
        var overflowButton: CGRect?
    }

    static let shared = MenuBarItemStore()

    @Published private(set) var items: [MenuBarItem] = []
    @Published private(set) var images: [String: NSImage] = [:]
    private(set) var lastScan = Scan()

    private var statusPIDs: [pid_t] = []
    /// Every item seen this session. macOS 27 drops some overflowed items (Wi‑Fi, Battery) from
    /// Accessibility entirely, so they're remembered to stay searchable while hidden.
    private var knownItems: [String: MenuBarItem] = [:]
    private var pidsScannedAt = Date.distantPast
    private var lastCapture = Date.distantPast
    private var capturing = false
    private var sectionMemory: [String: String]

    private init() {
        UserDefaults.standard.removeObject(forKey: "sectionMemory")  // v1 keys used labels.
        sectionMemory = UserDefaults.standard.dictionary(forKey: Self.memoryKey) as? [String: String] ?? [:]
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // Give a launching app a moment to add its item.
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.pidsScannedAt = .distantPast }
            }
        }
    }

    func refresh(captureImages: Bool = true) {
        let scan = scan()
        publish(scan)
        if captureImages { Task { @MainActor in await self.captureVisibleImages() } }
    }

    func publish(_ scan: Scan) {
        lastScan = scan
        if scan.items != items { items = scan.items }
    }

    func item(withID id: String) -> MenuBarItem? {
        items.first { $0.id == id }
    }

    func element(for id: String) -> AXUIElement? {
        lastScan.elements[id]
    }

    func clearImages() {
        images = [:]
        lastCapture = .distantPast
    }

    /// Reads every status item's position. Cheap enough to call while fitting dividers.
    func scan() -> Scan {
        var result = Scan()
        let manager = MenuBarManager.shared
        guard AX.trusted, manager.mainItem != nil else { return result }
        refreshPIDsIfNeeded()

        let me = getpid()
        let hidden = manager.cgFrame(of: manager.hiddenDivider)
        let alwaysHidden = Prefs.shared.alwaysHiddenEnabled ? manager.cgFrame(of: manager.alwaysHiddenDivider) : nil
        let barHeight = NSStatusBar.system.thickness

        var raw: [(pid: pid_t, element: AX.StatusElement)] = []
        for pid in statusPIDs where pid != me {
            let app = AX.statusBar(pid: pid)
            if let button = app.overflowButton { result.overflowButton = button }
            raw += app.items.map { (pid, $0) }
        }

        var seen: [String: Int] = [:]
        var memoryChanged = false
        let button = result.overflowButton
        for (pid, el) in raw {
            // Skip processes that have gone away mid-scan; they can't be opened anyway.
            guard let appName = Self.processName(pid) else { continue }
            let app = NSRunningApplication(processIdentifier: pid)
            // Labels change constantly ("Itsycal, 25", battery %), so identity never uses them.
            let base = "\(app?.bundleIdentifier ?? appName)|\(el.identifier ?? "item")"
            let n = seen[base, default: 0]
            seen[base] = n + 1
            let id = "\(base)|\(n)"

            // Overflowed items keep stale frames that start left of the "»" button.
            let overflowed = button.map { el.frame.minX < $0.maxX - 2 } ?? false
                || el.frame.minY > barHeight * 2
            var section: ItemSection
            if overflowed {
                section = sectionMemory[id].flatMap(ItemSection.init) ?? .hidden
            } else {
                let mid = el.frame.midX
                section = if let alwaysHidden, mid < alwaysHidden.midX { .alwaysHidden }
                    else if let hidden, mid < hidden.midX { .hidden }
                    else { .visible }
                if sectionMemory[id] != section.rawValue {
                    sectionMemory[id] = section.rawValue
                    memoryChanged = true
                }
            }

            result.elements[id] = el.element
            result.items.append(MenuBarItem(
                id: id, pid: pid,
                appName: appName,
                bundleID: app?.bundleIdentifier,
                label: el.label, identifier: el.identifier,
                frame: el.frame, section: section, isOverflowed: overflowed))
        }
        if memoryChanged { UserDefaults.standard.set(sectionMemory, forKey: Self.memoryKey) }

        // macOS 27 drops overflowed system items (Wi‑Fi, Battery…) from Accessibility; keep
        // showing them as hidden until everything is on screen and they're still missing.
        let present = Set(result.items.map(\.id))
        let everythingShown = manager.state == .expandedAll || manager.holdCount > 0
        for (id, var known) in knownItems where !present.contains(id) {
            guard !everythingShown, Self.processName(known.pid) != nil else {
                knownItems[id] = nil
                continue
            }
            known.isOverflowed = true
            known.section = sectionMemory[id].flatMap(ItemSection.init) ?? known.section
            result.items.append(known)
        }
        for item in result.items where present.contains(item.id) && item.identifier?.hasPrefix("com.apple.") == true {
            knownItems[item.id] = item
        }
        result.items.sort { ($0.isOverflowed ? 0 : 1, $0.frame.minX) < ($1.isOverflowed ? 0 : 1, $1.frame.minX) }
        return result
    }

    private static let memoryKey = "sectionMemory.v2"

    /// The app's name, or the process name for helpers that aren't apps; nil once it has exited.
    static func processName(_ pid: pid_t) -> String? {
        if let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated, let name = app.localizedName {
            return name
        }
        var buffer = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        let name = String(cString: buffer)
        return name.isEmpty ? nil : name
    }

    /// Asking every process is slow, so remember which ones own status items.
    private func refreshPIDsIfNeeded() {
        guard Date().timeIntervalSince(pidsScannedAt) > 60 else { return }
        pidsScannedAt = Date()
        statusPIDs = NSWorkspace.shared.runningApplications
            .map(\.processIdentifier)
            .filter { pid in
                let bar = AX.statusBar(pid: pid)
                return !bar.items.isEmpty || bar.overflowButton != nil
            }
    }

    /// Crops each visible item's real look out of one capture of the menu bar. Needs Screen Recording.
    @MainActor
    private func captureVisibleImages() async {
        guard Prefs.shared.useRealIcons, CGPreflightScreenCaptureAccess(), !capturing,
              Date().timeIntervalSince(lastCapture) > 4,
              let screen = MenuBarManager.shared.mainItem?.button?.window?.screen ?? NSScreen.main,
              let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        else { return }
        capturing = true
        defer { capturing = false }
        lastCapture = Date()

        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { $0.displayID == displayID })
        else { return }
        let barHeight = ScreenGeometry.menuBarHeight(screen)
        let scale = screen.backingScaleFactor
        let config = SCStreamConfiguration()
        config.sourceRect = CGRect(x: 0, y: 0, width: screen.frame.width, height: barHeight)
        config.width = Int(screen.frame.width * scale)
        config.height = Int(barHeight * scale)
        config.showsCursor = false
        let filter = SCContentFilter(display: display, excludingWindows: [])
        guard let strip = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        else { return }

        let screenTop = ScreenGeometry.primaryHeight - screen.frame.maxY
        var updated = images
        let statusStart = lastScan.overflowButton?.maxX ?? screen.frame.minX
        for item in items where !item.isOverflowed && item.frame.minX >= statusStart - 1 {
            let local = CGRect(x: (item.frame.minX - screen.frame.minX) * scale,
                               y: (item.frame.minY - screenTop) * scale,
                               width: item.frame.width * scale,
                               height: item.frame.height * scale)
            guard local.minX >= 0, local.maxX <= CGFloat(strip.width), let crop = strip.cropping(to: local) else { continue }
            updated[item.id] = NSImage(cgImage: crop, size: item.frame.size)
        }
        images = updated
    }
}
