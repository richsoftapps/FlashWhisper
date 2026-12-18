//
//  ShortcutsSettingsView.swift
//  FlashWhisper
//

import SwiftUI

/// The Shortcuts pane: one row per action. Click a row's shortcut, then press
/// the new one.
struct ShortcutsSettingsView: View {
    @State private var store = ShortcutStore.shared
    @State private var capture = ShortcutCapture()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 0) {
                ForEach(ShortcutAction.allCases) { action in
                    if action != ShortcutAction.allCases.first {
                        Divider().padding(.horizontal, 16)
                    }
                    ShortcutRow(
                        action: action,
                        shortcut: store.shortcut(for: action),
                        isCapturing: store.capturingAction == action
                    ) {
                        store.capturingAction = action
                    } onClear: {
                        store.set(nil, for: action)
                    }
                }
            }
            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.08))
            }

            HStack(alignment: .top, spacing: 12) {
                Text("Shortcuts work in every app. The mouse shortcut can be the middle button or a side button.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                Button("Restore Defaults") {
                    store.capturingAction = nil
                    store.restoreDefaults()
                }
                .controlSize(.small)
                .disabled(store.isDefault)
            }
            .padding(.horizontal, 4)
        }
        .onChange(of: store.capturingAction) { _, action in
            guard let action else {
                capture.end()
                return
            }
            capture.begin(for: action) { shortcut in
                store.set(shortcut, for: action)
                store.capturingAction = nil
            } onCancel: {
                store.capturingAction = nil
            }
        }
        .onDisappear(perform: stopCapturing)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            stopCapturing()
        }
    }

    private func stopCapturing() {
        store.capturingAction = nil
        capture.end()
    }
}

private struct ShortcutRow: View {
    let action: ShortcutAction
    let shortcut: Shortcut?
    let isCapturing: Bool
    var onCapture: () -> Void
    var onClear: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(action.title)
                    .font(.callout.weight(.medium))
                Text(action.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)

            if isCapturing {
                // Not a button: a click anywhere, here included, stops recording.
                Text(action.usesMouse ? "Press a mouse button…" : "Press shortcut…")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.tint)
            } else if let shortcut {
                Button(action: onClear) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove shortcut")

                Button(action: onCapture) {
                    ShortcutKeycaps(shortcut: shortcut)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: shortcut.label))
                .accessibilityHint("Records a new shortcut")
            } else {
                Button("Record shortcut", action: onCapture)
                    .buttonStyle(.plain)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(minHeight: 26)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// A shortcut drawn as keys: one per modifier, then the key itself.
struct ShortcutKeycaps: View {
    let shortcut: Shortcut

    var body: some View {
        HStack(spacing: 4) {
            ForEach(shortcut.keycaps, id: \.self) { label in
                Keycap(label: label)
            }
        }
    }
}

#Preview {
    ShortcutsSettingsView()
        .padding()
        .frame(width: 620)
}
