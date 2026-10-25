import Combine
import SwiftUI

struct LayoutPane: View {
    @ObservedObject var store = MenuBarItemStore.shared
    @ObservedObject var permissions = Permissions.shared
    @ObservedObject var prefs = Prefs.shared
    @State private var moving: String?
    @State private var errorMessage: String?

    private let ticker = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    private var sections: [ItemSection] {
        prefs.alwaysHiddenEnabled ? ItemSection.allCases : [.visible, .hidden]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Menu Bar Layout").font(.title2.weight(.semibold))
                        Text("Drag items between sections. Click a pin to keep an item visible; right-click for more.")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        store.clearImages()
                        store.refresh()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }

                if !permissions.accessibility {
                    Banner(symbol: "hand.raised.fill",
                           text: "Grant Accessibility access so BaarTaar can move items for you and show their names.",
                           actionTitle: "Grant Access") { permissions.requestAccessibility() }
                }
                if !permissions.screenRecording && prefs.useRealIcons {
                    Banner(symbol: "photo", text: "Grant Screen Recording access to see each item's real icon instead of its app icon.",
                           tint: .blue, actionTitle: "Grant Access") { permissions.requestScreenRecording() }
                }
                if let errorMessage {
                    Banner(symbol: "exclamationmark.triangle.fill", text: errorMessage, tint: .red,
                           actionTitle: "Dismiss") { self.errorMessage = nil }
                }

                ForEach(sections) { section in
                    SectionBox(section: section,
                               items: store.items.filter { $0.section == section },
                               images: store.images,
                               moving: moving,
                               onMove: move,
                               onOpen: open)
                }
            }
            .padding(24)
        }
        .onAppear { store.refresh() }
        .onReceive(ticker) { _ in if moving == nil { store.refresh() } }
    }

    private func move(_ id: String, to section: ItemSection) {
        guard moving == nil, let item = store.item(withID: id), item.section != section else { return }
        moving = id
        errorMessage = nil
        Task { @MainActor in
            do {
                try await ItemMover.move(item, to: section)
            } catch {
                errorMessage = error.localizedDescription
            }
            moving = nil
            store.refresh()
            // Bring the settings window back to the front after the synthetic drag.
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func open(_ item: MenuBarItem) {
        Task { @MainActor in await ItemMover.open(item) }
    }
}

private struct SectionBox: View {
    let section: ItemSection
    let items: [MenuBarItem]
    let images: [String: NSImage]
    let moving: String?
    let onMove: (String, ItemSection) -> Void
    let onOpen: (MenuBarItem) -> Void
    @State private var targeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: section.symbol).foregroundStyle(Color.accentColor)
                Text(section.title).font(.headline)
                Text("\(items.count)")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(.quaternary))
                Spacer()
                Text(section.subtitle).font(.caption).foregroundStyle(.secondary)
            }

            Group {
                if items.isEmpty {
                    Text("Drop items here")
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                } else {
                    FlowLayout(spacing: 8) {
                        ForEach(items) { item in
                            ItemChip(item: item, image: images[item.id], busy: moving == item.id)
                                .draggable(item.id) {
                                    ItemChip(item: item, image: images[item.id], busy: false)
                                }
                                .overlay(alignment: .topTrailing) {
                                    if section != .visible {
                                        Button { onMove(item.id, .visible) } label: {
                                            Image(systemName: "pin.circle.fill")
                                                .symbolRenderingMode(.palette)
                                                .foregroundStyle(.white, Color.accentColor)
                                        }
                                        .buttonStyle(.plain)
                                        .help("Keep \(item.name) visible in the menu bar")
                                        .offset(x: 5, y: -5)
                                    }
                                }
                                .contextMenu {
                                    Button("Open") { onOpen(item) }
                                    if section != .visible {
                                        Button("Keep Visible") { onMove(item.id, .visible) }
                                    }
                                    Divider()
                                    ForEach(ItemSection.allCases.filter { $0 != section }) { target in
                                        if target != .alwaysHidden || Prefs.shared.alwaysHiddenEnabled {
                                            Button("Move to \(target.title)") { onMove(item.id, target) }
                                        }
                                    }
                                }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(targeted ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04)))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(targeted ? Color.accentColor : Color.primary.opacity(0.08),
                                  style: StrokeStyle(lineWidth: targeted ? 2 : 1, dash: targeted ? [6, 4] : [])))
            .dropDestination(for: String.self) { ids, _ in
                guard let id = ids.first else { return false }
                onMove(id, section)
                return true
            } isTargeted: { targeted = $0 }
        }
    }
}

private struct ItemChip: View {
    let item: MenuBarItem
    let image: NSImage?
    let busy: Bool

    var body: some View {
        HStack(spacing: 7) {
            ItemIcon(item: item, image: image)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.name).lineLimit(1)
                if let detail = item.detail {
                    Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if busy {
                ProgressView().controlSize(.small)
            } else if item.isOverflowed {
                Image(systemName: "chevron.right.2").font(.caption2).foregroundStyle(.secondary)
                    .help("Currently tucked behind macOS's » overflow")
            } else if !item.isMovable {
                Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary)
                    .help("macOS keeps this item in place")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9).fill(.background))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.1)))
        .shadow(color: .black.opacity(0.06), radius: 1, y: 1)
        .opacity(busy ? 0.6 : 1)
    }
}
