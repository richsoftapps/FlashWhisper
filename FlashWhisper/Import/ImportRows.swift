//
//  ImportRows.swift
//  FlashWhisper
//

import SwiftData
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
                        if case .review = job.state {
                            Image(systemName: "rectangle.split.2x1").foregroundStyle(.tint)
                        } else if case .failed = job.state {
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

            if case .review = job.state {
                Button("Compare", action: onOpen)
                Button("Keep Original", action: onRemove)
            } else if case .failed = job.state {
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

/// A finished import, laid out like a dictation's row so the two read as one
/// list: its title, unless that is only the date, the start of its text, then
/// what kind it is and how long.
struct ImportedFileRow: View {
    let file: ImportedFile
    var onOpen: () -> Void
    var onDelete: () -> Void

    @Environment(\.recordingSearchTerm) private var searchTerm
    @Environment(\.listsOnlyMeetings) private var listsOnlyMeetings
    @Environment(ImportedAudioPlayer.self) private var player

    var body: some View {
        let isNamedByDate = file.isNamedByDate
        RecordingRow(id: file.persistentModelID, date: file.importedAt, onOpen: onOpen) {
            // "Meeting, Dec 22, 2026 at 4:18 PM" only repeats the rest of
            // the row, so the text stands in for it.
            if !isNamedByDate {
                Text(RecordingSnippet.title(file.listTitle, matching: searchTerm))
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if file.transcript.isEmpty {
                Text(file.pausedAt == nil ? "No voice found in recording"
                    : file.isNotTranscribedYet ? "Not transcribed yet" : "Transcription paused")
                    .italic()
                    .foregroundStyle(.secondary)
            } else {
                // Under a title of its own the text comes second.
                Text(RecordingSnippet.make(file.transcript, matching: searchTerm))
                    .foregroundStyle(isNamedByDate ? .primary : .secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            meta
        } actions: { isHovered in
            RecordingPlayButton(
                url: ImportedAudioStore.url(forFileNamed: file.audioFileName),
                duration: file.duration,
                isHovered: isHovered
            )
            if !file.transcript.isEmpty {
                CopyButton(text: copyText)
                    .shownOnHover(isHovered)
            }
        } menuItems: {
            menuItems
        }
    }

    /// What kind of recording it is, how long, and how many spoke.
    private var meta: some View {
        HStack(spacing: 6) {
            if !listsOnlyMeetings {
                Image(systemName: file.isMeeting ? "person.2.fill" : file.isRecording ? "mic.fill" : "doc.fill")
                    .font(.caption)
                    .accessibilityHidden(true)
                Text(file.isMeeting ? "Meeting" : file.isRecording ? "Recording" : "File")
                Text(verbatim: "·").foregroundStyle(.tertiary)
            } else {
                Text(file.importedAt, format: .dateTime.hour().minute())
                Text(verbatim: "·").foregroundStyle(.tertiary)
            }
            Text(
                Duration.seconds(file.duration.rounded()),
                format: .units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2)
            )
            if file.isMeeting {
                let speakers = Set(file.segments.compactMap(\.speaker)).sorted()
                if speakers.count > 1 {
                    Text(verbatim: "·").foregroundStyle(.tertiary)
                    if listsOnlyMeetings {
                        speakerList(speakers)
                    } else {
                        Text("\(speakers.count) speakers")
                    }
                }
            }
            if file.pausedAt != nil, !file.isNotTranscribedYet {
                Text(verbatim: "·").foregroundStyle(.tertiary)
                Label("Paused", systemImage: "pause.circle.fill")
                    .foregroundStyle(.orange)
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    /// Who spoke, each in their color of the transcript.
    private func speakerList(_ speakers: [Int]) -> some View {
        let names = file.speakerNames
        return HStack(spacing: 8) {
            ForEach(speakers.prefix(3), id: \.self) { speaker in
                HStack(spacing: 4) {
                    Circle()
                        .fill(SpeakerStyle.color(for: speaker))
                        .frame(width: 6, height: 6)
                    Text(verbatim: SpeakerStyle.name(for: speaker, in: names))
                }
            }
            if speakers.count > 3 {
                Text(verbatim: "+\(speakers.count - 3)")
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var menuItems: some View {
        Button("Open", action: onOpen)
        PlayMenuItem(url: ImportedAudioStore.url(forFileNamed: file.audioFileName), duration: file.duration, player: player)
        if !file.transcript.isEmpty {
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(copyText(), forType: .string)
            }
        }
        Divider()
        Button("Delete…", role: .destructive, action: onDelete)
    }


    /// The same text as Copy on the detail screen, speaker names included.
    private func copyText() -> String {
        file.textWithSpeakers
    }
}

/// The same as the row's play button, for the keyboard and VoiceOver, which
/// cannot point at the row to see it.
struct PlayMenuItem: View {
    let url: URL?
    let duration: TimeInterval
    /// Handed over: a menu is not sure to have the environment of its row.
    let player: ImportedAudioPlayer

    var body: some View {
        if let url, FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            Button(player.url == url && player.isPlaying ? "Pause" : "Play") {
                player.load(url, duration: duration)
                player.togglePlayback()
            }
        }
    }
}

/// Plays a recording directly from its history row, including ones without text.
struct RecordingPlayButton: View {
    let url: URL?
    let duration: TimeInterval
    let isHovered: Bool

    @Environment(ImportedAudioPlayer.self) private var player
    @State private var missingURL: URL?

    var body: some View {
        if let url, missingURL != url {
            let playing = isHovered && player.url == url && player.isPlaying
            Button {
                guard checkFile(url) else { return }
                player.load(url, duration: duration)
                player.togglePlayback()
            } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.callout)
                    .foregroundStyle(playing ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(playing ? "Pause" : "Play")
            .accessibilityLabel(playing ? "Pause" : "Play")
            .shownOnHover(isHovered)
            .onAppear { _ = checkFile(url) }
        }
    }

    // Retention can remove a meeting's audio while its filename stays in history.
    private func checkFile(_ url: URL) -> Bool {
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) { return true }
        if player.url == url { player.unload() }
        missingURL = url
        return false
    }
}

extension View {
    /// Hides a row's button until the pointer is on the row, and keeps its
    /// place, so that nothing moves when the pointer enters.
    func shownOnHover(_ isHovered: Bool) -> some View {
        opacity(isHovered ? 1 : 0)
            .allowsHitTesting(isHovered)
    }
}

/// Copies the transcript and briefly shows a checkmark.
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
                    Text("Resuming from \(TranscriptMeta.position(resumedAt, in: resumedAt))…")
                        .monospacedDigit()
                } else if let live = job.live {
                    Text(verbatim: Self.summary(of: live))
                        .monospacedDigit()
                } else if speechModels.loadState == .loading {
                    ModelLoadStatusText(showsDetail: true)
                } else {
                    Text("Transcribing…")
                }
            case .review: Text("New transcript ready to compare")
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

/// Date, duration and transcription details for a saved recording.
struct TranscriptMeta: View {
    let recording: any SavedTranscript

    var body: some View {
        HStack(spacing: 6) {
            if let dictation = recording as? Dictation, !dictation.appName.isEmpty {
                Text(verbatim: dictation.appName)
                separator
            }
            Text(verbatim: Self.dateFormatter.string(from: recording.recordedAt))
            separator
            Text(
                Duration.seconds(recording.duration.rounded()),
                format: .units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2)
            )
            if let size {
                separator
                Text(verbatim: size)
            }
            if let pausedAt = recording.pausedAt, !recording.isNotTranscribedYet {
                separator
                Label("Paused at \(Self.position(pausedAt, in: recording.duration))", systemImage: "pause.circle.fill")
                    .foregroundStyle(.orange)
            } else if recording.transcriptionSeconds > 0 {
                separator
                // How fast it went is the short version; the tooltip has the rest.
                let speed = recording.duration / recording.transcriptionSeconds
                Label {
                    Text(verbatim: speed.formatted(.number.precision(.fractionLength(speed < 10 ? 1 : 0))) + "×")
                } icon: {
                    Image(systemName: "bolt.fill").imageScale(.small)
                }
                .labelStyle(.titleAndIcon)
                .help("Transcribed in \(ImportJobStatus.time(recording.transcriptionSeconds)), \(speed.formatted(.number.precision(.fractionLength(1))))× faster than real time")
            }
            if let models = recording.transcriptionModelNames, !models.isEmpty {
                separator
                TranscriptionModelLabel(names: models)
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    private var separator: some View {
        Text(verbatim: "·").foregroundStyle(.tertiary)
    }

    /// How much text there is, like "9,412 words".
    private var size: String? {
        let text = recording.transcript
        guard !text.isEmpty else { return nil }
        // Words mean little in languages written without spaces.
        if CohereAudio.looksSpaceless(text) {
            return String(localized: "\(text.count) characters")
        }
        return String(localized: "\(text.split(whereSeparator: \.isWhitespace).count) words")
    }

    /// "Today at 2:27 AM", "Yesterday at…", then a full date.
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    /// A position in the audio, like "12:30", with hours for a long recording.
    static func position(_ seconds: TimeInterval, in duration: TimeInterval) -> String {
        Duration.seconds(seconds.rounded(.down))
            .formatted(.time(pattern: duration >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}

/// Shown on a file whose transcription was paused: how far it got, and the
/// two ways on from there.
struct PausedTranscriptionCard: View {
    let recording: any SavedTranscript
    /// Carries on from where it stopped.
    var onResume: () -> Void
    /// Transcribes the whole file again.
    var onStartOver: () -> Void

    var body: some View {
        // Cancelled before the first word: there is nothing to carry on from.
        let isNew = recording.isNotTranscribedYet
        HStack(spacing: 10) {
            Image(systemName: isNew ? "waveform" : "pause.circle.fill")
                .foregroundStyle(isNew ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
            VStack(alignment: .leading, spacing: 1) {
                Text(isNew ? "Not transcribed yet" : "Transcription paused")
                    .font(.callout.weight(.medium))
                Text(isNew ? "The recording is saved." : "Transcribed up to \(TranscriptMeta.position(recording.pausedAt ?? 0, in: recording.duration)) of \(TranscriptMeta.position(recording.duration, in: recording.duration))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 8)
            if !isNew { Button("Start Over…", action: onStartOver) }
            Button(isNew ? "Transcribe" : "Resume", action: onResume)
                .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .cardBackground()
    }
}

/// Click a recording title to rename it.
struct EditableRecordingTitle: View {
    let recording: any SavedTranscript

    @State private var draft = ""
    @State private var isHovered = false
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("Title", text: $draft, axis: .vertical)
            .textFieldStyle(.plain)
            .font(.title2.weight(.semibold))
            .focused($isFocused)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(
                .primary.opacity(isFocused ? 0.08 : isHovered ? 0.05 : 0),
                in: RoundedRectangle(cornerRadius: 6)
            )
            // The text stays where a plain title would be.
            .padding(.horizontal, -6)
            .padding(.vertical, -3)
            .onHover { isHovered = $0 }
            .help("Rename")
            .onSubmit { isFocused = false }
            .onExitCommand {
                draft = recording.title
                isFocused = false
            }
            .onChange(of: isFocused) { _, focused in
                if !focused { commit() }
            }
            .onChange(of: recording.title, initial: true) { _, title in
                if !isFocused { draft = title }
            }
    }

    private func commit() {
        let title = draft.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        // An empty title would leave nothing to find the file by.
        if !title.isEmpty { recording.title = title }
        draft = recording.title
    }
}
