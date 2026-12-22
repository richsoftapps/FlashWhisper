//
//  DictationViews.swift
//  FlashWhisper
//

import SwiftUI

/// How to dictate, and what is happening while a dictation runs. It is not a
/// button that starts one: the text goes into the app in front, which would be
/// this one. Clicking the shortcut opens the shortcuts in Settings.
struct DictationHint: View {
    @Environment(DictationController.self) private var dictation
    @Environment(AppNavigation.self) private var navigation
    @State private var shortcuts = ShortcutStore.shared

    var body: some View {
        switch dictation.phase {
        case .idle:
            Button { navigation.openSettings(.shortcuts) } label: {
                HStack(spacing: 6) {
                    if let primary = shortcuts.primary {
                        Text(primary.isHeld ? "Hold" : "Press")
                        ShortcutKeycaps(shortcut: primary.shortcut)
                        Text("in any app to dictate")
                    } else {
                        Text("Set a shortcut to dictate in any app")
                    }
                }
                .font(.callout)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(help)
        case .recording:
            HStack(spacing: 10) {
                if dictation.noMicrophoneSignal {
                    Label("No microphone signal", systemImage: "mic.slash")
                } else {
                    Waveform(levels: dictation.levels, color: .accentColor)
                        .frame(width: 72, height: 22)
                    Text("Dictating…")
                }
                Button("Finish") { dictation.finish() }
                    .controlSize(.small)
            }
            .font(.callout)
        case .transcribing:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Transcribing…")
            }
            .font(.callout)
        }
    }

    private var help: LocalizedStringKey {
        switch shortcuts.primary {
        case (_, true)?: "Release it to insert the text at the cursor. Click to change the shortcut."
        case (_, false)?: "Press it again to insert the text at the cursor. Click to change the shortcut."
        case nil: "No shortcut starts a dictation. Click to set one."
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
            Notice(
                text: "Choose a transcription model before dictating or importing.",
                symbolName: "exclamationmark.triangle.fill", tint: .orange
            ) {
                Button("Choose Model", action: onOpenModels)
            }
        }
        if let error = dictation.lastError {
            Notice(text: LocalizedStringKey(error), symbolName: "xmark.octagon.fill", tint: .red)
        }
        if dictation.lastTextIsOnClipboard {
            Notice(
                text: "The text was copied instead of inserted, because FlashWhisper does not have Accessibility access. Press ⌘V to paste it.",
                symbolName: "doc.on.clipboard", tint: .orange
            )
        }
    }
}

/// One past dictation: the start of its text, the app it went into and
/// how long it is, after the time. Clicking it opens the whole dictation.
struct DictationRow: View {
    let dictation: Dictation
    var onOpen: () -> Void
    var onDelete: () -> Void

    @Environment(\.recordingSearchTerm) private var searchTerm
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 12) {
            // Keep the playback and copy buttons outside the detail link.
            RecordingLink(date: dictation.createdAt, action: onOpen) {
                VStack(alignment: .leading, spacing: 4) {
                    if dictation.text.isEmpty {
                        Text("No voice found in recording")
                            .italic()
                            .foregroundStyle(.secondary)
                    } else {
                        // A long dictation is read on its own screen.
                        Text(RecordingSnippet.make(dictation.text, matching: searchTerm))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    DictationMeta(dictation: dictation, showsDate: false)
                }
            }

            RecordingPlayButton(
                url: DictationAudioStore.url(forFileNamed: dictation.audioFileName),
                duration: dictation.duration,
                isHovered: isHovered
            )
            if !dictation.text.isEmpty {
                CopyButton { dictation.textWithSpeakers }
                    .shownOnHover(isHovered)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.primary.opacity(isHovered ? 0.04 : 0))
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
    /// Not in a list, whose rows begin with the time.
    let showsDate: Bool

    var body: some View {
        HStack(spacing: 6) {
            if !dictation.appName.isEmpty {
                if let icon = AppIcons.icon(forBundleID: dictation.appBundleID) {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 14, height: 14)
                }
                Text(verbatim: dictation.appName)
            }
            if showsDate {
                if !dictation.appName.isEmpty {
                    Text(verbatim: "·").foregroundStyle(.tertiary)
                }
                Text(dictation.createdAt, format: .dateTime.month().day().hour().minute())
            }
            if dictation.duration > 0 {
                if showsDate || !dictation.appName.isEmpty {
                    Text(verbatim: "·").foregroundStyle(.tertiary)
                }
                Text(
                    Duration.seconds(dictation.duration.rounded(.up)),
                    format: .units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2)
                )
            }
        }
        // In a row it is under the text, and a step smaller.
        .font(showsDate ? .callout : .subheadline)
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
