//
//  HomeTiles.swift
//  FlashWhisper
//

import SwiftUI

/// The things to do, side by side at the top of Home: dictate, record and
/// import files.
struct HomeTiles: View {
    @Environment(AppNavigation.self) private var navigation

    var body: some View {
        HStack(spacing: 12) {
            DictateTile()
            RecordTile()
            HomeTile(
                title: "Import Files", subtitle: "Audio or video, or drop it here",
                symbolName: "square.and.arrow.down.fill"
            ) {
                navigation.importFiles()
            } accessory: {
                Keycap(label: "⌘O")
            }
        }
    }
}

/// Starts recording the microphone, and while it records shows for how long
/// and stops it.
private struct RecordTile: View {
    @Environment(VoiceRecordingController.self) private var recording
    @State private var shortcuts = ShortcutStore.shared

    var body: some View {
        HomeTile(
            title: "Record",
            subtitle: subtitle,
            symbolName: recording.isRecording ? "stop.fill" : "record.circle",
            tint: recording.isRecording ? .red : .blue
        ) {
            Task { await recording.toggle() }
        } accessory: {
            switch recording.phase {
            case .idle:
                if let shortcut = shortcuts.shortcut(for: .toggleRecording) {
                    ShortcutKeycaps(shortcut: shortcut)
                }
            case .recording:
                RecordingTime(recording: recording)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.red)
            case .starting, .saving:
                ProgressView().controlSize(.small)
            }
        }
        .disabled(recording.isBusy)
        .help("Records the microphone and transcribes it when you stop")
    }

    private var subtitle: LocalizedStringKey {
        switch recording.phase {
        case .idle, .starting: "Transcribed when you stop"
        case .recording: recording.isPaused ? "Paused. Click to finish" : "Click to finish"
        case .saving: "Saving the recording…"
        }
    }
}

/// An icon with what it does under it, and in the corner its shortcut or its
/// progress.
struct HomeTile<Accessory: View>: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let symbolName: String
    var tint: Color = .blue
    var action: () -> Void
    @ViewBuilder var accessory: Accessory

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: symbolName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(tint.gradient, in: RoundedRectangle(cornerRadius: 9))
                    Spacer(minLength: 0)
                    accessory
                }
                .frame(height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .minimumScaleFactor(0.85)
                }
                .lineLimit(1)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .background(.primary.opacity(isHovered ? 0.09 : 0.05), in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.08))
        }
        .onHover { isHovered = $0 }
    }
}
