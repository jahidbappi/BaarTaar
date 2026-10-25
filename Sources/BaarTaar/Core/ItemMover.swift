import AppKit
import Carbon.HIToolbox

/// Moves and opens menu bar items by synthesising the same input a person would use.
enum ItemMover {
    enum MoveError: LocalizedError {
        case noPermission, notMovable, notFound, noRoom, failed

        var errorDescription: String? {
            switch self {
            case .noPermission: "BaarTaar needs Accessibility access to move items. Grant it in Permissions."
            case .notMovable: "macOS doesn't allow this item to be moved."
            case .notFound: "That item is no longer in the menu bar."
            case .noRoom: "That item is tucked behind macOS's » overflow because the menu bar is full. Make room (quit an app or tighten spacing in Appearance), then try again."
            case .failed: "The item didn't move. There may not be enough room in the menu bar — try again or ⌘-drag it yourself."
            }
        }
    }

    /// ⌘-drags an item across BaarTaar's dividers into `target`.
    @MainActor
    static func move(_ item: MenuBarItem, to target: ItemSection) async throws {
        guard AX.trusted else { throw MoveError.noPermission }
        guard item.isMovable else { throw MoveError.notMovable }
        let manager = MenuBarManager.shared
        let store = MenuBarItemStore.shared

        manager.holdCount += 1
        defer { manager.holdCount -= 1 }
        try await Task.sleep(nanoseconds: 400_000_000)

        for _ in 0..<3 {
            let scan = store.scan()
            store.publish(scan)
            guard let current = scan.items.first(where: { $0.id == item.id }) else { throw MoveError.notFound }
            if current.section == target { return }
            if current.isOverflowed { throw MoveError.noRoom }
            guard let destination = manager.dropPoint(for: target) else { throw MoveError.failed }
            await drag(from: CGPoint(x: current.frame.midX, y: current.frame.midY), to: destination)
            try await Task.sleep(nanoseconds: 350_000_000)
        }
        let scan = store.scan()
        store.publish(scan)
        if scan.items.first(where: { $0.id == item.id })?.section != target { throw MoveError.failed }
    }

    /// Opens a hidden item the way Bartender does: only that item appears in the menu bar, beside
    /// the BaarTaar icon, while its menu is open; then it goes back where it was.
    @MainActor
    static func open(_ item: MenuBarItem) async {
        let manager = MenuBarManager.shared
        let store = MenuBarItemStore.shared
        guard AX.trusted, !isShowingAlone else { return }
        guard item.section != .visible, item.isMovable, MenuBarManager.usesMenuBarAgent else {
            await openInPlace(item)
            return
        }
        isShowingAlone = true
        defer { isShowingAlone = false }

        // 1. Move it to the visible side (revealing everything for a moment, since only on-screen
        //    items can be dragged).
        do {
            try await move(item, to: .visible)
        } catch {
            // No room even with everything shown: open it from where it is.
            manager.collapse()
            await openInPlace(item)
            return
        }

        // 2. Hide everything else again; only this item stays beside the icon.
        manager.collapse()
        await manager.waitUntilSettled()
        try? await Task.sleep(nanoseconds: 100_000_000)
        let scan = store.scan()
        store.publish(scan)
        if let element = scan.elements[item.id] {
            AX.press(element)
        } else if let current = scan.items.first(where: { $0.id == item.id }) {
            await click(at: CGPoint(x: current.frame.midX, y: current.frame.midY))
        }

        // 3. Once its menu closes, put it back in its section.
        await waitForMenuToClose(of: item)
        try? await move(item, to: item.section)
        if manager.state != .collapsed { manager.collapse() }
        store.refresh(captureImages: false)
    }

    private static var isShowingAlone = false
    private static var dragging = false

    /// True while BaarTaar is driving the mouse or showing an item on its own.
    static var isBusy: Bool { dragging || isShowingAlone }

    /// Presses an item without moving it. Hidden items still open; their menu appears near "»".
    @MainActor
    private static func openInPlace(_ item: MenuBarItem) async {
        let store = MenuBarItemStore.shared
        let scan = store.scan()
        let current = scan.items.first(where: { $0.id == item.id }) ?? item
        if let element = scan.elements[current.id], AX.press(element) { return }
        if !current.isOverflowed { await click(at: CGPoint(x: current.frame.midX, y: current.frame.midY)) }
    }

    /// Waits until the item's menu or popover has opened and closed again (or never opened).
    @MainActor
    private static func waitForMenuToClose(of item: MenuBarItem) async {
        let barHeight = NSStatusBar.system.thickness
        func isOpen() -> Bool {
            WindowInfo.list(onScreenOnly: true).contains { w in
                w.pid != getpid() && w.frame.height > 40 && (
                    w.layer == WindowInfo.popUpMenuLayer
                        || (w.pid == item.pid && w.layer > 0 && w.frame.minY <= barHeight + 12))
            }
        }
        var sawOpen = false
        var closedTicks = 0
        let start = Date()
        while Date().timeIntervalSince(start) < 300 {
            try? await Task.sleep(nanoseconds: 300_000_000)
            if isOpen() {
                sawOpen = true
                closedTicks = 0
            } else {
                closedTicks += 1
                // Give a menu a couple of seconds to appear before assuming it never will.
                if (sawOpen && closedTicks >= 2) || (!sawOpen && closedTicks >= 8) { return }
            }
        }
    }

    // MARK: - Synthetic input

    private static let source = CGEventSource(stateID: .combinedSessionState)

    private static func postMouse(_ type: CGEventType, _ point: CGPoint, command: Bool) {
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
        else { return }
        if command { event.flags = .maskCommand }
        event.post(tap: .cghidEventTap)
    }

    private static func postCommandKey(down: Bool) {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Command), keyDown: down)
        else { return }
        event.flags = down ? .maskCommand : []
        event.post(tap: .cghidEventTap)
    }

    private static func pause(_ ms: UInt64) async {
        try? await Task.sleep(nanoseconds: ms * 1_000_000)
    }

    @MainActor
    private static func drag(from start: CGPoint, to end: CGPoint) async {
        dragging = true
        defer { dragging = false }
        let saved = CGEvent(source: nil)?.location ?? start
        postCommandKey(down: true)
        await pause(30)
        postMouse(.mouseMoved, start, command: true)
        await pause(40)
        postMouse(.leftMouseDown, start, command: true)
        await pause(160)
        let steps = 16
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let p = CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
            postMouse(.leftMouseDragged, p, command: true)
            await pause(18)
        }
        await pause(90)
        postMouse(.leftMouseUp, end, command: true)
        await pause(60)
        postCommandKey(down: false)
        await pause(60)
        CGWarpMouseCursorPosition(saved)
        postMouse(.mouseMoved, saved, command: false)
    }

    @MainActor
    static func clickForDiagnostics(at point: CGPoint) async { await click(at: point) }

    @MainActor
    private static func click(at point: CGPoint) async {
        let saved = CGEvent(source: nil)?.location ?? point
        postMouse(.mouseMoved, point, command: false)
        await pause(40)
        postMouse(.leftMouseDown, point, command: false)
        await pause(50)
        postMouse(.leftMouseUp, point, command: false)
        await pause(80)
        CGWarpMouseCursorPosition(saved)
    }
}
