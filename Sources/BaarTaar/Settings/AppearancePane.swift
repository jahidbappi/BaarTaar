import SwiftUI

struct AppearancePane: View {
    @ObservedObject var prefs = Prefs.shared
    @State private var customSpacing = Spacing.current != nil
    @State private var spacing = Double(Spacing.current ?? Spacing.systemDefault)
    @State private var confirmRelaunch = false

    var body: some View {
        Form {
            Section("BaarTaar icon") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 7), spacing: 8) {
                    ForEach(IconStyle.allCases) { style in
                        Button { prefs.iconStyle = style } label: {
                            VStack(spacing: 6) {
                                Image(systemName: style.symbolName(expanded: false))
                                    .font(.system(size: 18, weight: .medium))
                                    .frame(height: 24)
                                Text(style.title).font(.caption2)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(prefs.iconStyle == style ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.04)))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(prefs.iconStyle == style ? Color.accentColor : .clear, lineWidth: 1.5))
                        }
                        .buttonStyle(.plain)
                    }
                }
                Picker("Divider", selection: $prefs.dividerStyle) {
                    ForEach(DividerStyle.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Show real item icons (needs Screen Recording)", isOn: $prefs.useRealIcons)
            }

            Section("Menu bar") {
                LabeledContent("Style") {
                    HStack(spacing: 6) {
                        ForEach(MenuBarStyle.allCases) { style in
                            Button(style.title) { style.apply(to: prefs) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                }
                Picker("Tint", selection: $prefs.tintMode) {
                    ForEach(TintMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                if prefs.tintMode != .none {
                    HStack {
                        ColorPicker(prefs.tintMode == .gradient ? "From" : "Color", selection: $prefs.tintColorA.color,
                                    supportsOpacity: false)
                        if prefs.tintMode == .gradient {
                            Spacer()
                            ColorPicker("To", selection: $prefs.tintColorB.color, supportsOpacity: false)
                        }
                    }
                    Presets()
                    LabeledContent("Strength") {
                        Slider(value: $prefs.tintOpacity, in: 0.05...1)
                    }
                    Picker("Shape", selection: $prefs.barShape) {
                        ForEach(BarShape.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    LabeledContent("Corner radius") {
                        Slider(value: $prefs.cornerRadius, in: 0...14, step: 1)
                    }
                    Toggle("Border", isOn: $prefs.borderEnabled)
                    if prefs.borderEnabled {
                        ColorPicker("Border color", selection: $prefs.borderColor.color, supportsOpacity: false)
                        LabeledContent("Border width") {
                            Slider(value: $prefs.borderWidth, in: 0.5...3, step: 0.5)
                        }
                    }
                    Toggle("Shadow", isOn: $prefs.shadowEnabled)
                }
            }

            Section {
                LabeledContent("Preset") {
                    HStack(spacing: 6) {
                        ForEach([("Default", nil), ("Small", 10), ("Tiny", 6)] as [(String, Int?)], id: \.0) { name, value in
                            Button(name) {
                                customSpacing = value != nil
                                spacing = Double(value ?? Spacing.systemDefault)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                Toggle("Custom item spacing", isOn: $customSpacing)
                if customSpacing {
                    LabeledContent("Spacing") {
                        HStack {
                            Text("Tight").font(.caption).foregroundStyle(.secondary)
                            Slider(value: $spacing, in: 0...24, step: 1)
                            Text("Roomy").font(.caption).foregroundStyle(.secondary)
                            Text("\(Int(spacing))")
                                .monospacedDigit()
                                .frame(width: 26, alignment: .trailing)
                        }
                    }
                }
                HStack {
                    Spacer()
                    Button("Apply & Relaunch Menu Bar Apps…") { confirmRelaunch = true }
                }
            } header: {
                Text("Item spacing")
            } footer: {
                Text("Fit more icons by tightening the gap between them. Apps read this when they launch, so BaarTaar relaunches the apps that have menu bar items. The system default is \(Spacing.systemDefault).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Relaunch menu bar apps?", isPresented: $confirmRelaunch) {
            Button("Apply & Relaunch") {
                Spacing.apply(customSpacing ? Int(spacing) : nil)
                Spacing.relaunchMenuBarApps()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            let names = Spacing.menuBarApps().compactMap(\.localizedName)
            Text("These apps will quit and reopen: \(names.joined(separator: ", ")). Make sure you've saved your work in them.")
        }
    }
}

private struct Presets: View {
    @ObservedObject var prefs = Prefs.shared

    private let presets: [(String, String, String)] = [
        ("Aurora", "#5E5CE6", "#FF6482"),
        ("Ocean", "#0A84FF", "#30D5C8"),
        ("Sunset", "#FF9F0A", "#FF375F"),
        ("Forest", "#30D158", "#0A6847"),
        ("Midnight", "#1C1C3C", "#4B2C6F"),
        ("Mono", "#000000", "#3A3A3C"),
    ]

    var body: some View {
        HStack(spacing: 10) {
            Text("Presets").foregroundStyle(.secondary)
            Spacer()
            ForEach(presets, id: \.0) { name, a, b in
                Button {
                    prefs.tintColorA = a
                    prefs.tintColorB = b
                    if prefs.tintMode == .none { prefs.tintMode = .gradient }
                } label: {
                    Circle()
                        .fill(LinearGradient(colors: [Color(hex: a), Color(hex: b)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 22, height: 22)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.15)))
                }
                .buttonStyle(.plain)
                .help(name)
            }
        }
    }
}

/// One-tap looks, in the spirit of Bartender's menu bar styles.
enum MenuBarStyle: String, CaseIterable, Identifiable {
    case off, glass, pills, outline, gradient, solid
    var id: String { rawValue }
    var title: String { rawValue == "off" ? "Off" : rawValue.capitalized }

    func apply(to prefs: Prefs) {
        prefs.borderEnabled = false
        prefs.shadowEnabled = false
        switch self {
        case .off:
            prefs.tintMode = .none
        case .glass:
            prefs.tintMode = .solid
            prefs.tintColorA = "#FFFFFF"
            prefs.tintOpacity = 0.14
            prefs.barShape = .islands
            prefs.cornerRadius = 12
            prefs.borderEnabled = true
            prefs.borderColor = "#FFFFFF"
            prefs.borderWidth = 0.5
            prefs.shadowEnabled = true
        case .pills:
            prefs.tintMode = .solid
            prefs.tintOpacity = 0.45
            prefs.barShape = .islands
            prefs.cornerRadius = 14
        case .outline:
            prefs.tintMode = .solid
            prefs.tintOpacity = 0.05
            prefs.barShape = .islands
            prefs.cornerRadius = 10
            prefs.borderEnabled = true
            prefs.borderColor = prefs.tintColorA
            prefs.borderWidth = 1.5
        case .gradient:
            prefs.tintMode = .gradient
            prefs.tintOpacity = 0.55
            prefs.barShape = .full
            prefs.cornerRadius = 0
        case .solid:
            prefs.tintMode = .solid
            prefs.tintOpacity = 0.9
            prefs.barShape = .full
            prefs.cornerRadius = 0
        }
    }
}
