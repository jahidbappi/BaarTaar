import AppKit
import ServiceManagement

/// Menu bar item spacing, a hidden macOS preference that apps read when they launch.
enum Spacing {
    static let systemDefault = 16
    private static let keys = ["NSStatusItemSpacing", "NSStatusItemSelectionPadding"]

    static var current: Int? {
        CFPreferencesCopyValue(keys[0] as CFString, kCFPreferencesAnyApplication,
                               kCFPreferencesCurrentUser, kCFPreferencesCurrentHost) as? Int
    }

    /// Pass nil to restore the system default.
    static func apply(_ value: Int?) {
        for key in keys {
            CFPreferencesSetValue(key as CFString, value.map { $0 as CFNumber }, kCFPreferencesAnyApplication,
                                  kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        }
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
    }

    /// Apps that currently own menu bar items, excluding BaarTaar.
    static func menuBarApps() -> [NSRunningApplication] {
        let me = getpid()
        let pids = Set(WindowInfo.list(onScreenOnly: false)
            .filter { $0.layer == WindowInfo.statusLayer && $0.pid != me }
            .map(\.pid))
        return pids.compactMap { NSRunningApplication(processIdentifier: $0) }
            .filter { $0.bundleURL != nil }
            .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    }

    /// Quits and reopens every menu bar app (and BaarTaar) so they pick up new spacing.
    static func relaunchMenuBarApps() {
        let systemUI: Set<String> = ["com.apple.controlcenter", "com.apple.systemuiserver"]
        let apps = menuBarApps()
        let regular = apps.filter { !systemUI.contains($0.bundleIdentifier ?? "") }

        // launchd restarts these on its own.
        let killall = Process()
        killall.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        killall.arguments = ["ControlCenter", "SystemUIServer"]
        try? killall.run()

        let urls = regular.compactMap(\.bundleURL)
        regular.forEach { $0.terminate() }
        DispatchQueue.global().async {
            let deadline = Date().addingTimeInterval(6)
            while regular.contains(where: { !$0.isTerminated }) && Date() < deadline { usleep(100_000) }
            DispatchQueue.main.async {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = false
                urls.forEach { NSWorkspace.shared.openApplication(at: $0, configuration: config) }
                relaunchSelf()
            }
        }
    }

    private static func relaunchSelf() {
        let path = Bundle.main.bundlePath
        guard path.hasSuffix(".app") else { return }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", path]
        try? task.run()
        NSApp.terminate(nil)
    }
}

enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

final class Permissions: ObservableObject {
    static let shared = Permissions()

    @Published private(set) var accessibility = AX.trusted
    @Published private(set) var screenRecording = CGPreflightScreenCaptureAccess()
    private var timer: Timer?

    private init() {
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.check() }
    }

    func check() {
        let ax = AX.trusted
        if ax != accessibility { accessibility = ax }
        let screen = CGPreflightScreenCaptureAccess()
        if screen != screenRecording {
            screenRecording = screen
            if screen { MenuBarItemStore.shared.refresh() }
        }
    }

    func requestAccessibility() {
        AX.requestTrust()
        SystemSettings.open("Privacy_Accessibility")
    }

    func requestScreenRecording() {
        if !CGRequestScreenCaptureAccess() { SystemSettings.open("Privacy_ScreenCapture") }
    }
}
