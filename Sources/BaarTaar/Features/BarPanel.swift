import AppKit
import SwiftUI

/// The BaarTaar Bar: a strip under the BaarTaar icon holding every item that isn't in the menu bar.
final class BarPanelController: NSObject {
    static let shared = BarPanelController()

    private var panel: NSPanel?
    private var clickMonitor: Any?

    var isShown: Bool { panel != nil }

    func toggle() {
        isShown ? close() : show()
    }

    func show() {
        close()
        let store = MenuBarItemStore.shared
        store.refresh()
        let manager = MenuBarManager.shared
        guard let anchor = manager.frame(of: manager.mainItem),
              let screen = manager.mainItem.button?.window?.screen ?? NSScreen.main
        else { return }

        let host = NSHostingView(rootView: BarView(
            onOpen: { [weak self] item in
                self?.close()
                Task { @MainActor in await ItemMover.open(item) }
            },
            onMove: { [weak self] item, section in
                self?.close()
                Task { @MainActor in
                    do {
                        try await ItemMover.move(item, to: section)
                    } catch {
                        let alert = NSAlert()
                        alert.messageText = "Couldn't move \(item.name)"
                        alert.informativeText = error.localizedDescription
                        NSApp.activate(ignoringOtherApps: true)
                        alert.runModal()
                    }
                }
            },
            onSearch: { [weak self] in
                self?.close()
                SearchController.shared.show()
            },
            onSettings: { [weak self] in
                self?.close()
                SettingsWindowController.shared.show(pane: .layout)
            }))
        let size = host.fittingSize

        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        effect.material = .menu
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.maskImage = SearchController.roundedMask(radius: 12)
        host.frame = effect.bounds
        host.autoresizingMask = [.width, .height]
        effect.addSubview(host)

        let barBottom = screen.frame.maxY - ScreenGeometry.menuBarHeight(screen)
        var x = anchor.maxX - size.width
        x = min(max(x, screen.frame.minX + 6), screen.frame.maxX - size.width - 6)
        let panel = NSPanel(contentRect: NSRect(x: x, y: barBottom - 5 - size.height, width: size.width, height: size.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.contentView = effect
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel.animator().alphaValue = 1 }
        self.panel = panel

        // Clicks elsewhere close the bar. On macOS 27 a click on our own icon also arrives here
        // (MenuBarAgent hosts it), so leave that one to the icon's toggle.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            let p = NSEvent.mouseLocation
            if let icon = MenuBarManager.shared.frame(of: MenuBarManager.shared.mainItem), icon.insetBy(dx: -2, dy: -2).contains(p) {
                return
            }
            self?.close()
        }
    }

    func close() {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        panel?.orderOut(nil)
        panel = nil
    }
}

private struct BarView: View {
    @ObservedObject var store = MenuBarItemStore.shared
    @ObservedObject var prefs = Prefs.shared
    @ObservedObject var permissions = Permissions.shared
    let onOpen: (MenuBarItem) -> Void
    let onMove: (MenuBarItem, ItemSection) -> Void
    let onSearch: () -> Void
    let onSettings: () -> Void

    /// Items that aren't drawn in the menu bar right now.
    private var offBar: [MenuBarItem] {
        let screenMinX = MenuBarManager.shared.mainItem.button?.window?.screen?.frame.minX ?? 0
        return store.items.filter { $0.isOverflowed || $0.frame.maxX < screenMinX }
    }

    private var groups: [(title: String, items: [MenuBarItem])] {
        let items = offBar
        var result: [(String, [MenuBarItem])] = [("Hidden", items.filter { $0.section == .hidden })]
        if prefs.alwaysHiddenEnabled { result.append(("Always Hidden", items.filter { $0.section == .alwaysHidden })) }
        result.append(("No room in the menu bar", items.filter { $0.section == .visible }))
        return result.filter { !$0.1.isEmpty }
    }

    private var width: CGFloat {
        let widest = groups.map(\.items.count).max() ?? 0
        return min(max(CGFloat(widest) * 44 + 20, 260), 560)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !permissions.accessibility {
                Label("Grant Accessibility in BaarTaar Settings to see your items here.", systemImage: "hand.raised.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if groups.isEmpty {
                Text("Nothing is hidden. ⌘-drag icons to the left of ‹ — or use Arrange — to tuck them away.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(groups, id: \.title) { group in
                if groups.count > 1 {
                    Text(group.title.uppercased())
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)
                }
                FlowLayout(spacing: 2) {
                    ForEach(group.items) { item in
                        BarItemButton(item: item, image: store.images[item.id],
                                      onOpen: { onOpen(item) }, onMove: { onMove(item, $0) })
                    }
                }
            }
            Divider()
            HStack(spacing: 12) {
                Text("Click to open · right-click for options")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(action: onSearch) { Image(systemName: "magnifyingglass") }
                    .help("Search the menu bar")
                Button(action: onSettings) { Image(systemName: "slider.horizontal.3") }
                    .help("Arrange items")
            }
            .buttonStyle(.borderless)
        }
        .padding(10)
        .frame(width: width, alignment: .leading)
    }
}

private struct BarItemButton: View {
    let item: MenuBarItem
    let image: NSImage?
    let onOpen: () -> Void
    let onMove: (ItemSection) -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onOpen) {
            ItemIcon(item: item, image: image, height: 22)
                .frame(minWidth: 26, minHeight: 26)
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 7).fill(hovering ? Color.primary.opacity(0.12) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(item.detail.map { "\(item.name) — \($0)" } ?? item.name)
        .contextMenu {
            Button("Open \(item.name)", action: onOpen)
            Divider()
            if item.section != .visible {
                Button("Keep in Menu Bar") { onMove(.visible) }
            }
            if item.section != .hidden {
                Button("Move to Hidden") { onMove(.hidden) }
            }
            if Prefs.shared.alwaysHiddenEnabled, item.section != .alwaysHidden {
                Button("Move to Always Hidden") { onMove(.alwaysHidden) }
            }
        }
    }
}
