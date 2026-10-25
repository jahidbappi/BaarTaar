import AppKit
import Combine

extension Notification.Name {
    static let menuBarStateChanged = Notification.Name("BaarTaarMenuBarStateChanged")
}

/// Owns BaarTaar's three status items and decides which menu bar sections are on screen.
///
/// Layout, left to right:
///   [always hidden] ‹ [hidden] ‹ [visible] (BaarTaar icon)
///
/// A divider hides everything to its left by growing:
/// - Up to macOS 26 it grows to 10 000pt, pushing those items off the screen.
/// - From macOS 27, MenuBarAgent lays out the menu bar and overflows the leftmost items behind its
///   own "»" button when space runs out. The divider becomes a spacer sized to exactly fill the space
///   those items used, so MenuBarAgent overflows them. Too wide and MenuBarAgent mislays the spacer
///   itself, so its length is fitted against the live layout.
final class MenuBarManager: NSObject, ObservableObject {
    enum State { case collapsed, expanded, expandedAll }

    static let shared = MenuBarManager()
    static let legacyCollapsedLength: CGFloat = 10_000
    static let usesMenuBarAgent = !NSRunningApplication.runningApplications(
        withBundleIdentifier: "com.apple.MenuBarAgent").isEmpty

    @Published private(set) var state: State = .expanded
    @Published private(set) var orderWarning = false

    private(set) var mainItem: NSStatusItem!
    private(set) var hiddenDivider: NSStatusItem!
    private(set) var alwaysHiddenDivider: NSStatusItem!

    var onOpenSettings: (() -> Void)?
    var onOpenSearch: (() -> Void)?

    /// While positive, every section is shown with visible dividers and auto-hide is paused.
    var holdCount = 0 { didSet { applyLayout() } }

    private let prefs = Prefs.shared
    private var cancellables = Set<AnyCancellable>()
    private var monitors: [Any] = []
    private var rehideTimer: Timer?
    private var hoverTimer: Timer?
    private var hoverStart: Date?
    private var lastActivity = Date()
    private var lastScrollToggle = Date.distantPast
    private var menuEdgeCache: (time: Date, pid: pid_t, x: CGFloat?) = (.distantPast, 0, nil)

    // Spacer fitting (macOS 27+).
    private var fittedLength: [ObjectIdentifier: CGFloat] = [:]
    private var anchor: [ObjectIdentifier: CGFloat] = [:]
    private var fitTask: Task<Void, Never>?
    private var fitCheckTimer: Timer?

    // MARK: - Setup

    func setup() {
        let firstLaunch = !prefs.hasLaunchedBefore
        // Start BaarTaar's items at the trailing end, next to Control Center, where they never overflow.
        let positions = ["BaarTaar.Main": 10.0, "BaarTaar.Hidden": 20.0, "BaarTaar.AlwaysHidden": 30.0]
        for (name, position) in positions where UserDefaults.standard.object(forKey: "NSStatusItem Preferred Position \(name)") == nil {
            UserDefaults.standard.set(position, forKey: "NSStatusItem Preferred Position \(name)")
        }

        let bar = NSStatusBar.system
        // Newer items are placed further left, so create them right-to-left.
        mainItem = bar.statusItem(withLength: NSStatusItem.variableLength)
        mainItem.autosaveName = "BaarTaar.Main"
        hiddenDivider = bar.statusItem(withLength: NSStatusItem.variableLength)
        hiddenDivider.autosaveName = "BaarTaar.Hidden"
        alwaysHiddenDivider = bar.statusItem(withLength: NSStatusItem.variableLength)
        alwaysHiddenDivider.autosaveName = "BaarTaar.AlwaysHidden"

        for item in [mainItem!, hiddenDivider!, alwaysHiddenDivider!] {
            item.behavior = []
            item.isVisible = true
            item.button?.target = self
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            item.button?.imagePosition = .imageOnly
        }
        mainItem.button?.action = #selector(mainClicked)
        mainItem.button?.toolTip = "BaarTaar — click to show or hide, ⌥-click for everything"
        hiddenDivider.button?.action = #selector(dividerClicked)
        hiddenDivider.button?.toolTip = "Items left of this divider are hidden"
        alwaysHiddenDivider.button?.action = #selector(dividerClicked)
        alwaysHiddenDivider.button?.toolTip = "Items left of this divider are always hidden"
        alwaysHiddenDivider.button?.alphaValue = 0.55
        alwaysHiddenDivider.isVisible = prefs.alwaysHiddenEnabled

        applyLayout()
        installMonitors()

        prefs.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.prefsChanged() }
            .store(in: &cancellables)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .sink { [weak self] _ in
                guard let self, !self.userArranging else { return }
                self.scheduleFit(after: 0.3)
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in
                self?.fittedLength = [:]
                self?.cleanLength = nil
                self?.mainAnchorX = nil
                self?.scheduleFit(after: 0.5)
            }
            .store(in: &cancellables)

