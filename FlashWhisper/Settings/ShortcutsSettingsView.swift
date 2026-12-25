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
    /// An action that just lost its shortcut to another one.
    @State private var takeover: (from: ShortcutAction, by: ShortcutAction)?
    @State private var fnKeyUse = FnKeyUse.current
    @AppStorage(SettingsKey.tapsToDictate) private var tapsToDictate = SettingsDefault.tapsToDictate

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsSection {
                ForEach(ShortcutAction.allCases) { action in
                    ShortcutRow(
                        action: action,
                        shortcut: store.shortcut(for: action),
                        isCapturing: store.capturingAction == action,
                        takenBy: takeover?.from == action ? takeover?.by : nil
                    ) {
                        store.capturingAction = action
                    } onClear: {
                        set(nil, for: action)
                    } onReset: {
                        set(action.defaultShortcut, for: action)
                    }
                }
            }

            SettingsSection {
                SettingsToggle(
                    title: "Tap push to talk for hands-free",
                    detail: fnKeyUse.isKnownConflict && store.shortcut(for: .pushToTalk) == .modifier(keyCode: Shortcut.fnKeyCode)
                        ? "Not available with fn while macOS uses that key too."
                        : "A short tap starts a dictation. Tap again to insert the text.",
                    isOn: $tapsToDictate
                )
            }

            if store.usesFnKey, fnKeyUse != .nothing {
                FnKeyNote(use: fnKeyUse)
            }

            HStack(alignment: .top, spacing: 12) {
                Text("Shortcuts work in every app. The mouse shortcut can be the middle button or a side button.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                Button("Restore Defaults") {
                    store.capturingAction = nil
                    takeover = nil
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
                set(shortcut, for: action)
                store.capturingAction = nil
            } onCancel: {
                store.capturingAction = nil
            }
        }
        .onDisappear(perform: stopCapturing)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            stopCapturing()
        }
        // It may have been changed in System Settings meanwhile.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            fnKeyUse = .current
        }
    }

    private func set(_ shortcut: Shortcut?, for action: ShortcutAction) {
        takeover = store.set(shortcut, for: action).map { (from: $0, by: action) }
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
    /// The action this one's shortcut has just gone to.
    let takenBy: ShortcutAction?
    var onCapture: () -> Void
    var onClear: () -> Void
    var onReset: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(action.title)
                    .font(.callout.weight(.medium))
                Text(action.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let takenBy, shortcut == nil {
                    Text("Its shortcut is now used for “\(Text(takenBy.title))”.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 12)

            if !isCapturing, let original = action.defaultShortcut, shortcut != original {
                Button(action: onReset) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Reset shortcut")
                .help("Reset to \(original.label)")
            }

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
                .help("Remove shortcut")

                Button(action: onCapture) {
                    ShortcutKeycaps(shortcut: shortcut)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: shortcut.label))
                .accessibilityHint("Records a new shortcut")
            } else {
                Button("Record Shortcut", action: onCapture)
                    .controlSize(.small)
            }
        }
        .frame(minHeight: 26)
        .settingsRowPadding()
    }
}

/// Says that macOS acts on the fn key too, and where to turn that off.
private struct FnKeyNote: View {
    let use: FnKeyUse

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "globe")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(use.warning)
                    .font(.callout.weight(.medium))
                Text("In Keyboard settings, set “Press fn key to” or “Press 🌐 key to” to Do Nothing.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            Button("Open Keyboard Settings…") { NSWorkspace.shared.open(FnKeyUse.settingsURL) }
                .controlSize(.small)
                .fixedSize()
        }
        .settingsRowPadding()
        .meetingCard()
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
