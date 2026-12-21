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

/// A finished import, laid out like a dictation's row so the two read as one
/// list, with its title on top: the start of its text, then an icon and a
/// name for where it came from, how long ago it was imported and how long it is.
struct ImportedFileRow: View {
    let file: ImportedFile
    var onOpen: () -> Void
    var onDelete: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            // Keep the playback and copy buttons outside the detail link.
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: file.title)
                        .fontWeight(.semibold)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.bottom, -3)
                    if file.transcript.isEmpty {
                        Text(file.pausedAt == nil ? "No voice found in recording" : "Transcription paused")
                            .italic()
                            .foregroundStyle(.secondary)
                    } else {
                        // A few lines are shown; an hour of text is not laid out for them.
                        Text(verbatim: String(file.transcript.prefix(300)))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    HStack(spacing: 6) {
                        // Like a dictation's row: an icon and a name for
                        // where it came from, when, and how long. A recorded
                        // meeting and an imported file are told apart here.
                        if file.isMeeting {
                            Label("Meeting", systemImage: "person.2.fill")
                                .labelStyle(RecordingKindLabelStyle())
                                .foregroundStyle(.tint)
                        } else {
                            Label("File", systemImage: "doc.fill")
                                .labelStyle(RecordingKindLabelStyle())
                        }
                        Group {
                            Text(verbatim: "·").foregroundStyle(.tertiary)
                            // Re-rendered every half minute so "1m ago" keeps counting.
                            TimelineView(.periodic(from: .now, by: 30)) { _ in
                                Text(file.importedAt, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                            }
                            Text(verbatim: "·").foregroundStyle(.tertiary)
                            Text(
                                Duration.seconds(file.duration.rounded()),
                                format: .units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2)
                            )
                            if file.isMeeting {
                                let speakerCount = Set(file.segments.compactMap(\.speaker)).count
                                if speakerCount > 0 {
                                    Text(verbatim: "·").foregroundStyle(.tertiary)
                                    Text("\(speakerCount) speakers")
                                }
                            }
                            if file.pausedAt != nil {
                                Text(verbatim: "·").foregroundStyle(.tertiary)
                                Label("Paused", systemImage: "pause.circle.fill")
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                .font(.body)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            RecordingPlayButton(
                url: ImportedAudioStore.url(forFileNamed: file.audioFileName),
                duration: file.duration,
                isHovered: isHovered
            )
            if !file.transcript.isEmpty {
                CopyButton(text: copyText)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        // Stands in for a chevron: the row lights up as something to click.
        .background(.primary.opacity(isHovered ? 0.04 : 0), in: RoundedRectangle(cornerRadius: 14))
        .cardBackground()
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Open", action: onOpen)
            if !file.transcript.isEmpty {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(copyText(), forType: .string)
                }
            }
            Divider()
            Button("Delete", role: .destructive, action: onDelete)
        }
    }


    /// The same text as Copy on the detail screen, speaker names included.
    private func copyText() -> String {
        ImportDetailView.fullText(of: file, segments: file.segments)
    }
}

/// The kind of a recording in its row: a small icon close to its name.
struct RecordingKindLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
                .font(.caption)
                .frame(width: 16)
            configuration.title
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
            // Keep the text and Copy button in place when the pointer enters.
            .opacity(isHovered ? 1 : 0)
            .allowsHitTesting(isHovered)
            .disabled(!isHovered)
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
            Text(verbatim: Self.dateFormatter.string(from: file.importedAt))
            separator
            Text(
                Duration.seconds(file.duration.rounded()),
                format: .units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2)
            )
            if let size {
                separator
                Text(verbatim: size)
            }
            if let pausedAt = file.pausedAt {
                separator
                Label("Paused at \(Self.position(pausedAt, in: file.duration))", systemImage: "pause.circle.fill")
                    .foregroundStyle(.orange)
            } else if file.transcriptionSeconds > 0 {
                separator
                // How fast it went is the short version; the tooltip has the rest.
                let speed = file.duration / file.transcriptionSeconds
                Label {
                    Text(verbatim: speed.formatted(.number.precision(.fractionLength(speed < 10 ? 1 : 0))) + "×")
                } icon: {
                    Image(systemName: "bolt.fill").imageScale(.small)
                }
                .labelStyle(.titleAndIcon)
                .help("Transcribed in \(ImportJobStatus.time(file.transcriptionSeconds)), \(speed.formatted(.number.precision(.fractionLength(1))))× faster than real time")
            }
            if let models = file.transcriptionModelNames, !models.isEmpty {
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
        let text = file.transcript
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

/// The title of an imported file, which can be clicked and typed over to
/// rename it.
struct EditableImportTitle: View {
    @Bindable var file: ImportedFile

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
                draft = file.title
                isFocused = false
            }
            .onChange(of: isFocused) { _, focused in
                if !focused { commit() }
            }
            .onChange(of: file.title, initial: true) { _, title in
                if !isFocused { draft = title }
            }
    }

    private func commit() {
        let title = draft.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        // An empty title would leave nothing to find the file by.
        if !title.isEmpty { file.title = title }
        draft = file.title
    }
}
