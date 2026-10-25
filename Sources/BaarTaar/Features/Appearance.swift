import AppKit
import Combine
import SwiftUI

final class BackdropModel: ObservableObject {
    let width: CGFloat
    let barHeight: CGFloat
    /// Right edge of the app menus, relative to the screen's left edge (0 = unknown).
    @Published var menusEnd: CGFloat = 0
    /// Left edge of the visible status items, relative to the screen's left edge.
    @Published var itemsStart: CGFloat

    init(width: CGFloat, barHeight: CGFloat) {
        self.width = width
        self.barHeight = barHeight
        itemsStart = width - 240
    }
}

/// Paints a tint, gradient or "islands" behind the menu bar using a window just under it.
final class AppearanceController {
    static let shared = AppearanceController()

    private var panels: [(panel: NSPanel, model: BackdropModel, screen: NSScreen)] = []
    private var timer: Timer?
    private var cancellables = Set<AnyCancellable>()
    private let shadowRoom: CGFloat = 16

    private var isActive: Bool { Prefs.shared.tintMode != .none }

    func start() {
        rebuild()
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.rebuild() }
            .store(in: &cancellables)
        Prefs.shared.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.prefsChanged() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .menuBarStateChanged)
            .delay(for: .milliseconds(120), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.updateIslands() }
            .store(in: &cancellables)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .delay(for: .milliseconds(200), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.updateIslands() }
            .store(in: &cancellables)
    }

    private func prefsChanged() {
        if isActive == panels.isEmpty { rebuild() }
        updateIslands()
        updateTimer()
    }

    private func rebuild() {
        panels.forEach { $0.panel.orderOut(nil) }
        panels = []
        if isActive {
            for screen in NSScreen.screens { panels.append(makePanel(for: screen)) }
        }
        updateIslands()
        updateTimer()
    }

    private func makePanel(for screen: NSScreen) -> (panel: NSPanel, model: BackdropModel, screen: NSScreen) {
        let barHeight = ScreenGeometry.menuBarHeight(screen)
        let height = barHeight + shadowRoom
        let frame = NSRect(x: screen.frame.minX, y: screen.frame.maxY - height, width: screen.frame.width, height: height)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // One level under the menu bar: it shows through the bar's translucency without covering any items.
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) - 1)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        let model = BackdropModel(width: screen.frame.width, barHeight: barHeight)
        panel.contentView = NSHostingView(rootView: BackdropView(model: model))
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        return (panel, model, screen)
    }

    private func updateTimer() {
        let wants = isActive && Prefs.shared.barShape == .islands
        if wants, timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in self?.updateIslands() }
        } else if !wants {
            timer?.invalidate()
            timer = nil
        }
    }

    private func updateIslands() {
        guard isActive, Prefs.shared.barShape == .islands, !panels.isEmpty else { return }
        let manager = MenuBarManager.shared
        guard let anchorScreen = manager.mainItem?.button?.window?.screen ?? NSScreen.main else { return }
        // The island starts at whatever is leftmost: macOS's "»" button, a visible item, or our icon.
        let scan = MenuBarItemStore.shared.scan()
        let candidates = scan.items.filter { !$0.isOverflowed }.map(\.frame.minX)
            + [scan.overflowButton?.minX, manager.cgFrame(of: manager.mainItem)?.minX].compactMap { $0 }
        let leftmostItem = candidates
            .filter { $0 >= anchorScreen.frame.minX && $0 <= anchorScreen.frame.maxX }
            .min()
        let itemsFromRight = leftmostItem.map { anchorScreen.frame.maxX - $0 } ?? 240
        let menusEnd = manager.appMenuRightEdge().map { $0 - anchorScreen.frame.minX } ?? 0

        for entry in panels {
            let start = entry.screen.frame.width - itemsFromRight
            if abs(entry.model.itemsStart - start) > 0.5 { entry.model.itemsStart = start }
            if abs(entry.model.menusEnd - menusEnd) > 0.5 { entry.model.menusEnd = menusEnd }
        }
    }
}

private struct BackdropView: View {
    @ObservedObject var prefs = Prefs.shared
    @ObservedObject var model: BackdropModel

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                switch prefs.barShape {
                case .full:
                    styled(UnevenRoundedRectangle(bottomLeadingRadius: prefs.cornerRadius,
                                                  bottomTrailingRadius: prefs.cornerRadius))
                        .frame(width: model.width, height: model.barHeight)
                case .islands:
                    let inset: CGFloat = 3
                    if model.menusEnd > 40 {
                        styled(RoundedRectangle(cornerRadius: prefs.cornerRadius))
                            .frame(width: model.menusEnd + 8 - 4, height: model.barHeight - inset * 2)
                            .offset(x: 4, y: inset)
                    }
                    styled(RoundedRectangle(cornerRadius: prefs.cornerRadius))
                        .frame(width: max(0, model.width - model.itemsStart + 6 - 4), height: model.barHeight - inset * 2)
                        .offset(x: model.itemsStart - 6, y: inset)
                }
            }
            .frame(width: model.width, height: model.barHeight, alignment: .topLeading)
            Spacer(minLength: 0)
        }
        .animation(.easeOut(duration: 0.18), value: model.itemsStart)
        .animation(.easeOut(duration: 0.18), value: model.menusEnd)
    }

    private func styled<S: InsettableShape>(_ shape: S) -> some View {
        let a = Color(hex: prefs.tintColorA).opacity(prefs.tintOpacity)
        let b = Color(hex: prefs.tintColorB).opacity(prefs.tintOpacity)
        let fill: AnyShapeStyle = prefs.tintMode == .gradient
            ? AnyShapeStyle(LinearGradient(colors: [a, b], startPoint: .leading, endPoint: .trailing))
            : AnyShapeStyle(a)
        return shape
            .fill(fill)
            .overlay {
                if prefs.borderEnabled {
                    shape.strokeBorder(Color(hex: prefs.borderColor).opacity(0.8), lineWidth: prefs.borderWidth)
                }
            }
            .shadow(color: .black.opacity(prefs.shadowEnabled ? 0.35 : 0), radius: 5, y: 2)
    }
}
