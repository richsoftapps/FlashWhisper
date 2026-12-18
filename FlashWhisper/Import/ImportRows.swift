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
                Button("Cancel", action: onRemove)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .cardBackground()
    }
}

/// A finished import: its title, the start of its transcript and its details.
struct ImportedFileRow: View {
    let file: ImportedFile
    var onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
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
                    ImportedFileMeta(file: file)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cardBackground()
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
                if let live = job.live {
                    Text(verbatim: Self.summary(of: live))
                        .monospacedDigit()
                } else if speechModels.loadState == .loading {
                    Text("Loading model…")
                } else {
                    Text("Transcribing…")
                }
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
            if file.transcriptionSeconds > 0 {
                Text(verbatim: "·").foregroundStyle(.tertiary)
                Text("Transcribed in \(ImportJobStatus.time(file.transcriptionSeconds)) (\((file.duration / file.transcriptionSeconds).formatted(.number.precision(.fractionLength(1))))× speed)")
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}
