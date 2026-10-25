import AppKit

/// `BaarTaar --diagnose` prints how the menu bar responds to each section state, then quits.
/// Useful when a macOS update changes how the menu bar lays out items.
enum Diagnostics {
    static var requested: Bool { CommandLine.arguments.contains("--diagnose") }

    static func run() {
        if let extra = ProcessInfo.processInfo.environment["BT_OVERFLOWVIEW"].flatMap(Double.init) {
            Task { @MainActor in
                let manager = MenuBarManager.shared
                manager.collapse()
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                dump("fitted")
                manager.setSpacerOvershootForDiagnostics(manager.hiddenDivider.length + extra)
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.finder" }?.activate()
                try? await Task.sleep(nanoseconds: 500_000_000)
                dump("overshoot +\(extra)")
                if let button = MenuBarItemStore.shared.scan().overflowButton {
                    await ItemMover.clickForDiagnostics(at: CGPoint(x: button.midX, y: button.midY))
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    dump("after clicking »")
                    for w in WindowInfo.list(onScreenOnly: true) where w.layer > 0 && w.layer < 1000 && w.frame.minY < 60 {
                        print("  window: \(w.owner) layer \(w.layer) \(NSStringFromRect(w.frame))")
                    }
                    await ItemMover.clickForDiagnostics(at: CGPoint(x: button.midX, y: button.midY))
                }
                manager.expand(all: true)
                try? await Task.sleep(nanoseconds: 800_000_000)
                NSApp.terminate(nil)
            }
            return
        }
        if let extras = ProcessInfo.processInfo.environment["BT_OVERSHOOT"] {
            let manager = MenuBarManager.shared
            manager.collapse()
            var steps = extras.split(separator: ",").compactMap { Double($0) }
            var base: CGFloat = 0
            Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { timer in
                if base == 0 {
                    base = manager.hiddenDivider.length
                    dump("fitted \(base)")
                } else {
                    dump("length \(manager.hiddenDivider.length)")
                }
                guard !steps.isEmpty else {
                    timer.invalidate()
                    manager.expand(all: true)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }
                    return
                }
                manager.setSpacerOvershootForDiagnostics(base + steps.removeFirst())
            }
            return
        }
        if let spec = ProcessInfo.processInfo.environment["BT_MOVETO"]?.split(separator: ":"), spec.count == 2,
           let section = ItemSection(rawValue: String(spec[1])) {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                let store = MenuBarItemStore.shared
                store.refresh(captureImages: false)
                if let item = store.items.first(where: { $0.name.localizedCaseInsensitiveContains(String(spec[0])) }) {
                    do {
                        try await ItemMover.move(item, to: section)
                        print("moved \(item.name) to \(section.rawValue)")
                    } catch {
                        print("failed: \(error.localizedDescription)")
                    }
                }
                NSApp.terminate(nil)
            }
            return
        }
        if let name = ProcessInfo.processInfo.environment["BT_ALONE"] {
            Task { @MainActor in
                let manager = MenuBarManager.shared
                let store = MenuBarItemStore.shared
                manager.collapse()
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                func onBar() -> [String] {
                    store.scan().items.filter { !$0.isOverflowed }.map { "\($0.name)@\(Int($0.frame.minX))" }
                }
                print("before: \(onBar())")
                guard let item = store.scan().items.first(where: { $0.name.localizedCaseInsensitiveContains(name) }) else {
                    print("no item matching \(name)")
                    NSApp.terminate(nil)
                    return
                }
                let started = Date()
                var done = false
                Task { @MainActor in
                    await ItemMover.open(item)
                    done = true
                }
                func menuOpen() -> Bool {
                    WindowInfo.list(onScreenOnly: true).contains { $0.pid == item.pid && $0.frame.height > 40 && $0.frame.minY < 60 }
                }
                while !menuOpen() && Date().timeIntervalSince(started) < 10 {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
                print(String(format: "menu opened after %.1fs", Date().timeIntervalSince(started)))
                try? await Task.sleep(nanoseconds: 300_000_000)
                print("while open: \(onBar())")
                for w in WindowInfo.list(onScreenOnly: true) where w.pid == item.pid && w.frame.height > 40 {
                    print("  menu window: \(NSStringFromRect(w.frame))")
                }
                for down in [true, false] {
                    CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: down)?.post(tap: .cghidEventTap)
                }
                let closed = Date()
                while !done && Date().timeIntervalSince(closed) < 10 {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
                try? await Task.sleep(nanoseconds: 300_000_000)
                print(String(format: "restored after %.1fs", Date().timeIntervalSince(closed)))
                print("after close: \(onBar()) — \(item.name) is \(store.scan().items.first { $0.id == item.id }?.section.rawValue ?? "?")")
                manager.expand(all: true)
                try? await Task.sleep(nanoseconds: 500_000_000)
                NSApp.terminate(nil)
            }
            return
        }
        if let name = ProcessInfo.processInfo.environment["BT_PRESS"] {
            Task { @MainActor in
                let manager = MenuBarManager.shared
                manager.collapse()
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                let scan = MenuBarItemStore.shared.scan()
                guard let item = scan.items.first(where: { $0.name.localizedCaseInsensitiveContains(name) }),
                      let element = scan.elements[item.id] else {
                    print("no pressable item matching \(name)")
                    NSApp.terminate(nil)
                    return
                }
                print("pressing \(item.name) overflowed=\(item.isOverflowed) frame=\(NSStringFromRect(item.frame)) result=\(AX.press(element))")
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                for w in WindowInfo.list(onScreenOnly: true) where w.layer >= 20 && w.layer < 1000 && w.frame.height > 30 {
                    print("  window: \(w.owner) layer \(w.layer) \(NSStringFromRect(w.frame))")
                }
                print("  real overflowButton: \(MenuBarItemStore.shared.scan().overflowButton.map(NSStringFromRect) ?? "none")")
                let after = MenuBarItemStore.shared.scan().items.first { $0.id == item.id }
                print("  item after press: overflowed=\(after?.isOverflowed ?? true) frame=\(after.map { NSStringFromRect($0.frame) } ?? "-")")
                if let esc = CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: true) { esc.post(tap: .cghidEventTap) }
                if let esc = CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: false) { esc.post(tap: .cghidEventTap) }
                try? await Task.sleep(nanoseconds: 600_000_000)
                manager.expand(all: true)
                try? await Task.sleep(nanoseconds: 500_000_000)
                NSApp.terminate(nil)
            }
            return
        }
        if let name = ProcessInfo.processInfo.environment["BT_MOVE"] {
            Task { @MainActor in await roundTrip(name) }
            return
        }
        let manager = MenuBarManager.shared
        let steps: [(String, () -> Void)] = [
            ("expandAll", { manager.expand(all: true) }),
            ("collapse", { manager.collapse() }),
            ("expand", { manager.expand() }),
            ("expandAll", { manager.expand(all: true) }),
            ("collapse", { manager.collapse() }),
        ]
        var index = 0
        // Long enough for the macOS 27 spacer to finish fitting. Each step is reported just
        // before the next one runs, because the on-screen sweep is slow.
        Timer.scheduledTimer(withTimeInterval: 3.5, repeats: true) { timer in
            if index > 0 { dump(steps[index - 1].0) }
            guard index < steps.count else {
                timer.invalidate()
                manager.expand(all: true)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }
                return
            }
            steps[index].1()
            index += 1
        }
    }

    /// `BT_MOVE=<name> BaarTaar --diagnose` moves an item to Visible and back with synthetic ⌘-drags.
    @MainActor
    private static func roundTrip(_ name: String) async {
        let store = MenuBarItemStore.shared
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        store.refresh(captureImages: false)
        guard let item = store.items.first(where: { $0.name.localizedCaseInsensitiveContains(name) }) else {
            print("no item matching \(name)")
            NSApp.terminate(nil)
            return
        }
        let original = item.section
        let target: ItemSection = original == .visible ? .hidden : .visible
        for (step, section) in [("there", target), ("back", original)] {
            do {
                try await ItemMover.move(item, to: section)
                store.refresh(captureImages: false)
                print("\(step): \(item.name) is now \(store.item(withID: item.id)?.section.rawValue ?? "?") (wanted \(section.rawValue))")
            } catch {
                print("\(step): failed — \(error.localizedDescription)")
            }
        }
        NSApp.terminate(nil)
    }

    private static func dump(_ step: String) {
        let m = MenuBarManager.shared
        print("== \(step) state=\(m.state) warning=\(m.orderWarning) ax=\(AX.trusted) menuBarAgent=\(MenuBarManager.usesMenuBarAgent)")
        for (name, item) in [("main", m.mainItem), ("hidden", m.hiddenDivider), ("always", m.alwaysHiddenDivider)] {
            print("  \(name): length=\(item?.length ?? -1) frame=\(m.cgFrame(of: item).map(NSStringFromRect) ?? "nil")")
        }
        if let agent = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first {
            print("  real overflowButton: \(AX.statusBar(pid: agent.processIdentifier).overflowButton.map(NSStringFromRect) ?? "none")")
        }
        let scan = MenuBarItemStore.shared.scan()
        print("  overflowButton: \(scan.overflowButton.map(NSStringFromRect) ?? "none")")
        for item in scan.items {
            print("  item: \(item.name) [\(item.section.rawValue)\(item.isOverflowed ? ", overflowed" : "")] \(NSStringFromRect(item.frame))")
        }
        print("  on screen: \(hitMap())")
        fflush(stdout)
    }

    /// What is actually under each point of the menu bar, left to right, by accessibility hit-testing.
    private static func hitMap() -> String {
        guard AX.trusted, let screen = MenuBarManager.shared.mainItem.button?.window?.screen else { return "?" }
        let system = AXUIElementCreateSystemWide()
        var runs: [(name: String, start: Int, end: Int)] = []
        var x = Int(screen.frame.minX) + 2
        while x < Int(screen.frame.maxX) {
            var element: AXUIElement?
            var name = "·"
            if AXUIElementCopyElementAtPosition(system, Float(x), 12, &element) == .success, let element {
                var pid: pid_t = 0
                AXUIElementGetPid(element, &pid)
                let app = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "?"
                let label = AX.label(element).components(separatedBy: ",")[0]
                let role = AX.string(element, kAXRoleAttribute) ?? ""
                name = role == kAXMenuBarItemRole && pid != getpid() && label.isEmpty ? app : (label.isEmpty ? "\(app):\(role)" : label)
                if pid == getpid() { name = "BaarTaar:\(label.prefix(12))" }
            }
            if let last = runs.last, last.name == name {
                runs[runs.count - 1].end = x
            } else {
                runs.append((name, x, x))
            }
            x += 3
        }
        return runs.filter { $0.end - $0.start >= 3 || $0.name != "·" }
            .map { "[\($0.start)-\($0.end) \($0.name)]" }
            .joined(separator: " ")
    }
}
