//
//  FnKeyNotice.swift
//  FlashWhisper
//

import SwiftUI

/// Says that macOS acts on the fn key as well while it is a shortcut here,
/// which opens Emoji & Symbols over the app being dictated into. Shows nothing
/// when they don't clash, or once it has been closed.
struct FnKeyNotice: View {
    @State private var store = ShortcutStore.shared
    @State private var use = FnKeyUse.current
    /// The use it was closed for. Another one is worth saying again.
    @AppStorage(SettingsKey.dismissedFnKeyUse) private var dismissedUse = FnKeyUse.nothing.rawValue

    var body: some View {
        Group {
            if use.isKnownConflict, use.rawValue != dismissedUse, store.usesFnKey {
                Notice(
                    text: "\(Text(use.warning)). Set “Press 🌐 key to” to “Do Nothing”.",
                    symbolName: "globe", tint: .secondary
                ) {
                    HStack(spacing: 8) {
                        Button("Open Keyboard Settings…") { NSWorkspace.shared.open(FnKeyUse.settingsURL) }
                            .controlSize(.small)
                        Button { dismissedUse = use.rawValue } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Don't show this again")
                        .accessibilityLabel("Don't show this again")
                    }
                    .fixedSize()
                }
            }
        }
        // Coming back from System Settings, where it is changed.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            use = .current
        }
    }
}
