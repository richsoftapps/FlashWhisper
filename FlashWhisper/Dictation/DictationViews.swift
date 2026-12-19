//
//  DictationViews.swift
//  FlashWhisper
//

import SwiftUI

/// Home's dictation tile: shows the shortcut that starts a dictation, and what is
/// happening while one runs. Clicking it explains how dictation works.
struct DictateTile: View {
    @Environment(DictationController.self) private var dictation
    @State private var isHelpShown = false
    @State private var shortcuts = ShortcutStore.shared

    var body: some View {
        HomeTile(
            title: "Dictate",
            subtitle: subtitle,
            symbolName: "mic.fill",
            tint: dictation.phase == .recording ? .red : .blue
        ) {
            isHelpShown = true
        } accessory: {
            switch dictation.phase {
            case .idle:
                if let shortcut = shortcuts.primary?.shortcut {
                    ShortcutKeycaps(shortcut: shortcut)
                }
            case .recording:
                Waveform(levels: dictation.levels, color: .accentColor)
                    .frame(width: 72, height: 22)
            case .transcribing:
                ProgressView().controlSize(.small)
            }
        }
        .popover(isPresented: $isHelpShown, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text(help)
                    .font(.callout)
                if shortcuts.primary?.shortcut == .modifier(keyCode: Shortcut.fnKeyCode) {
                    Text("If fn also opens the emoji picker or changes the input source, set “Press 🌐 key to” to “Do Nothing” in System Settings › Keyboard.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("Change the shortcuts in Settings › Shortcuts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(16)
            .frame(width: 300)
        }
    }

    private var subtitle: LocalizedStringKey {
        switch dictation.phase {
        case .idle:
            switch shortcuts.primary {
            case (let shortcut, true)?: "Hold \(shortcut.label) and speak"
            case (let shortcut, false)?: "Press \(shortcut.label) and speak"
            case nil: "Set a shortcut in Settings"
            }
        case .recording: "Listening…"
        case .transcribing: "Transcribing…"
        }
    }

    private var help: LocalizedStringKey {
        switch shortcuts.primary {
        case (let shortcut, true)?:
            "Hold \(shortcut.label) in any app and speak. Release it to insert the text at the cursor."
        case (let shortcut, false)?:
            "Press \(shortcut.label) in any app and speak. Press it again to insert the text at the cursor."
        case nil:
            "No shortcut starts a dictation."
        }
    }
}

/// Whatever needs the user's attention before or after dictating. Shows
/// nothing when all is well.
struct DictationNotices: View {
    /// Opens Settings on the Models pane.
    var onOpenModels: () -> Void

    @Environment(DictationController.self) private var dictation
    @Environment(SpeechModelManager.self) private var speechModels

    var body: some View {
        if speechModels.selectedModel == nil {
            notice("Choose a transcription model before dictating or importing.", symbol: "exclamationmark.triangle.fill", tint: .orange) {
                Button("Choose Model", action: onOpenModels)
            }
        }
        if let error = dictation.lastError {
            notice(LocalizedStringKey(error), symbol: "xmark.octagon.fill", tint: .red)
        }
        if dictation.lastTextIsOnClipboard {
            notice(
                "The text was copied instead of inserted, because FlashWhisper does not have Accessibility access. Press ⌘V to paste it.",
                symbol: "doc.on.clipboard", tint: .orange
            )
        }
    }

    private func notice(
        _ text: LocalizedStringKey, symbol: String, tint: Color, @ViewBuilder action: () -> some View = { EmptyView() }
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            action()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// One past dictation: the start of its text, the app it went into and how
/// long ago. Clicking it opens the whole dictation.
struct DictationRow: View {
    let dictation: Dictation
    var onOpen: () -> Void
    var onDelete: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            // The row opens the detail screen; the copy button sits beside
            // that area, not inside it, so it keeps its own clicks.
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 8) {
                    if dictation.text.isEmpty {
                        Text("No voice found in recording")
                            .italic()
                            .foregroundStyle(.secondary)
                    } else {
                        // A long dictation is read on its own screen.
                        Text(verbatim: String(dictation.text.prefix(300)))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    DictationMeta(dictation: dictation, showsRelativeDate: true)
                }
                .font(.body)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !dictation.text.isEmpty {
                CopyButton { dictation.textWithSpeakers }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.primary.opacity(isHovered ? 0.04 : 0), in: RoundedRectangle(cornerRadius: 14))
        .cardBackground()
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Open", action: onOpen)
            if !dictation.text.isEmpty {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(dictation.textWithSpeakers, forType: .string)
                }
            }
            Divider()
            Button("Delete", role: .destructive, action: onDelete)
        }
    }
}

/// The app a dictation went into, when it was made and how long it is.
struct DictationMeta: View {
    let dictation: Dictation
    /// "5m ago" for a list, or the date and time for the detail screen.
    let showsRelativeDate: Bool

    var body: some View {
        HStack(spacing: 6) {
            if !dictation.appName.isEmpty {
                if let icon = AppIcons.icon(forBundleID: dictation.appBundleID) {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 14, height: 14)
                }
                Text(verbatim: dictation.appName)
                Text(verbatim: "·").foregroundStyle(.tertiary)
            }
            if showsRelativeDate {
                // Re-rendered every half minute so "1m ago" keeps counting.
                TimelineView(.periodic(from: .now, by: 30)) { _ in
                    Text(dictation.createdAt, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                }
            } else {
                Text(dictation.createdAt, format: .dateTime.month().day().hour().minute())
            }
            if dictation.duration > 0 {
                Text(verbatim: "·").foregroundStyle(.tertiary)
                Text(
                    Duration.seconds(dictation.duration.rounded(.up)),
                    format: .units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2)
                )
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

/// App icons by bundle identifier.
enum AppIcons {
    /// `nil` is kept too, for an app that is not installed. Looking an icon
    /// up asks Launch Services, which is too slow to do each time a row is
    /// drawn.
    private static var icons: [String: NSImage?] = [:]

    static func icon(forBundleID bundleID: String) -> NSImage? {
        guard !bundleID.isEmpty else { return nil }
        if let cached = icons[bundleID] { return cached }
        let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map {
            NSWorkspace.shared.icon(forFile: $0.path(percentEncoded: false))
        }
        icons[bundleID] = icon
        return icon
    }
}

extension View {
    /// The rounded, faintly filled panel used for cards on the main pages.
    func cardBackground() -> some View {
        background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.08))
            }
    }
}