        // On first launch, leave everything showing until the user has arranged their items.
        // Capture how items look while they're still on screen, for the BaarTaar Bar.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MenuBarItemStore.shared.refresh() }
        if !firstLaunch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in self?.collapse() }
        }
    }

    private func prefsChanged() {
        if alwaysHiddenDivider.isVisible != prefs.alwaysHiddenEnabled {
            // macOS forgets a hidden item's position; without one it lands far left, inside the overflow.
            let key = "NSStatusItem Preferred Position BaarTaar.AlwaysHidden"
            if prefs.alwaysHiddenEnabled, UserDefaults.standard.object(forKey: key) == nil {
                UserDefaults.standard.set(30.0, forKey: key)
            }
            alwaysHiddenDivider.isVisible = prefs.alwaysHiddenEnabled
            if !prefs.alwaysHiddenEnabled && state == .expandedAll { state = .expanded }
            applyLayout()
        } else if prefs.dividerStyle != appliedDividerStyle || prefs.iconStyle != appliedIconStyle {
            applyLayout()
        }
        updateTimers()
    }

    // MARK: - State

    func collapse() {
        guard holdCount == 0 else { return }
        guard orderIsValid() else {
            if ProcessInfo.processInfo.environment["BT_TRACE"] != nil { print("TRACE collapse refused: order") }
            orderWarning = true
            NSSound.beep()
            return
        }
        orderWarning = false
        setState(.collapsed)
    }

    func expand(all: Bool = false) {
        setState(all && prefs.alwaysHiddenEnabled ? .expandedAll : .expanded)
    }

    func toggle() {
        state == .collapsed ? expand() : collapse()
    }

    func toggleAlwaysHidden() {
        state == .expandedAll ? collapse() : expand(all: true)
    }

    /// Restarts the auto-hide countdown.
    func noteActivity() { lastActivity = Date() }

    private func setState(_ new: State) {
        if ProcessInfo.processInfo.environment["BT_TRACE"] != nil {
            print("TRACE setState \(state) -> \(new) from \(Thread.callStackSymbols.dropFirst(2).prefix(2).map { $0.split(separator: " ").dropFirst(3).prefix(1).joined() })")
        }
        guard new != state else { return }
        state = new
        lastActivity = Date()
        applyLayout()
        updateTimers()
        NotificationCenter.default.post(name: .menuBarStateChanged, object: self)
        if new == .collapsed {
            mainAnchorX = nil
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { MenuBarItemStore.shared.refresh() }
        }
    }

    private var appliedDividerStyle: DividerStyle?
    private var appliedIconStyle: IconStyle?

    private func applyLayout() {
        guard let mainItem else { return }
        let effective: State = holdCount > 0 ? .expandedAll : state
        configure(hiddenDivider, open: effective != .collapsed, secondary: false)
        configure(alwaysHiddenDivider, open: effective == .expandedAll || !prefs.alwaysHiddenEnabled, secondary: true)
        mainItem.button?.image = Self.symbol(prefs.iconStyle.symbolName(expanded: effective != .collapsed))
        appliedDividerStyle = prefs.dividerStyle
        appliedIconStyle = prefs.iconStyle
        scheduleFit(after: 0.05)
    }

    private func configure(_ divider: NSStatusItem, open: Bool, secondary: Bool) {
        guard open else {
            divider.button?.image = nil
            if Self.usesMenuBarAgent {
                if divider === alwaysHiddenDivider, state == .collapsed {
                    // The hidden spacer already covers everything to its left.
                    divider.length = 0
                } else if let length = fittedLength[ObjectIdentifier(divider)] {
                    // Grow from the last good fit; `fit` corrects it against the live layout.
                    divider.length = length
                }
            } else {
                divider.length = Self.legacyCollapsedLength
            }
            return
        }
        // Dividers must have width while items are being dragged across them.
        let style = prefs.dividerStyle == .none && holdCount > 0 ? .chevron : prefs.dividerStyle
        divider.button?.image = Self.dividerImage(style, secondary: secondary)
        divider.length = style == .none ? 0 : NSStatusItem.variableLength
    }

    /// The BaarTaar icon must sit right of the hidden divider, which must sit right of the always-hidden one.
    private func orderIsValid() -> Bool {
        guard let main = frame(of: mainItem), let hidden = frame(of: hiddenDivider) else { return true }
        if hidden.midX > main.midX { return false }
        if prefs.alwaysHiddenEnabled, let always = frame(of: alwaysHiddenDivider), always.midX > hidden.midX {
            return false
        }
        return true
    }

    // MARK: - Spacer fitting (macOS 27+)

    /// The divider currently acting as a spacer, if any.
    private var activeSpacer: NSStatusItem? {
        guard Self.usesMenuBarAgent, holdCount == 0 else { return nil }
        switch state {
        case .collapsed: return hiddenDivider
        case .expanded: return prefs.alwaysHiddenEnabled ? alwaysHiddenDivider : nil
        case .expandedAll: return nil
        }
    }

    private func scheduleFit(after delay: Double) {
        fitTask?.cancel()
        guard let spacer = activeSpacer else {
            fitCheckTimer?.invalidate()
            fitCheckTimer = nil
            return
        }
        fitTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            await self.fit(spacer)
        }
        if fitCheckTimer == nil {
            // Items come and go and change width; keep the spacer honest.
            fitCheckTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
                guard let self, self.fitTask == nil, !self.userArranging, NSEvent.pressedMouseButtons == 0,
                      let spacer = self.activeSpacer else { return }
                if !self.spacerIsSettled(spacer) { self.scheduleFit(after: 0) }
            }
        }
    }

    /// Items macOS keeps on screen no matter what (e.g. the camera/mic indicator); learned while fitting.
    private var pinnedItemIDs: Set<String> = []

    /// Whether the spacer is really drawn where its frame says. When MenuBarAgent overflows the
    /// spacer itself its frame goes stale, but the "»" button then jumps to the right of it.
    private func spacerIsPlaced(frame f: CGRect, length: CGFloat, anchor: CGFloat, overflowButton: CGRect?) -> Bool {
        guard abs(f.maxX - anchor) <= 4, f.width >= length - 2 else { return false }
        return overflowButton.map { $0.maxX <= f.minX + 2 } ?? true
    }

    private func leftovers(in scan: MenuBarItemStore.Scan, leftOf f: CGRect) -> [MenuBarItem] {
        scan.items.filter {
            !$0.isOverflowed && $0.frame.maxX <= f.minX + 1 && !pinnedItemIDs.contains($0.id) && !Self.isSystemPinned($0)
        }
    }

    /// Collapsing the hidden section overshoots the spacer so MenuBarAgent overflows it too,
    /// leaving no blank gap in the menu bar.
    private var wantsCleanCollapse: Bool { state == .collapsed && holdCount == 0 }
    private var cleanLength: CGFloat?
    /// Items right of the spacer when it last fitted — the ones meant to stay visible.
    private var visibleSectionIDs: Set<String> = []

    /// The camera/microphone indicator can't be hidden by anyone.
    static func isSystemPinned(_ item: MenuBarItem) -> Bool {
        item.identifier == "com.apple.menuextra.audiovideo"
    }
    private var mainAnchorX: CGFloat?

    /// Clean: the spacer has gone into "»" along with everything left of it, and our icon hasn't moved.
    /// Clean: MenuBarAgent has swallowed the spacer into "»" (taking everything left of it along),
    /// and our icon hasn't moved. Judged from BaarTaar's own frames, so it works without Accessibility:
    /// a swallowed spacer's frame no longer lines up with where it was placed.
    private func isClean(spacer: NSStatusItem, overflowButton: CGRect?) -> Bool {
        guard let f = cgFrame(of: spacer), let main = cgFrame(of: mainItem) else { return false }
        if let mainAnchorX, abs(main.maxX - mainAnchorX) > 4 { return false }
        if let button = overflowButton { return button.maxX > f.minX + 2 }
        guard let placedAt = anchor[ObjectIdentifier(spacer)] else { return false }
        return abs(f.maxX - placedAt) > 4
    }

    @MainActor
    private func overshoot(_ spacer: NSStatusItem, from placed: CGFloat) async -> Bool {
        let store = MenuBarItemStore.shared
        var length = cleanLength ?? placed + 40
        // Far too wide and MenuBarAgent mislays the spacer instead of overflowing it, so stay close.
        for _ in 0..<8 {
            if Task.isCancelled || activeSpacer !== spacer { return false }
            spacer.length = length
            try? await Task.sleep(nanoseconds: 150_000_000)
            if Task.isCancelled || activeSpacer !== spacer { return false }
            let scan = store.scan()
            if ProcessInfo.processInfo.environment["BT_TRACE"] != nil {
                print("TRACE overshoot length=\(length) frame=\(String(describing: cgFrame(of: spacer))) main=\(String(describing: cgFrame(of: mainItem))) anchor=\(String(describing: anchor[ObjectIdentifier(spacer)]))")
            }
            if isClean(spacer: spacer, overflowButton: scan.overflowButton) {
                cleanLength = length
                store.publish(scan)
                return true
            }
            if let main = cgFrame(of: mainItem), let mainAnchorX, abs(main.maxX - mainAnchorX) > 4 {
                length -= 25
            } else {
                length += 40
            }
            if length > placed + 240 || length < placed { break }
        }
        cleanLength = nil
        return false
    }

    private func spacerIsSettled(_ spacer: NSStatusItem) -> Bool {
        guard AX.trusted, let f = cgFrame(of: spacer) else { return true }
        let id = ObjectIdentifier(spacer)
        let scan = MenuBarItemStore.shared.scan()
        if wantsCleanCollapse && spacer === hiddenDivider && cleanLength != nil {
            return isClean(spacer: spacer, overflowButton: scan.overflowButton)
        }
        // Items to the right may legitimately shift the spacer; follow them as long as it's on screen.
        guard spacerIsPlaced(frame: f, length: max(0, spacer.length), anchor: f.maxX, overflowButton: scan.overflowButton)
        else { return false }
        anchor[id] = f.maxX
        return leftovers(in: scan, leftOf: f).isEmpty
    }

    /// Grows the spacer until every item left of it has overflowed, without MenuBarAgent overflowing
    /// the spacer itself. Brackets the answer and bisects when it overshoots.
    @MainActor
    private func fit(_ spacer: NSStatusItem) async {
        defer { fitTask = nil }
        let id = ObjectIdentifier(spacer)
        let store = MenuBarItemStore.shared
        guard let initial = cgFrame(of: spacer) else { return }
        let clean = wantsCleanCollapse && spacer === hiddenDivider
        if clean {
            if spacer.length < 0 || mainAnchorX == nil { mainAnchorX = cgFrame(of: mainItem)?.maxX }
            // Fast path: the last clean width usually still works.
            if let cached = cleanLength {
                // An item may have joined or left the visible side, so try a little wider too.
                for length in [cached, cached + 50, cached + 100] {
                    spacer.length = length
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    if Task.isCancelled || activeSpacer !== spacer { return }
                    if isClean(spacer: spacer, overflowButton: store.scan().overflowButton) {
                        cleanLength = length
                        return
                    }
                }
                spacer.length = fittedLength[id] ?? initial.width
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
        }
        guard var start = cgFrame(of: spacer) else { return }
        // The spacer's right edge moves when items join or leave the visible side, so only trust
        // it while the spacer is really on screen; otherwise measure it at its natural width.
        let button = store.scan().overflowButton
        if spacer.length >= 0, !(spacerIsPlaced(frame: start, length: spacer.length, anchor: start.maxX, overflowButton: button)) {
            spacer.length = NSStatusItem.variableLength
            try? await Task.sleep(nanoseconds: 150_000_000)
            if Task.isCancelled || activeSpacer !== spacer { return }
            guard let natural = cgFrame(of: spacer) else { return }
            start = natural
        }
        let trackedAnchor = start.maxX
        var length = spacer.length < 0 ? (fittedLength[id] ?? start.width) : spacer.length
        var low: CGFloat = 0
        var high: CGFloat?
        var lastLeftovers: [MenuBarItem] = []

        for _ in 0..<16 {
            if Task.isCancelled || activeSpacer !== spacer { return }
            spacer.length = length
            try? await Task.sleep(nanoseconds: 120_000_000)
            if Task.isCancelled || activeSpacer !== spacer { return }
            guard let f = cgFrame(of: spacer) else { return }

            let scan = store.scan()
            if ProcessInfo.processInfo.environment["BT_TRACE"] != nil {
                print("TRACE fit length=\(length) frame=\(NSStringFromRect(f)) anchor=\(trackedAnchor) low=\(low) high=\(String(describing: high)) button=\(String(describing: scan.overflowButton))")
            }
            if spacerIsPlaced(frame: f, length: length, anchor: trackedAnchor, overflowButton: scan.overflowButton) {
                // Without Accessibility we can't see other items, so fill all the space we can.
                let remaining = AX.trusted ? leftovers(in: scan, leftOf: f) : nil
                if remaining?.isEmpty == true {
                    fittedLength[id] = length
                    anchor[id] = f.maxX
                    store.publish(scan)
                    visibleSectionIDs = Set(scan.items.filter { !$0.isOverflowed && $0.frame.minX >= f.maxX - 1 }.map(\.id))
                    if clean, await overshoot(spacer, from: length) { return }
                    if clean, activeSpacer === spacer { spacer.length = length }
                    return
                }
                low = length
                lastLeftovers = remaining ?? []
                let needed = remaining.map { $0.reduce(0) { $0 + $1.frame.width + 6 } } ?? 48
                length = high.map { min(length + needed, (length + $0) / 2) } ?? length + needed
            } else {
                high = length
                length = (low + length) / 2
            }
            if let high, high - low < 3 { break }
        }
        // Whatever still shows at the widest workable size is pinned by macOS; stop chasing it.
        pinnedItemIDs.formUnion(lastLeftovers.map(\.id))
        spacer.length = max(low, 1)
        fittedLength[id] = max(low, 1)
        anchor[id] = trackedAnchor
        if clean, low > 1 {
            try? await Task.sleep(nanoseconds: 120_000_000)
            if !(await overshoot(spacer, from: low)), activeSpacer === spacer { spacer.length = low }
        }
    }

    /// Waits for the menu bar to finish settling after a state change.
    @MainActor
    func waitUntilSettled() async {
        try? await Task.sleep(nanoseconds: 80_000_000)
        await fitTask?.value
    }

    func setSpacerOvershootForDiagnostics(_ length: CGFloat) {
        fitTask?.cancel()
        fitCheckTimer?.invalidate()
        fitCheckTimer = nil
        hiddenDivider.length = length
    }

    // MARK: - Geometry

    func frame(of item: NSStatusItem?) -> NSRect? {
        item?.button?.window?.frame
    }

    func cgFrame(of item: NSStatusItem?) -> CGRect? {
        frame(of: item).map(ScreenGeometry.cgRect)
    }

    /// Where to release a ⌘-drag so the item lands in `section` (top-left coordinates).
    func dropPoint(for section: ItemSection) -> CGPoint? {
        switch section {
        case .visible:
            return cgFrame(of: hiddenDivider).map { CGPoint(x: $0.maxX - 1, y: $0.midY) }
        case .hidden:
            return cgFrame(of: hiddenDivider).map { CGPoint(x: $0.minX + 1, y: $0.midY) }
        case .alwaysHidden:
            return cgFrame(of: alwaysHiddenDivider).map { CGPoint(x: $0.minX + 1, y: $0.midY) }
        }
    }

    /// Right edge of the frontmost app's menus, in global x. Needs Accessibility.
    func appMenuRightEdge() -> CGFloat? {
        guard AX.trusted, let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        if menuEdgeCache.pid == pid, Date().timeIntervalSince(menuEdgeCache.time) < 1 { return menuEdgeCache.x }
        let x = AX.menuBarRightEdge(pid: pid)
        menuEdgeCache = (Date(), pid, x)
        return x
    }

    private var anchorScreen: NSScreen? { mainItem.button?.window?.screen }

    /// Left edge of the status-item area: past the app menus and macOS's overflow button.
    private func statusAreaStart() -> CGFloat? {
        let overflow = MenuBarItemStore.shared.lastScan.overflowButton?.maxX
        switch (appMenuRightEdge(), overflow) {
        case let (menus?, overflow?): return max(menus, overflow)
        case let (menus, overflow): return menus ?? overflow
        }
    }

    /// The stretch of menu bar between the app menus and the first visible status item.
    private func isInEmptyMenuBarArea(_ p: NSPoint) -> Bool {
        guard ScreenGeometry.isInMenuBar(p), let screen = anchorScreen,
              p.x >= screen.frame.minX, p.x <= screen.frame.maxX,
              let hidden = frame(of: hiddenDivider), let main = frame(of: mainItem)
        else { return false }
        let right = state == .collapsed ? hidden.maxX : min(hidden.minX, main.minX)
        let left = statusAreaStart() ?? screen.frame.midX
        return p.x > left + 4 && p.x < right - 2
    }

    private func isOverStatusItems(_ p: NSPoint) -> Bool {
        guard ScreenGeometry.isInMenuBar(p) else { return false }
        return p.x > (appMenuRightEdge() ?? (anchorScreen?.frame.midX ?? 0))
    }

    // MARK: - Clicks

    @objc private func mainClicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu(from: mainItem)
        } else if event?.modifierFlags.contains(.option) == true {
            BarPanelController.shared.close()
            state == .collapsed ? expand(all: true) : collapse()
        } else {
            primaryAction()
        }
    }

    /// What clicking the icon (or the toggle shortcut) does: open the BaarTaar Bar, or reveal in place.
    func primaryAction() {
        if prefs.clickShowsBar {
            if state != .collapsed { collapse() }
            BarPanelController.shared.toggle()
        } else {
            toggle()
        }
    }

    @objc private func dividerClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp {
            showMenu(from: sender === hiddenDivider.button ? hiddenDivider : alwaysHiddenDivider)
            return
        }
        // A collapsed divider fills the empty part of the menu bar, so this is "click empty space".
        if state == .collapsed {
            if prefs.showOnClick { expand(all: event?.modifierFlags.contains(.option) == true) }
        } else if sender === alwaysHiddenDivider.button && state == .expanded {
            expand(all: true)
        } else {
            collapse()
        }
    }

    private func showMenu(from item: NSStatusItem) {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, _ key: String = "", symbol: String? = nil) {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            entry.target = self
            if let symbol { entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        }
        if orderWarning {
            add("Fix Divider Order…", #selector(menuSettings), symbol: "exclamationmark.triangle")
            menu.addItem(.separator())
        }
        add("Show BaarTaar Bar", #selector(menuBar), symbol: "rectangle.topthird.inset.filled")
        add(state == .collapsed ? "Reveal Hidden Items in Menu Bar" : "Hide Items", #selector(menuToggle), symbol: "eye")
        if prefs.alwaysHiddenEnabled {
            add("Show Everything", #selector(menuShowAll), symbol: "eye.trianglebadge.exclamationmark")
        }
        add("Search Menu Bar…", #selector(menuSearch), symbol: "magnifyingglass")
        add("Arrange Items…", #selector(menuLayout), symbol: "rectangle.split.3x1")
        menu.addItem(.separator())
        add("Settings…", #selector(menuSettings), ",", symbol: "gearshape")
        menu.addItem(.separator())
        add("Quit BaarTaar", #selector(menuQuit), "q")
        guard let button = item.button else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 5), in: button)
    }

    @objc private func menuToggle() { toggle() }
    @objc private func menuBar() { BarPanelController.shared.show() }
    @objc private func menuShowAll() { expand(all: true) }
    @objc private func menuSearch() { onOpenSearch?() }
    @objc private func menuSettings() { onOpenSettings?() }
    @objc private func menuLayout() { SettingsWindowController.shared.show(pane: .layout) }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    // MARK: - Automatic show & hide

    private func installMonitors() {
        let clickTypes: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: clickTypes, handler: { [weak self] e in
            self?.handleMouseDown(e)
            self?.handleGlobalClick()
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp, handler: { [weak self] _ in
            self?.handleMouseUp()
        }) { monitors.append(m) }
        // On macOS 27 our own items are hosted by MenuBarAgent, but older systems deliver to us.
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp], handler: { [weak self] e in
            e.type == .leftMouseDown ? self?.handleMouseDown(e) : self?.handleMouseUp()
            return e
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] e in
            self?.handleScroll(e)
        }) { monitors.append(m) }
        // Scrolling over our own collapsed divider is delivered to us, not globally.
        if let m = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] e in
            self?.handleScroll(e)
            return e
        }) { monitors.append(m) }
    }

    // MARK: - Arranging by hand

    /// True while the user ⌘-drags menu bar items (and briefly after), when BaarTaar keeps hands off.
    private(set) var userArranging = false
    private var arrangeEnd: DispatchWorkItem?

    private func handleMouseDown(_ event: NSEvent) {
        guard !ItemMover.isBusy, event.type == .leftMouseDown, event.modifierFlags.contains(.command),
              ScreenGeometry.isInMenuBar(NSEvent.mouseLocation)
        else { return }
        arrangeEnd?.cancel()
        guard !userArranging else { return }
        userArranging = true
        BarPanelController.shared.close()
        // Show every section and its dividers, so it's clear where an item will land.
        holdCount += 1
    }

    private func handleMouseUp() {
        guard userArranging, !ItemMover.isBusy else { return }
        arrangeEnd?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.userArranging else { return }
            // Still dragging (e.g. ⌘ is held for another move)? Check again shortly.
            if NSEvent.pressedMouseButtons != 0 {
                self.handleMouseUp()
                return
            }
            self.userArranging = false
            self.resetLayoutMeasurements()
            self.holdCount -= 1
            MenuBarItemStore.shared.refresh()
        }
        arrangeEnd = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    /// The arrangement changed, so earlier spacer measurements no longer apply.
    private func resetLayoutMeasurements() {
        fittedLength = [:]
        anchor = [:]
        cleanLength = nil
        mainAnchorX = nil
        visibleSectionIDs = []
    }

    private func updateTimers() {
        let wantsRehide = state != .collapsed && prefs.autoRehide
        if wantsRehide, rehideTimer == nil {
            lastActivity = Date()
            rehideTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                self?.rehideTick()
            }
        } else if !wantsRehide {
            rehideTimer?.invalidate()
            rehideTimer = nil
        }

        // Hover is polled because mouse-moved events over our own divider never reach a global monitor.
        let wantsHover = state == .collapsed && prefs.showOnHover
        if wantsHover, hoverTimer == nil {
            hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
                self?.hoverTick()
            }
        } else if !wantsHover {
            hoverTimer?.invalidate()
            hoverTimer = nil
            hoverStart = nil
        }
    }

    private func rehideTick() {
        guard state != .collapsed else { return }
        if holdCount > 0 || ScreenGeometry.isInMenuBar(NSEvent.mouseLocation) || WindowInfo.menuOrPopoverIsOpen() {
            lastActivity = Date()
            return
        }
        if Date().timeIntervalSince(lastActivity) >= prefs.rehideDelay { collapse() }
    }

    private func hoverTick() {
        let p = NSEvent.mouseLocation
        let overIcon = frame(of: mainItem)?.contains(p) == true
        // In Bar mode, hovering the icon opens the BaarTaar Bar, like Bartender.
        let wantsBar = prefs.clickShowsBar && (overIcon || isInEmptyMenuBarArea(p)) && !BarPanelController.shared.isShown
        guard state == .collapsed, NSEvent.pressedMouseButtons == 0,
              wantsBar || (!prefs.clickShowsBar && isInEmptyMenuBarArea(p))
        else {
            hoverStart = nil
            return
        }
        let start = hoverStart ?? Date()
        hoverStart = start
        if Date().timeIntervalSince(start) >= prefs.hoverDelay {
            hoverStart = nil
            prefs.clickShowsBar ? BarPanelController.shared.show() : expand()
        }
    }

    private func handleGlobalClick() {
        // BaarTaar's own synthetic drags shouldn't count as the user clicking the menu bar.
        guard holdCount == 0, !ItemMover.isBusy, !userArranging else { return }
        let p = NSEvent.mouseLocation
        if state == .collapsed {
            if prefs.showOnClick, isInEmptyMenuBarArea(p) { expand() }
            return
        }
        if ScreenGeometry.isInMenuBar(p) {
            lastActivity = Date()
            return
        }
        // Clicking inside an open menu or popover shouldn't yank its icon away.
        guard prefs.rehideOnOutsideClick, holdCount == 0, !WindowInfo.menuOrPopoverIsOpen() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.state != .collapsed, !WindowInfo.menuOrPopoverIsOpen() else { return }
            self.collapse()
        }
    }

    private func handleScroll(_ event: NSEvent) {
        guard prefs.showOnScroll, isOverStatusItems(NSEvent.mouseLocation) else { return }
        let dy = event.scrollingDeltaY
        guard abs(dy) > 1.5, abs(dy) > abs(event.scrollingDeltaX),
              Date().timeIntervalSince(lastScrollToggle) > 0.4
        else { return }
        // "Pull down" on the menu bar reveals; "push up" hides.
        let fingerDown = event.isDirectionInvertedFromDevice ? dy > 0 : dy < 0
        lastScrollToggle = Date()
        if fingerDown, state == .collapsed {
            expand()
        } else if !fingerDown, state != .collapsed {
            collapse()
        }
    }

    // MARK: - Images

    static func symbol(_ name: String) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        let image = (NSImage(systemSymbolName: name, accessibilityDescription: "BaarTaar")
            ?? NSImage(systemSymbolName: "circle", accessibilityDescription: "BaarTaar"))?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        return image
    }

    static func dividerImage(_ style: DividerStyle, secondary: Bool) -> NSImage? {
        let image: NSImage?
        switch style {
        case .chevron:
            let name = secondary ? "chevron.compact.left" : "chevron.left"
            image = NSImage(systemSymbolName: name, accessibilityDescription: "Divider")?
                .withSymbolConfiguration(.init(pointSize: secondary ? 13 : 11, weight: .semibold))
        case .line:
            image = NSImage(size: NSSize(width: 6, height: 16), flipped: false) { _ in
                NSColor.black.setFill()
                NSBezierPath(roundedRect: NSRect(x: 2.25, y: 1, width: 1.5, height: 14), xRadius: 0.75, yRadius: 0.75).fill()
                return true
            }
        case .dot:
            image = NSImage(size: NSSize(width: 8, height: 16), flipped: false) { _ in
                NSColor.black.setFill()
                NSBezierPath(ovalIn: NSRect(x: 1.5, y: 5.5, width: 5, height: 5)).fill()
                return true
            }
        case .none:
            image = nil
        }
        image?.isTemplate = true
        return image
    }
}
