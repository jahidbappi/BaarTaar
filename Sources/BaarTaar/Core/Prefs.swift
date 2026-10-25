import AppKit
import SwiftUI

enum IconStyle: String, CaseIterable, Identifiable {
    case filter, chevrons, dots, grid, sparkle, halves, menubar

    var id: String { rawValue }

    var title: String {
        switch self {
        case .filter: "Filter"
        case .chevrons: "Chevrons"
        case .dots: "Dots"
        case .grid: "Grid"
        case .sparkle: "Sparkle"
        case .halves: "Halves"
        case .menubar: "Menu Bar"
        }
    }

    func symbolName(expanded: Bool) -> String {
        switch self {
        case .filter: expanded ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle"
        case .chevrons: expanded ? "chevron.right.2" : "chevron.left.2"
        case .dots: expanded ? "ellipsis.circle.fill" : "ellipsis.circle"
        case .grid: expanded ? "square.grid.2x2.fill" : "square.grid.2x2"
        case .sparkle: expanded ? "sparkles" : "sparkle"
        case .halves: expanded ? "circle.righthalf.filled" : "circle.lefthalf.filled"
        case .menubar: expanded ? "menubar.arrow.down.rectangle" : "menubar.arrow.up.rectangle"
        }
    }
}

enum DividerStyle: String, CaseIterable, Identifiable {
    case chevron, line, dot, none
    var id: String { rawValue }
    var title: String {
        switch self {
        case .chevron: "Chevron"
        case .line: "Line"
        case .dot: "Dot"
        case .none: "Invisible"
        }
    }
}

enum TintMode: String, CaseIterable, Identifiable {
    case none, solid, gradient
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: "Off"
        case .solid: "Solid"
        case .gradient: "Gradient"
        }
    }
}

enum BarShape: String, CaseIterable, Identifiable {
    case full, islands
    var id: String { rawValue }
    var title: String {
        switch self {
        case .full: "Full Width"
        case .islands: "Islands"
        }
    }
}

/// All user settings, persisted to UserDefaults and observable from SwiftUI.
final class Prefs: ObservableObject {
    static let shared = Prefs()
    private let defaults = UserDefaults.standard

    var hasLaunchedBefore: Bool {
        get { defaults.bool(forKey: "hasLaunchedBefore") }
        set { defaults.set(newValue, forKey: "hasLaunchedBefore") }
    }

    // Revealing
    @Published var clickShowsBar: Bool { didSet { save(clickShowsBar, "clickShowsBar") } }
    @Published var showOnClick: Bool { didSet { save(showOnClick, "showOnClick") } }
    @Published var showOnHover: Bool { didSet { save(showOnHover, "showOnHover") } }
    @Published var hoverDelay: Double { didSet { save(hoverDelay, "hoverDelay") } }
    @Published var showOnScroll: Bool { didSet { save(showOnScroll, "showOnScroll") } }

    // Hiding
    @Published var autoRehide: Bool { didSet { save(autoRehide, "autoRehide") } }
    @Published var rehideDelay: Double { didSet { save(rehideDelay, "rehideDelay") } }
    @Published var rehideOnOutsideClick: Bool { didSet { save(rehideOnOutsideClick, "rehideOnOutsideClick") } }

    // Sections & icons
    @Published var alwaysHiddenEnabled: Bool { didSet { save(alwaysHiddenEnabled, "alwaysHiddenEnabled") } }
    @Published var iconStyle: IconStyle { didSet { save(iconStyle.rawValue, "iconStyle") } }
    @Published var dividerStyle: DividerStyle { didSet { save(dividerStyle.rawValue, "dividerStyle") } }
    @Published var useRealIcons: Bool { didSet { save(useRealIcons, "useRealIcons") } }

