//
//  ImportRows.swift
//  FlashWhisper
//

import SwiftUI

// MARK: - Rows

/// An import that is waiting, running or failed.
struct ImportJobRow: View {
    let job: FileImportController.Job
    var onOpen: () -> Void
    var onPause: () -> Void
    var onRetry: () -> Void
    var onRemove: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            // The row opens the detail screen; its buttons sit beside that
            // area, not inside it, so they keep their own clicks.
            Button(action: onOpen) {
                HStack(alignment: .top, spacing: 12) {
                    Group {
                        if case .failed = job.state {
                            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .frame(width: 18)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: job.title)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        ImportJobStatus(job: job)
                        if job.live == nil, job.state == .transcribing {
                            // Waiting for the model: shows how far its load has got.
                            ModelLoadProgressBar()
                                .padding(.top, 3)
                        }
                        if let live = job.live {
                            ProgressView(value: live.fraction)
                                .padding(.top, 3)
                            if !live.text.isEmpty {
                                // The newest words stay in view: the head is cut.
                                Text(verbatim: String(live.text.suffix(400)))
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .truncationMode(.head)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.top, 3)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if case .failed = job.state {
                Button("Try Again", action: onRetry)
                Button("Dismiss", action: onRemove)
            } else {
                // Pausing keeps what is transcribed so far; cancelling does not.
                if job.state == .transcribing, job.live != nil {
                    Button("Pause", action: onPause)
                }
                Button("Cancel", action: onRemove)
                    .disabled(job.state == .pausing)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .cardBackground()
    }
}

/// A finished import: its title, the start of its transcript, how long it is
/// and when it was imported. Everything else is on the detail screen.
struct ImportedFileRow: View {
    let file: ImportedFile
    var onOpen: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 12) {
            // The row opens the detail screen; the copy button sits beside
            // that area, not inside it, so it keeps its own clicks.
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: file.title)
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if file.transcript.isEmpty {
                        Text("No voice found in recording")
                            .italic()
                            .foregroundStyle(.secondary)
                    } else {
                        // Two lines are shown; an hour of text is not laid out for them.
                        Text(verbatim: String(file.transcript.prefix(400)))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    HStack(spacing: 6) {
                        Image(systemName: "waveform")
                            .font(.caption)
                        Text(Duration.seconds(file.duration.rounded()), format: file.duration >= 3600
                            ? .time(pattern: .hourMinuteSecond) : .time(pattern: .minuteSecond))
                            .monospacedDigit()
                        Text(verbatim: "·")
                        // Re-rendered every half minute so "1m ago" keeps counting.
                        TimelineView(.periodic(from: .now, by: 30)) { _ in
                            Text(file.importedAt, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !file.transcript.isEmpty {
                // The same text as Copy on the detail screen, speaker names included.
                CopyButton { ImportDetailView.fullText(of: file, segments: file.segments) }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        // Stands in for a chevron: the row lights up as something to click.
        .background(.primary.opacity(isHovered ? 0.04 : 0), in: RoundedRectangle(cornerRadius: 14))
        .cardBackground()
        .onHover { isHovered = $0 }
    }
}

/// Copies a transcript to the clipboard straight from a list row, and shows a
/// checkmark for a moment to confirm it.
struct CopyButton: View {
    /// The text to copy, read only when the button is clicked.
    var text: () -> String

    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text(), forType: .string)
            copied = true
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.callout)
                .foregroundStyle(copied ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Copy")
        .accessibilityLabel("Copy")
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}

// MARK: - Shared pieces

/// One line saying what an import job is doing.
struct ImportJobStatus: View {
    let job: FileImportController.Job

    @Environment(SpeechModelManager.self) private var speechModels

    var body: some View {
        Group {
            switch job.state {
            case .waiting: Text("Waiting…")
            case .extractingAudio: Text("Extracting audio…")
            case .readingAudio: Text("Reading audio…")
            case .transcribing:
                if let live = job.live, live.speed == nil, let resumedAt = live.resumedAt {
                    // Nothing new yet: the audio is being read or the model loaded.
                    Text("Resuming from \(ImportedFileMeta.position(resumedAt, in: resumedAt))…")
                        .monospacedDigit()
                } else if let live = job.live {
                    Text(verbatim: Self.summary(of: live))
                        .monospacedDigit()
                } else if speechModels.loadState == .loading {
                    ModelLoadStatusText(showsDetail: true)
                } else {
                    Text("Transcribing…")
                }
            case .pausing: Text("Pausing…")
            case .failed(let message): Text(verbatim: message)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// For example "42% · 18.5× speed · 0:12 elapsed · 0:16 left".
    static func summary(of live: FileImportController.Live) -> String {
        var parts = [live.fraction.formatted(.percent.precision(.fractionLength(0)))]
        if let speed = live.speed {
            parts.append(String(localized: "\(speed.formatted(.number.precision(.fractionLength(1))))× speed"))
        }
        parts.append(String(localized: "\(time(live.elapsed)) elapsed"))
        if let remaining = live.remaining, live.fraction < 1 {
            parts.append(String(localized: "\(time(remaining)) left"))
        }
        return parts.joined(separator: " · ")
    }

    static func time(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds.rounded()).formatted(.time(pattern: .minuteSecond))
    }
}

/// Length, import date and transcription speed of an imported file.
struct ImportedFileMeta: View {
    let file: ImportedFile

    var body: some View {
        HStack(spacing: 6) {
            Text(Duration.seconds(file.duration.rounded()), format: file.duration >= 3600
                ? .time(pattern: .hourMinuteSecond) : .time(pattern: .minuteSecond))
            Text(verbatim: "·").foregroundStyle(.tertiary)
            Text(file.importedAt, format: .dateTime.month().day().hour().minute())
            if let pausedAt = file.pausedAt {
                Text(verbatim: "·").foregroundStyle(.tertiary)
                Label("Paused at \(Self.position(pausedAt, in: file.duration))", systemImage: "pause.circle.fill")
                    .foregroundStyle(.orange)
            } else if file.transcriptionSeconds > 0 {
                Text(verbatim: "·").foregroundStyle(.tertiary)
                Text("Transcribed in \(ImportJobStatus.time(file.transcriptionSeconds)) (\((file.duration / file.transcriptionSeconds).formatted(.number.precision(.fractionLength(1))))× speed)")
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    /// A position in the audio, like "12:30", with hours for a long file.
    static func position(_ seconds: TimeInterval, in duration: TimeInterval) -> String {
        Duration.seconds(seconds.rounded(.down))
            .formatted(.time(pattern: duration >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}

/// Shown on a file whose transcription was paused: how far it got, and the
/// two ways on from there.
struct PausedTranscriptionCard: View {
    let file: ImportedFile
    /// Carries on from where it stopped.
    var onResume: () -> Void
    /// Transcribes the whole file again.
    var onStartOver: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "pause.circle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("Transcription paused")
                    .font(.callout.weight(.medium))
                Text("Transcribed up to \(ImportedFileMeta.position(file.pausedAt ?? 0, in: file.duration)) of \(ImportedFileMeta.position(file.duration, in: file.duration))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 8)
            Button("Start Over…", action: onStartOver)
            Button("Resume", action: onResume)
                .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .cardBackground()
    }
}
