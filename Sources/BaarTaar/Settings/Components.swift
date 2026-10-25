import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Lays children out in rows, wrapping when a row is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, width: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            width = max(width, x - spacing)
        }
        return CGSize(width: proposal.width ?? width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

struct ShortcutRecorder: View {
    @Binding var combo: KeyCombo?
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button(action: toggleRecording) {
                Text(recording ? "Type a shortcut…" : (combo?.display ?? "Record Shortcut"))
                    .font(.system(.body, design: combo == nil || recording ? .default : .rounded).weight(.medium))
                    .frame(minWidth: 130)
            }
            .buttonStyle(.bordered)
            .tint(recording ? .accentColor : nil)
            if combo != nil, !recording {
                Button { combo = nil } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Clear shortcut")
            }
        }
        .onDisappear(perform: stop)
    }

    private func toggleRecording() {
        if recording {
            stop()
            return
        }
        recording = true
        HotkeyCenter.shared.suspend(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if Int(event.keyCode) == kVK_Escape {
                stop()
            } else if let new = KeyCombo(event: event) {
                combo = new
                stop()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording { HotkeyCenter.shared.suspend(false) }
        recording = false
    }
}

/// A miniature menu bar explaining BaarTaar's sections.
struct MenuBarDiagram: View {
    @ObservedObject var prefs = Prefs.shared

    var body: some View {
        HStack(spacing: 10) {
            if prefs.alwaysHiddenEnabled {
                group(["bolt.horizontal.fill", "externaldrive.fill"], label: "Always Hidden", tint: .purple)
                divider(secondary: true)
            }
            group(["cloud.fill", "music.note", "calendar"], label: "Hidden", tint: .orange)
            divider(secondary: false)
            group(["wifi", "battery.75"], label: "Visible", tint: .green)
            Image(systemName: prefs.iconStyle.symbolName(expanded: false))
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white)
            Text("12:00")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(LinearGradient(colors: [Color(hex: "#2B2D42"), Color(hex: "#3D3B6B")],
                                     startPoint: .leading, endPoint: .trailing)))
    }

    private func group(_ symbols: [String], label: String, tint: Color) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 9) {
                ForEach(symbols, id: \.self) {
                    Image(systemName: $0).font(.system(size: 12)).foregroundStyle(.white)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(tint.opacity(0.35)))
            Text(label).font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.75))
        }
    }

    private func divider(secondary: Bool) -> some View {
        Image(systemName: secondary ? "chevron.compact.left" : "chevron.left")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white.opacity(secondary ? 0.5 : 0.9))
            .padding(.bottom, 14)
    }
}

struct Tip: View {
    let symbol: String
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(Color.accentColor)
                .frame(width: 18)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct Banner: View {
    let symbol: String
    let text: String
    var tint: Color = .orange
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if let actionTitle, let action {
                Button(actionTitle, action: action)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(tint.opacity(0.12)))
    }
}
