import SwiftUI

struct ShortcutsPane: View {
    @ObservedObject var prefs = Prefs.shared

    var body: some View {
        Form {
            Section {
                LabeledContent("Show / hide hidden items") { ShortcutRecorder(combo: $prefs.hotkeyToggle) }
                LabeledContent("Show / hide everything") { ShortcutRecorder(combo: $prefs.hotkeyAlwaysHidden) }
                LabeledContent("Search the menu bar") { ShortcutRecorder(combo: $prefs.hotkeySearch) }
            } footer: {
                Text("Shortcuts work from any app. Press Esc while recording to cancel.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct PermissionsPane: View {
    @ObservedObject var permissions = Permissions.shared

    var body: some View {
        Form {
            Section {
                Text(MenuBarManager.usesMenuBarAgent
                     ? "On this version of macOS, BaarTaar needs Accessibility to measure the menu bar and hide items precisely. Screen Recording is optional."
                     : "BaarTaar hides and shows items without any permissions. These unlock the extras.")
                    .foregroundStyle(.secondary)
            }
            Section {
                row(title: "Accessibility",
                    detail: "Move items between sections for you, open items from Search, show item names, and detect empty menu bar space precisely.",
                    symbol: "hand.raised.fill",
                    granted: permissions.accessibility,
                    action: permissions.requestAccessibility)
                row(title: "Screen Recording",
                    detail: "Show each item's real icon in Layout and Search. BaarTaar only captures menu bar items — never your screen.",
                    symbol: "photo.on.rectangle",
                    granted: permissions.screenRecording,
                    action: permissions.requestScreenRecording)
            }
        }
        .formStyle(.grouped)
        .onAppear { permissions.check() }
    }

    private func row(title: String, detail: String, symbol: String, granted: Bool, action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(Color.accentColor)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if granted {
                Label("Granted", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Button("Grant…", action: action)
            }
        }
        .padding(.vertical, 4)
    }
}

struct AboutPane: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "dev"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "Version \(short) (\(build))"
    }

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
            Text("BaarTaar").font(.largeTitle.weight(.bold))
            Text(version).foregroundStyle(.secondary)
            Text("A personal menu bar organizer for macOS.")
            VStack(alignment: .leading, spacing: 8) {
                Tip(symbol: "eye.slash", text: "Hidden and Always Hidden sections")
                Tip(symbol: "magnifyingglass", text: "Search and open any menu bar item")
                Tip(symbol: "rectangle.split.3x1", text: "Drag-and-drop layout editor")
                Tip(symbol: "paintpalette", text: "Tints, gradients, islands, borders and shadows")
                Tip(symbol: "arrow.left.and.right", text: "Adjustable item spacing")
            }
            .padding(.top, 8)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding()
    }
}
