import AppKit
import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, layout, appearance, shortcuts, permissions, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .layout: "Layout"
        case .appearance: "Appearance"
        case .shortcuts: "Shortcuts"
        case .permissions: "Permissions"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .layout: "rectangle.split.3x1"
        case .appearance: "paintpalette"
        case .shortcuts: "command"
        case .permissions: "lock.shield"
        case .about: "info.circle"
        }
    }
}

final class SettingsNavigation: ObservableObject {
    @Published var pane: SettingsPane? = .general
}

final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()

    private let navigation = SettingsNavigation()
    private var window: NSWindow?

    func show(pane: SettingsPane? = nil) {
        if let pane { navigation.pane = pane }
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(navigation: navigation))
            hosting.sizingOptions = [.minSize]
            let window = NSWindow(contentViewController: hosting)
            window.title = "BaarTaar"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.toolbar = NSToolbar()
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 860, height: 620))
            window.center()
            window.delegate = self
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @ObservedObject var navigation: SettingsNavigation

    var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases, selection: $navigation.pane) { pane in
                Label(pane.title, systemImage: pane.symbol).tag(pane)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
        } detail: {
            Group {
                switch navigation.pane ?? .general {
                case .general: GeneralPane()
                case .layout: LayoutPane()
                case .appearance: AppearancePane()
                case .shortcuts: ShortcutsPane()
                case .permissions: PermissionsPane()
                case .about: AboutPane()
                }
            }
            .frame(minWidth: 560, minHeight: 480)
        }
    }
}
