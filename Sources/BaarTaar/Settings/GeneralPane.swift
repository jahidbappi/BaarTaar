import SwiftUI

struct GeneralPane: View {
    @ObservedObject var prefs = Prefs.shared
    @ObservedObject var manager = MenuBarManager.shared
    @ObservedObject var permissions = Permissions.shared
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        Image(nsImage: NSApp.applicationIconImage)
                            .resizable()
                            .frame(width: 48, height: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Welcome to BaarTaar").font(.title2.weight(.semibold))
                            Text("Your menu bar, organized your way.").foregroundStyle(.secondary)
                        }
                    }
                    MenuBarDiagram()
                    VStack(alignment: .leading, spacing: 8) {
                        Tip(symbol: "command",
                            text: "Everything left of the **‹** divider hides when you click the BaarTaar icon. Hold **⌘** and drag icons across it — or drag them between sections in **Layout**.")
                        Tip(symbol: "cursorarrow.click",
                            text: "Click the BaarTaar icon to show hidden items. **⌥-click** shows the Always Hidden ones too. Right-click for the menu.")
                        Tip(symbol: "magnifyingglass",
                            text: "Press **\(prefs.hotkeySearch?.display ?? "the search shortcut")** to search for and open any item, even hidden ones.")
                    }
                    .font(.callout)
                }
                .padding(.vertical, 6)
            }

            if MenuBarManager.usesMenuBarAgent && !permissions.accessibility {
                Section {
                    Banner(symbol: "hand.raised.fill",
                           text: "Grant Accessibility access so BaarTaar can measure your menu bar and hide items precisely.",
                           actionTitle: "Grant Access") { permissions.requestAccessibility() }
                }
            }

            if manager.orderWarning {
                Section {
                    Banner(symbol: "exclamationmark.triangle.fill",
                           text: "A BaarTaar divider is on the wrong side of the BaarTaar icon, so nothing can be hidden. ⌘-drag the ‹ divider so it sits to the left of the icon.")
                }
            }

            Section("Startup") {
                Toggle("Launch BaarTaar at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        do {
                            try LoginItem.set(enabled)
                            loginError = nil
                        } catch {
                            loginError = error.localizedDescription
                            launchAtLogin = LoginItem.isEnabled
                        }
                    }
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
            }

            Section("Clicking the BaarTaar icon") {
                Picker("Clicking the BaarTaar icon", selection: $prefs.clickShowsBar) {
                    Text("Shows hidden items in the BaarTaar Bar").tag(true)
                    Text("Reveals hidden items in the menu bar").tag(false)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                Text("⌥-click always reveals everything in the menu bar itself.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Also reveal in the menu bar when I…") {
                Toggle("Click an empty area of the menu bar", isOn: $prefs.showOnClick)
                Toggle(prefs.clickShowsBar ? "Hover over the BaarTaar icon (opens the Bar)" : "Hover over an empty area of the menu bar", isOn: $prefs.showOnHover)
                if prefs.showOnHover {
                    LabeledContent("Hover delay") {
                        HStack {
                            Slider(value: $prefs.hoverDelay, in: 0...1, step: 0.05)
                            Text(String(format: "%.2fs", prefs.hoverDelay))
                                .monospacedDigit()
                                .frame(width: 48, alignment: .trailing)
                        }
                    }
                }
                Toggle("Scroll or swipe down on the menu bar", isOn: $prefs.showOnScroll)
            }

            Section("Hide them again") {
                Toggle("Automatically hide", isOn: $prefs.autoRehide)
                if prefs.autoRehide {
                    LabeledContent("After") {
                        HStack {
                            Slider(value: $prefs.rehideDelay, in: 2...60, step: 1)
                            Text("\(Int(prefs.rehideDelay))s")
                                .monospacedDigit()
                                .frame(width: 48, alignment: .trailing)
                        }
                    }
                    Text("The countdown pauses while the pointer is in the menu bar or a menu is open.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Hide when I click outside the menu bar", isOn: $prefs.rehideOnOutsideClick)
            }

            Section("Sections") {
                Toggle("Always Hidden section", isOn: $prefs.alwaysHiddenEnabled)
                Text("A second, fainter divider for items you rarely need — they appear only with ⌥-click, “Show Everything”, or its shortcut. ⌘-drag it (or use Layout) to choose what goes there.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
