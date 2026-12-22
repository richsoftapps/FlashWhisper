//
//  HomeActions.swift
//  FlashWhisper
//

import SwiftUI

/// The end of Home's header: importing, and while a recording runs, started
/// from the File menu or with its shortcut, the button that stops it.
struct HomeActions: View {
    @Environment(AppNavigation.self) private var navigation
    @Environment(VoiceRecordingController.self) private var recording

    var body: some View {
        HStack(spacing: 8) {
            Button { navigation.importFiles() } label: {
                Image(systemName: "square.and.arrow.down")
                    .headerIcon()
            }
            .buttonStyle(.plain)
            .help("Import audio or video files (⌘O). You can also drop them on the window.")
            .accessibilityLabel("Import")
            if recording.phase != .idle {
                RecordButton()
                    .controlSize(.large)
            }
        }
        .lineLimit(1)
        .fixedSize()
    }
}

extension View {
    /// The round, faintly filled look of an icon button in a page's header,
    /// as tall as the search field next to it.
    func headerIcon(isHovered: Bool = false) -> some View {
        font(.system(size: 15, weight: .medium))
            .foregroundStyle(isHovered ? .primary : .secondary)
            .frame(width: SearchField.height, height: SearchField.height)
            .background(.primary.opacity(0.06), in: Circle())
            .contentShape(Circle())
    }
}

/// Starts recording the microphone, and while it records shows for how long
/// and stops it.
private struct RecordButton: View {
    @Environment(VoiceRecordingController.self) private var recording
    @State private var shortcuts = ShortcutStore.shared

    var body: some View {
        Button {
            Task { await recording.toggle() }
        } label: {
            switch recording.phase {
            case .idle, .starting:
                Label("Record", systemImage: "record.circle")
            case .recording:
                HStack(spacing: 6) {
                    Image(systemName: "stop.fill")
                    RecordingTime(recording: recording)
                }
            case .saving:
                Text("Saving…")
            }
        }
        // The one thing to start from here stands out from the rest.
        .buttonStyle(.borderedProminent)
        .tint(.red)
        .disabled(recording.isBusy)
        .help(help)
        .accessibilityLabel(recording.isRecording ? "Stop Recording" : "Record")
    }

    private var help: LocalizedStringKey {
        if recording.isRecording { return "Stop and transcribe the recording" }
        guard let shortcut = shortcuts.shortcut(for: .toggleRecording) else {
            return "Record the microphone, and transcribe it when you stop"
        }
        return "Record the microphone, and transcribe it when you stop (\(shortcut.label))"
    }
}
