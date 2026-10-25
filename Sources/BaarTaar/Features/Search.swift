import AppKit
import SwiftUI

final class SearchModel: ObservableObject {
    @Published var query = "" { didSet { selection = 0 } }
    @Published var selection = 0
    /// Bumped once the panel is key, so the field can take focus.
    @Published var focusRequest = 0

    func results(from items: [MenuBarItem]) -> [MenuBarItem] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let order: [ItemSection] = [.hidden, .alwaysHidden, .visible]
        let sorted = items.sorted {
            (order.firstIndex(of: $0.section)!, $1.frame.minX) < (order.firstIndex(of: $1.section)!, $0.frame.minX)
        }
        guard !q.isEmpty else { return sorted }
        return sorted
            .compactMap { item -> (MenuBarItem, Int)? in
                let score = Self.score(q, in: "\(item.name) \(item.appName)".lowercased())
                return score > 0 ? (item, score) : nil
            }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
    }

    private static func score(_ query: String, in text: String) -> Int {
        if text.hasPrefix(query) { return 3 }
        if text.contains(query) { return 2 }
        var remaining = Substring(query)
        for ch in text where ch == remaining.first {
            remaining.removeFirst()
            if remaining.isEmpty { return 1 }
        }
        return 0
    }
}

private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// A Spotlight-style launcher for every menu bar item, including hidden ones.
final class SearchController: NSObject, NSWindowDelegate {
    static let shared = SearchController()

    private let model = SearchModel()
    private var panel: KeyPanel?
    private var keyMonitor: Any?
    /// The app that had focus before Search opened, to hand focus back to.
    private var previousApp: NSRunningApplication?

    func toggle() {
        panel == nil ? show() : close()
    }

    func show() {
        let store = MenuBarItemStore.shared
        store.refresh()
        model.query = ""
        model.selection = 0

        let size = NSSize(width: 560, height: 420)
        let panel = KeyPanel(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .modalPanel
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.delegate = self

        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.maskImage = Self.roundedMask(radius: 16)

        let host = NSHostingView(rootView: SearchView(
            model: model,
            onPick: { [weak self] item in self?.pick(item) }))
        host.frame = effect.bounds
        host.autoresizingMask = [.width, .height]
        effect.addSubview(host)
        panel.contentView = effect

        let screen = ScreenGeometry.screen(containing: NSEvent.mouseLocation) ?? NSScreen.main
        if let frame = screen?.frame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.maxY - frame.height * 0.2 - size.height))
        }
        // Typing only reaches the panel while BaarTaar is the active app.
        previousApp = NSWorkspace.shared.frontmostApplication.flatMap { $0 == .current ? nil : $0 }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
        DispatchQueue.main.async { self.model.focusRequest += 1 }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKey(event) == true ? nil : event
        }
    }

    func close() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        panel?.orderOut(nil)
        panel = nil
        previousApp?.activate()
        previousApp = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        close()
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard event.window === panel else { return false }
        let count = model.results(from: MenuBarItemStore.shared.items).count
        switch Int(event.keyCode) {
        case 125:  // ↓
            if count > 0 { model.selection = min(model.selection + 1, count - 1) }
        case 126:  // ↑
            model.selection = max(model.selection - 1, 0)
        case 36, 76:  // ↩, enter
            let results = model.results(from: MenuBarItemStore.shared.items)
            if results.indices.contains(model.selection) { pick(results[model.selection]) }
        case 53:  // esc
            close()
        default:
            return false
        }
        return true
    }

    private func pick(_ item: MenuBarItem) {
        close()
        Task { @MainActor in await ItemMover.open(item) }
    }

    static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

private struct SearchView: View {
    @ObservedObject var model: SearchModel
    @ObservedObject var store = MenuBarItemStore.shared
    @ObservedObject var permissions = Permissions.shared
    let onPick: (MenuBarItem) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        let results = model.results(from: store.items)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("Search the menu bar", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 22, weight: .regular))
                    .focused($focused)
            }
            .padding(.horizontal, 18)
            .frame(height: 60)

            Divider()

            if !permissions.accessibility {
                Label("Grant Accessibility access in BaarTaar Settings to open items from here.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .padding(10)
            }

            if results.isEmpty {
                Spacer()
                Text(store.items.isEmpty ? "No menu bar items found" : "No matches")
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, item in
                                SearchRow(item: item, image: store.images[item.id],
                                          selected: index == model.selection)
                                    .id(item.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture { onPick(item) }
                                    .onHover { if $0 { model.selection = index } }
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: model.selection) { _, selection in
                        if results.indices.contains(selection) { proxy.scrollTo(results[selection].id) }
                    }
                }
            }

            Divider()
            HStack(spacing: 16) {
                KeyHint(keys: "↑↓", text: "Navigate")
                KeyHint(keys: "↩", text: "Open")
                KeyHint(keys: "esc", text: "Close")
                Spacer()
                Text("\(store.items.count) items")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .frame(height: 34)
        }
        .defaultFocus($focused, true)
        .onAppear { focused = true }
        .onChange(of: model.focusRequest) { _, _ in focused = true }
    }
}

private struct SearchRow: View {
    let item: MenuBarItem
    let image: NSImage?
    let selected: Bool

    var body: some View {
        HStack(spacing: 12) {
            ItemIcon(item: item, image: image, height: 22)
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(.system(size: 14, weight: .medium))
                if let detail = item.detail {
                    Text(detail).font(.caption).foregroundStyle(selected ? .white.opacity(0.8) : .secondary)
                }
            }
            Spacer()
            Label(item.isOverflowed && item.section == .visible ? "In » overflow" : item.section.title,
                  systemImage: item.isOverflowed ? "chevron.right.2" : item.section.symbol)
                .font(.caption)
                .foregroundStyle(selected ? .white.opacity(0.85) : .secondary)
        }
        .padding(.horizontal, 10)
        .frame(height: 44)
        .foregroundStyle(selected ? .white : .primary)
        .background(RoundedRectangle(cornerRadius: 9).fill(selected ? Color.accentColor : .clear))
    }
}

private struct KeyHint: View {
    let keys: String
    let text: String

    var body: some View {
        HStack(spacing: 4) {
            Text(keys)
                .font(.caption.monospaced())
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).strokeBorder(.secondary.opacity(0.5)))
            Text(text)
        }
    }
}

/// A menu bar item as it looks in the menu bar, or the closest stand-in.
struct ItemIcon: View {
    let item: MenuBarItem
    let image: NSImage?
    var height: CGFloat = 18

    var body: some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(height: height)
                .clipShape(RoundedRectangle(cornerRadius: 4))
        } else if let symbol = item.systemSymbol {
            Image(systemName: symbol)
                .font(.system(size: height * 0.7, weight: .medium))
                .frame(width: height * 1.2, height: height)
        } else if let icon = item.appIcon {
            Image(nsImage: icon)
                .resizable()
                .frame(width: height, height: height)
        } else {
            Image(systemName: "app.dashed")
                .frame(width: height, height: height)
        }
    }
}
