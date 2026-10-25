import AppKit
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Only one BaarTaar may own the menu bar at a time.
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0 != .current }) {
            NSApp.terminate(nil)
            return
        }

        NSApp.mainMenu = makeMainMenu()
        AX.configure()

        let manager = MenuBarManager.shared
        manager.onOpenSettings = { SettingsWindowController.shared.show() }
        manager.onOpenSearch = { SearchController.shared.toggle() }
        manager.setup()

        AppearanceController.shared.start()

        let hotkeys = HotkeyCenter.shared
        hotkeys.install()
        hotkeys.handler = { action in
            switch action {
            case .toggleHidden: manager.primaryAction()
            case .toggleAlwaysHidden: manager.toggleAlwaysHidden()
            case .search: SearchController.shared.toggle()
            }
        }
        registerHotkeys()
        Prefs.shared.objectWillChange
            .debounce(for: .milliseconds(50), scheduler: RunLoop.main)
            .sink { [weak self] in self?.registerHotkeys() }
            .store(in: &cancellables)

        if Diagnostics.requested {
            Diagnostics.run()
            return
        }

        if !Prefs.shared.hasLaunchedBefore {
            Prefs.shared.hasLaunchedBefore = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                SettingsWindowController.shared.show(pane: .general)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindowController.shared.show()
        return true
    }

    private func registerHotkeys() {
        let prefs = Prefs.shared
        var combos: [HotkeyCenter.Action: KeyCombo] = [:]
        combos[.toggleHidden] = prefs.hotkeyToggle
        combos[.toggleAlwaysHidden] = prefs.hotkeyAlwaysHidden
        combos[.search] = prefs.hotkeySearch
        HotkeyCenter.shared.set(combos)
    }

    @objc private func showSettings() { SettingsWindowController.shared.show() }
    @objc private func showAbout() { SettingsWindowController.shared.show(pane: .about) }

    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About BaarTaar", action: #selector(showAbout), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit BaarTaar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(withTitle: "BaarTaar", action: nil, keyEquivalent: "").submenu = appMenu

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        main.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit

        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        main.addItem(withTitle: "Window", action: nil, keyEquivalent: "").submenu = window

        return main
    }
}
