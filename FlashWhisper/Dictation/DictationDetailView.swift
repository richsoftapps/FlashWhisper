//
//  DictationDetailView.swift
//  FlashWhisper
//

import SwiftData
import SwiftUI

extension Dictation {
    /// History and Copy include speaker labels. The original insert stays intact.
    @MainActor var textWithSpeakers: String {
        let segments = segments
        guard segments.contains(where: { $0.speaker != nil }) else { return text }
        return SpeakerStyle.labeledTranscript(of: segments, names: speakerNames)
    }
}

/// The detail screen of one dictation: all of its text, to read, select and
/// copy, with where and when it was dictated.
struct DictationDetailView: View {
    let dictation: Dictation
    var onBack: () -> Void

    @Environment(SpeakerAnalysisController.self) private var speakers
    @State private var player = ImportedAudioPlayer()

    var body: some View {
        let segments = dictation.segments
        VStack(alignment: .leading, spacing: 0) {
            toolbar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Dictation")
                            .font(.title2.weight(.semibold))
                        HStack(spacing: 6) {
                            DictationMeta(dictation: dictation, showsRelativeDate: false)
                            ForEach(details, id: \.self) { detail in
                                Text(verbatim: "·").foregroundStyle(.tertiary)
                                Text(verbatim: detail)
                            }
                            if let model = dictation.transcriptionModelName {
                                Text(verbatim: "·").foregroundStyle(.tertiary)
                                TranscriptionModelLabel(names: [model])
                            }
                        }
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                    if !segments.isEmpty, !dictation.audioFileName.isEmpty {
                        SpeakerStatusCard(
                            recording: dictation,
                            speakerCount: (segments.compactMap(\.speaker).max() ?? -1) + 1,
                            editing: SpeakerActions(recording: dictation, player: player)
                        )
                    }
                    if dictation.text.isEmpty {
                        Text("No voice found in recording")
                            .italic()
                            .foregroundStyle(.secondary)
                    } else {
                        Text(verbatim: dictation.textWithSpeakers)
                            .font(.title3)
                            .lineSpacing(6)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if player.isLoaded {
                        DictationPlayerBar(player: player, waveform: Array(dictation.waveformData ?? Data()))
                    }
                }
                .padding(28)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: dictation.audioFileName) {
            // A dictation made before recordings were kept has none to play.
            if let url = DictationAudioStore.url(forFileNamed: dictation.audioFileName),
               FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
                player.load(url, duration: dictation.duration)
            } else {
                player.unload()
            }
        }
        .onDisappear {
            player.unload()
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Button(action: onBack) {
                Label("Home", systemImage: "chevron.left")
            }
            .keyboardShortcut(.cancelAction)
            Spacer()
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(dictation.textWithSpeakers, forType: .string)
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            .disabled(dictation.text.isEmpty)
            Menu {
                Button(role: .destructive) {
                    player.unload()
                    speakers.cancel(dictation)
                    dictation.delete()
                    onBack()
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            } label: {
                Label("More", systemImage: "ellipsis")
            }
            .labelStyle(.iconOnly)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    /// How much text came out of the recording.
    private var details: [String] {
        var details: [String] = []
        if !dictation.text.isEmpty {
            // Words mean little in languages written without spaces.
            if CohereAudio.looksSpaceless(dictation.text) {
                details.append(String(localized: "\(dictation.text.count) characters"))
            } else {
                let words = dictation.text.split(whereSeparator: \.isWhitespace).count
                details.append(String(localized: "\(words) words"))
            }
        }
        return details
    }
}

/// Plays a dictation's recording: a play button, the recording's waveform,
/// which fills in as it plays and can be clicked or dragged to move, and the
/// time.
private struct DictationPlayerBar: View {
    let player: ImportedAudioPlayer
    /// One byte per bar; empty draws a flat line.
    let waveform: [UInt8]

    var body: some View {
        HStack(spacing: 14) {
            Button {
                player.togglePlayback()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")

            WaveformScrubber(
                waveform: waveform,
                progress: player.duration > 0 ? player.currentTime / player.duration : 0
            ) { fraction in
                player.seek(to: fraction * player.duration)
            }
            .frame(height: 34)

            // The length at rest, the position once it has moved.
            Text(verbatim: Self.time(player.currentTime > 0 ? player.currentTime : player.duration))
                .font(.callout.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: 36, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .cardBackground()
    }

    private static func time(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: .minuteSecond))
    }
}

/// A recording's loudness as thin bars. The part already played is brighter.
private struct WaveformScrubber: View {
    let waveform: [UInt8]
    /// How much has been played, from 0 to 1.
    let progress: Double
    /// Moves playback to a fraction of the recording.
    var onSeek: (Double) -> Void

    var body: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                let step: CGFloat = 4
                let count = max(1, Int(size.width / step))
                for bar in 0..<count {
                    // As many bars as fit, each standing for its share of the
                    // stored ones.
                    let level: CGFloat = waveform.isEmpty
                        ? 0
                        : CGFloat(waveform[bar * waveform.count / count]) / 255
                    let height = max(2, level * size.height)
                    let rect = CGRect(
                        x: CGFloat(bar) * step, y: (size.height - height) / 2, width: 2, height: height
                    )
                    let isPlayed = Double(bar) / Double(count) < progress
                    context.fill(
                        Path(roundedRect: rect, cornerRadius: 1),
                        with: .color(.primary.opacity(isPlayed ? 0.85 : 0.3))
                    )
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { value in
                    guard geometry.size.width > 0 else { return }
                    onSeek(min(max(value.location.x / geometry.size.width, 0), 1))
                }
            )
        }
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
    }
}