    // Menu bar backdrop
    @Published var tintMode: TintMode { didSet { save(tintMode.rawValue, "tintMode") } }
    @Published var tintColorA: String { didSet { save(tintColorA, "tintColorA") } }
    @Published var tintColorB: String { didSet { save(tintColorB, "tintColorB") } }
    @Published var tintOpacity: Double { didSet { save(tintOpacity, "tintOpacity") } }
    @Published var barShape: BarShape { didSet { save(barShape.rawValue, "barShape") } }
    @Published var cornerRadius: Double { didSet { save(cornerRadius, "cornerRadius") } }
    @Published var borderEnabled: Bool { didSet { save(borderEnabled, "borderEnabled") } }
    @Published var borderColor: String { didSet { save(borderColor, "borderColor") } }
    @Published var borderWidth: Double { didSet { save(borderWidth, "borderWidth") } }
    @Published var shadowEnabled: Bool { didSet { save(shadowEnabled, "shadowEnabled") } }

    // Shortcuts
    @Published var hotkeyToggle: KeyCombo? { didSet { saveCombo(hotkeyToggle, "hotkeyToggle") } }
    @Published var hotkeyAlwaysHidden: KeyCombo? { didSet { saveCombo(hotkeyAlwaysHidden, "hotkeyAlwaysHidden") } }
    @Published var hotkeySearch: KeyCombo? { didSet { saveCombo(hotkeySearch, "hotkeySearch") } }

    private init() {
        let d = UserDefaults.standard
        func v<T>(_ key: String, _ fallback: T) -> T { d.object(forKey: key) as? T ?? fallback }

        clickShowsBar = v("clickShowsBar", true)
        showOnClick = v("showOnClick", true)
        showOnHover = v("showOnHover", false)
        hoverDelay = v("hoverDelay", 0.25)
        showOnScroll = v("showOnScroll", true)

        autoRehide = v("autoRehide", true)
        rehideDelay = v("rehideDelay", 8.0)
        rehideOnOutsideClick = v("rehideOnOutsideClick", true)

        alwaysHiddenEnabled = v("alwaysHiddenEnabled", false)
        iconStyle = IconStyle(rawValue: v("iconStyle", "")) ?? .filter
        dividerStyle = DividerStyle(rawValue: v("dividerStyle", "")) ?? .chevron
        useRealIcons = v("useRealIcons", true)

        tintMode = TintMode(rawValue: v("tintMode", "")) ?? .none
        tintColorA = v("tintColorA", "#5E5CE6")
        tintColorB = v("tintColorB", "#FF6482")
        tintOpacity = v("tintOpacity", 0.35)
        barShape = BarShape(rawValue: v("barShape", "")) ?? .full
        cornerRadius = v("cornerRadius", 8.0)
        borderEnabled = v("borderEnabled", false)
        borderColor = v("borderColor", "#FFFFFF")
        borderWidth = v("borderWidth", 1.0)
        shadowEnabled = v("shadowEnabled", false)

        hotkeyToggle = Self.loadCombo("hotkeyToggle", fallback: .defaultToggle)
        hotkeyAlwaysHidden = Self.loadCombo("hotkeyAlwaysHidden", fallback: nil)
        hotkeySearch = Self.loadCombo("hotkeySearch", fallback: .defaultSearch)
    }

    private func save(_ value: Any, _ key: String) { defaults.set(value, forKey: key) }

    /// A cleared shortcut is stored as empty data so it doesn't fall back to the default.
    private func saveCombo(_ combo: KeyCombo?, _ key: String) {
        defaults.set(combo.flatMap { try? JSONEncoder().encode($0) } ?? Data(), forKey: key)
    }

    private static func loadCombo(_ key: String, fallback: KeyCombo?) -> KeyCombo? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return fallback }
        return try? JSONDecoder().decode(KeyCombo.self, from: data)
    }
}

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let n = UInt64(s, radix: 16) ?? 0
        self.init(.sRGB,
                  red: Double((n >> 16) & 0xFF) / 255,
                  green: Double((n >> 8) & 0xFF) / 255,
                  blue: Double(n & 0xFF) / 255)
    }

    var hexString: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .black
        return String(format: "#%02X%02X%02X",
                      Int(round(c.redComponent * 255)),
                      Int(round(c.greenComponent * 255)),
                      Int(round(c.blueComponent * 255)))
    }
}

extension Binding where Value == String {
    /// Bridges a stored hex string to a SwiftUI color picker.
    var color: Binding<Color> {
        Binding<Color>(get: { Color(hex: wrappedValue) }, set: { wrappedValue = $0.hexString })
    }
}
