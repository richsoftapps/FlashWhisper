//
//  DictationViews.swift
//  FlashWhisper
//

import SwiftData
import SwiftUI

/// Clicking the idle banner opens Settings. Dictation itself starts from
/// the shortcut so the app receiving the text stays in front.
struct DictationBanner: View {
    let showsHint: Bool
    @Environment(SpeechModelManager.self) private var models
    @Environment(PermissionsModel.self) private var permissions

    @Environment(DictationController.self) private var dictation
    @Environment(AppNavigation.self) private var navigation
    @State private var shortcuts = ShortcutStore.shared
    @State private var isHovered = false

    var body: some View {
        switch dictation.phase {
        case .idle where !showsHint:
            EmptyView()
        case .idle where models.selectedModel == nil:
            // The notice above the page says so, with a button.
            EmptyView()
        case .idle where !permissions.requiredPermissionsGranted:
            Button { navigation.openSettings(.permissions) } label: {
                banner(symbol: "mic") {
                    Text("Set up dictation").fontWeight(.medium)
                    Spacer()
                    Image(systemName: "chevron.right")
                }
            }.buttonStyle(.plain)
        case .idle:
            Button { navigation.openSettings(.shortcuts) } label: {
                banner(symbol: "mic.fill") {
                    HStack(spacing: 10) {
                        if let primary = shortcuts.primary {
                            HStack(spacing: 6) {
                                Text(primary.isHeld ? "Hold" : "Press")
                                ShortcutKeycaps(shortcut: primary.shortcut)
                                Text("to dictate")
                            }
                            .font(.body.weight(.medium))
                            .accessibilityElement()
                            .accessibilityLabel(primary.isHeld
                                ? Text("Hold \(primary.shortcut.label) to dictate")
                                : Text("Press \(primary.shortcut.label) to dictate"))
                            Text(primary.isHeld
                                ? (shortcuts.tapsToDictate ? "Works in any app. Or tap to start and stop." : "Works in any app. Release to insert the text.")
                                : "Works in any app. Press again to insert the text.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Set a shortcut to dictate").fontWeight(.medium)
                            Text("Choose a shortcut to use in any app.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(.plain)
            .help("Change the dictation shortcut")
            .onHover { isHovered = $0 }
        case .recording:
            banner(symbol: dictation.noMicrophoneSignal ? "mic.slash.fill" : "mic.fill") {
                if dictation.noMicrophoneSignal {
                    Text("No microphone signal").font(.headline)
                } else {
                    Text("Dictating…").font(.headline)
                    Waveform(levels: dictation.levels, color: .secondary)
                        .frame(width: 72, height: 18)
                }
                Spacer()
                Button("Cancel") { dictation.cancel() }
                Button("Finish") { dictation.finish() }
            }
        case .transcribing:
            banner(symbol: "waveform") {
                Text("Transcribing…").font(.headline)
                Spacer()
                ProgressView().controlSize(.small)
                Button("Cancel") { dictation.cancel() }
            }
        }
    }

    private func banner(symbol: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            content()
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(.primary.opacity(isHovered ? 0.08 : 0.05), in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
    }
}

/// Whatever needs the user's attention before or after dictating. Shows
/// nothing when all is well.
struct DictationNotices: View {
    /// Opens Settings on the Models pane.
    var onOpenModels: () -> Void

    @Environment(DictationController.self) private var dictation
    @Environment(SpeechModelManager.self) private var speechModels
    @Environment(AppNavigation.self) private var navigation
    @AppStorage(SettingsKey.microphoneUID) private var microphoneUID = ""

    /// Of the model on its way, if there is one.
    private var downloadProgress: Double? {
        for model in speechModels.models {
            switch speechModels.installState(of: model) {
            case .downloading(let progress): return progress
            case .preparing: return 1
            default: continue
            }
        }
        return nil
    }

    var body: some View {
        if speechModels.selectedModel == nil, let progress = downloadProgress {
            // It is put in use by itself, so there is nothing to choose.
            Notice(
                text: "The model is downloading (\(progress, format: .percent.precision(.fractionLength(0)))). You can dictate and import once it is ready.",
                symbolName: "arrow.down.circle.fill", tint: .secondary
            )
        } else if speechModels.selectedModel == nil {
            Notice(
                text: "Choose a transcription model before dictating or importing.",
                symbolName: "exclamationmark.triangle.fill", tint: .orange
            ) {
                Button("Choose Model", action: onOpenModels)
            }
        }
        if let error = dictation.lastError {
            Notice(text: "\(error)", symbolName: "xmark.octagon.fill", tint: .red, onDismiss: dictation.dismissError) {
                if let failed = dictation.failedDictation, failed.modelContext != nil, !failed.isDeleted {
                    Button("Show Recording") {
                        navigation.open(failed)
                        dictation.dismissError()
                    }
                }
            }
        }
        // Nothing left to say once another microphone is in use.
        if let microphone = dictation.silentMicrophone,
           microphone == ConnectedMicrophones.shared.nameInUse(for: microphoneUID) {
            Notice(
                text: "No sound came from \(microphone). Check that it is not muted, or choose another microphone.",
                symbolName: "mic.slash.fill", tint: .orange, onDismiss: dictation.dismissSilentMicrophone
            ) {
                Menu("Change Microphone") {
                    MicrophoneOptions()
                        .pickerStyle(.inline)
                        .labelsHidden()
                }
                .fixedSize()
            }
        }
        if dictation.lastTextIsOnClipboard {
            Notice(
                text: "The text was copied instead of inserted, because FlashWhisper does not have Accessibility access. Press ⌘V to paste it.",
                symbolName: "doc.on.clipboard", tint: .secondary, onDismiss: dictation.dismissClipboardNotice
            )
        }
    }
}

/// One past dictation: the start of its text, the app it went into and
/// how long it is. Clicking it opens the whole dictation.
struct DictationRow: View {
    let dictation: Dictation
    var onOpen: () -> Void
    var onDelete: () -> Void

    @Environment(\.recordingSearchTerm) private var searchTerm
    @Environment(ImportedAudioPlayer.self) private var player

    var body: some View {
        RecordingRow(id: dictation.persistentModelID, date: dictation.createdAt, onOpen: onOpen) {
            if let title = dictation.customTitle {
                Text(RecordingSnippet.make(title, matching: searchTerm))
                    .fontWeight(.semibold)
                    .lineLimit(1)
            }
            if dictation.text.isEmpty {
                Text(dictation.pausedAt != nil ? "Transcription paused"
                    : dictation.transcriptionFailed ? "Transcription failed" : "No voice found in recording")
                    .italic()
                    .foregroundStyle(.secondary)
            } else {
                // A long dictation is read on its own screen.
                Text(RecordingSnippet.make(dictation.text, matching: searchTerm))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            DictationMeta(dictation: dictation)
        } actions: { isHovered in
            RecordingPlayButton(
                url: DictationAudioStore.url(forFileNamed: dictation.audioFileName),
                duration: dictation.duration,
                isHovered: isHovered
            )
            if !dictation.text.isEmpty {
                CopyButton { dictation.textWithSpeakers }
                    .shownOnHover(isHovered)
            }
        } menuItems: {
            menuItems
        }
    }

    @ViewBuilder
    private var menuItems: some View {
        Button("Open", action: onOpen)
        PlayMenuItem(url: DictationAudioStore.url(forFileNamed: dictation.audioFileName), duration: dictation.duration, player: player)
        if !dictation.text.isEmpty {
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(dictation.textWithSpeakers, forType: .string)
            }
        }
        Divider()
        Button("Delete…", role: .destructive, action: onDelete)
    }
}

/// The app a dictation went into, when it was made and how long it is.
struct DictationMeta: View {
    let dictation: Dictation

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
            if dictation.duration > 0 {
                if !dictation.appName.isEmpty {
                    Text(verbatim: "·").foregroundStyle(.tertiary)
                }
                Text(
                    Duration.seconds(dictation.duration.rounded(.up)),
                    format: .units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2)
                )
            }
            if dictation.pausedAt != nil {
                Label("Paused", systemImage: "pause.circle.fill")
                    .foregroundStyle(.orange)
            }
        }
        .font(.subheadline)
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

    /// The icon of an app that calls are made in, by its name in
    /// `MeetingCallDetector`. `nil` if it is not installed.
    static func icon(forCallApp name: String) -> NSImage? {
        MeetingCallDetector.bundleIDs(ofAppNamed: name).lazy.compactMap { icon(forBundleID: $0) }.first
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
