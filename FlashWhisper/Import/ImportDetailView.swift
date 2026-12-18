//
//  ImportDetailView.swift
//  FlashWhisper
//

import SwiftData
import SwiftUI

/// How the transcript of a finished import is laid out.
enum ImportTranscriptLayout: String, CaseIterable, Identifiable {
    /// One timed part per row.
    case segments
    /// One block of text, which can be selected as a whole.
    case fullText

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .segments: "Segments"
        case .fullText: "Full Text"
        }
    }
}

/// The detail screen of one import: live progress and text while it is being
/// transcribed, then the finished transcript with a player for its audio.
struct ImportDetailView: View {
    /// The import while it is waiting, running or failed.
    let job: FileImportController.Job?
    /// The saved result, once the import has finished.
    let file: ImportedFile?
    var onBack: () -> Void

    private static let liveTextID = "live-text"

    @Environment(FileImportController.self) private var importer
    @Environment(SpeakerAnalysisController.self) private var speakers
    @Environment(\.modelContext) private var modelContext
    @AppStorage(SettingsKey.importTranscriptLayout) private var layout: ImportTranscriptLayout = .segments
    @State private var player = ImportedAudioPlayer()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            toolbar
            Divider()
            if let file {
                finished(file)
            } else if let job {
                running(job)
            } else {
                // Cancelled or deleted from elsewhere while open.
                Color.clear.onAppear(perform: onBack)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Button(action: onBack) {
                Label("Home", systemImage: "chevron.left")
            }
            .keyboardShortcut(.cancelAction)
            Spacer()
            if let file {
                // A file imported before segments were kept has only its text.
                if !file.segments.isEmpty {
                    Picker("Transcript Layout", selection: $layout) {
                        ForEach(ImportTranscriptLayout.allCases) { layout in
                            Text(layout.title).tag(layout)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Self.fullText(of: file, segments: file.segments), forType: .string)
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .disabled(file.transcript.isEmpty)
                // The rarely used actions stay out of the way.
                Menu {
                    if let audioURL = ImportedAudioStore.url(forFileNamed: file.audioFileName) {
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([audioURL])
                        } label: {
                            Label("Show Audio", systemImage: "waveform")
                        }
                        Divider()
                    }
                    Button(role: .destructive) {
                        player.unload()
                        ImportedAudioStore.delete(fileNamed: file.audioFileName)
                        modelContext.delete(file)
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
            } else if let job {
                if case .failed = job.state {
                    Button("Try Again") { importer.retry(job.id) }
                    Button("Dismiss") {
                        importer.remove(job.id)
                        onBack()
                    }
                } else {
                    Button("Cancel") {
                        importer.remove(job.id)
                        onBack()
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func finished(_ file: ImportedFile) -> some View {
        let segments = file.segments
        let speakerNames = file.speakerNames
        let speakerCount = (segments.compactMap(\.speaker).max() ?? -1) + 1
        let showsHours = file.duration >= 3600
        return VStack(spacing: 0) {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: file.title)
                            .font(.title2.weight(.semibold))
                            .textSelection(.enabled)
                        ImportedFileMeta(file: file)
                    }
                    // Speakers are told apart from the kept audio, per timed segment.
                    if !segments.isEmpty, !file.audioFileName.isEmpty {
                        SpeakerStatusCard(
                            speakerCount: speakerCount,
                            names: speakerNames,
                            phase: speakers.phases[file.stableID]
                        ) {
                            speakers.analyze(file)
                        } onCancel: {
                            speakers.cancel(file.stableID)
                        } onRename: { speaker, name in
                            var names = file.speakerNames
                            names[speaker] = name.isEmpty ? nil : name
                            file.speakerNames = names
                        }
                    }
                    if file.transcript.isEmpty {
                        Text("No voice found in recording")
                            .italic()
                            .foregroundStyle(.secondary)
                    } else if layout == .segments, !segments.isEmpty {
                        ImportSegmentList(
                            segments: segments,
                            speakerNames: speakerNames,
                            speakerCount: speakerCount,
                            showsHours: showsHours,
                            player: player
                        ) { index, speaker in
                            var changed = file.segments
                            guard changed.indices.contains(index) else { return }
                            changed[index].speaker = speaker
                            file.segments = changed
                        }
                    } else {
                        Text(verbatim: Self.fullText(of: file, segments: segments))
                            .font(.body)
                            .lineSpacing(4)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(28)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            // Keep the segment being played on screen, whether playback got
            // there by itself or by a jump.
            .onChange(of: player.activeMarker) { _, active in
                guard layout == .segments, let active else { return }
                withAnimation(.easeInOut(duration: 0.25)) {
                    proxy.scrollTo(active)
                }
            }
            }
            if player.isLoaded {
                Divider()
                ImportPlayerBar(player: player, showsHours: showsHours)
            }
        }
        .task(id: file.audioFileName) {
            player.markers = segments.map(\.start)
            if let url = ImportedAudioStore.url(forFileNamed: file.audioFileName),
               FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
                player.load(url, duration: file.duration)
            } else {
                player.unload()
            }
        }
        .onDisappear {
            player.unload()
        }
    }

    /// The transcript as one text, with speaker names once they are known.
    private static func fullText(of file: ImportedFile, segments: [Transcript.Segment]) -> String {
        segments.contains { $0.speaker != nil }
            ? SpeakerStyle.labeledTranscript(of: segments, names: file.speakerNames)
            : file.transcript
    }

    private func running(_ job: FileImportController.Job) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: job.title)
                    .font(.title2.weight(.semibold))
                HStack(spacing: 8) {
                    if case .failed = job.state {
                        Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                    } else if job.live == nil {
                        ProgressView().controlSize(.small)
                    }
                    ImportJobStatus(job: job)
                        .font(.callout)
                }
                if let live = job.live {
                    ProgressView(value: live.fraction)
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 14)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)

            ScrollViewReader { proxy in
                ScrollView {
                    Text(verbatim: job.live?.text ?? "")
                        .font(.body)
                        .lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 28)
                        .padding(.bottom, 28)
                        .frame(maxWidth: 720, alignment: .leading)
                        .frame(maxWidth: .infinity)
                        .id(Self.liveTextID)
                }
                // Follow the text, so the newest words are always on screen.
                .onChange(of: job.live?.text) {
                    proxy.scrollTo(Self.liveTextID, anchor: .bottom)
                }
            }
        }
    }
}

/// The transcript as one row per timed segment. Clicking anywhere on a row
/// plays from its start, and the row being played is highlighted.
private struct ImportSegmentList: View {
    let segments: [Transcript.Segment]
    let speakerNames: [Int: String]
    /// Number of speakers found, or 0 if speakers have not been told apart.
    let speakerCount: Int
    /// Whether times need an hours part.
    let showsHours: Bool
    let player: ImportedAudioPlayer
    /// Moves the segment at an index to another speaker.
    var onAssign: (Int, Int) -> Void

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(segments.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 0) {
                    // A name opens each turn: where the speaker changes.
                    if let speaker = segments[index].speaker,
                       index == 0 || segments[index - 1].speaker != speaker {
                        SpeakerLabel(speaker: speaker, names: speakerNames)
                            .padding(.horizontal, 8)
                            .padding(.top, index == 0 ? 0 : 16)
                            .padding(.bottom, 4)
                    }
                    ImportSegmentRow(
                        segment: segments[index],
                        showsHours: showsHours,
                        isActive: player.isLoaded && player.activeMarker == index,
                        speakerNames: speakerNames,
                        speakerCount: speakerCount,
                        // Without audio there is nowhere to jump to.
                        onPlay: player.isLoaded ? { player.play(fromMarker: index) } : nil,
                        onAssign: { onAssign(index, $0) }
                    )
                }
            }
        }
        // Lines the times up with the title above.
        .padding(.horizontal, -8)
    }
}

private struct ImportSegmentRow: View {
    let segment: Transcript.Segment
    let showsHours: Bool
    let isActive: Bool
    let speakerNames: [Int: String]
    let speakerCount: Int
    var onPlay: (() -> Void)?
    var onAssign: (Int) -> Void

    @State private var isHovered = false

    var body: some View {
        // The whole row is the click target, so its text is not selectable
        // here; the Full Text layout and Copy are for that.
        Button {
            onPlay?()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                // The time stays quiet until the row is pointed at or played,
                // so the text is what the eye lands on.
                Text(verbatim: ImportPlayerBar.time(segment.start, showsHours: showsHours))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(timeStyle)
                    .frame(width: showsHours ? 52 : 38, alignment: .leading)
                Text(verbatim: segment.text)
                    .font(.body)
                    .lineSpacing(4)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(background, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .disabled(onPlay == nil)
        .onHover { isHovered = $0 }
        .help(onPlay == nil ? "" : "Play from here")
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .contextMenu {
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(segment.text, forType: .string)
            }
            if speakerCount > 0 {
                // One past the last speaker makes a new one.
                Menu("Change Speaker") {
                    ForEach(0...min(speakerCount, 7), id: \.self) { speaker in
                        Button {
                            onAssign(speaker)
                        } label: {
                            if speaker == speakerCount {
                                Text("New Speaker")
                            } else {
                                Text(verbatim: SpeakerStyle.name(for: speaker, in: speakerNames))
                            }
                        }
                        .disabled(speaker == segment.speaker)
                    }
                }
            }
        }
    }

    private var timeStyle: AnyShapeStyle {
        if isActive { return AnyShapeStyle(Color.accentColor) }
        return isHovered && onPlay != nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary)
    }

    private var background: Color {
        if isActive { return Color.accentColor.opacity(0.14) }
        return isHovered && onPlay != nil ? Color.primary.opacity(0.06) : .clear
    }
}

/// Playback controls for the audio of an imported file.
private struct ImportPlayerBar: View {
    let player: ImportedAudioPlayer
    let showsHours: Bool

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                if !player.markers.isEmpty {
                    Button {
                        player.skipToPreviousMarker()
                    } label: {
                        Label("Previous Segment", systemImage: "backward.end.fill")
                    }
                    .keyboardShortcut(.upArrow, modifiers: .command)
                    .help("Previous Segment (⌘↑)")
                }
                Button {
                    player.skip(by: -10)
                } label: {
                    Label("Back 10 Seconds", systemImage: "gobackward.10")
                }
                Button {
                    player.togglePlayback()
                } label: {
                    Label(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .frame(width: 22)
                }
                .keyboardShortcut(.space, modifiers: [])
                Button {
                    player.skip(by: 10)
                } label: {
                    Label("Forward 10 Seconds", systemImage: "goforward.10")
                }
                if !player.markers.isEmpty {
                    Button {
                        player.skipToNextMarker()
                    } label: {
                        Label("Next Segment", systemImage: "forward.end.fill")
                    }
                    .keyboardShortcut(.downArrow, modifiers: .command)
                    .help("Next Segment (⌘↓)")
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)

            Text(verbatim: Self.time(player.currentTime, showsHours: showsHours))
                .frame(width: showsHours ? 62 : 44, alignment: .trailing)
            Slider(
                value: Binding { player.currentTime } set: { player.seek(to: $0) },
                in: 0...max(player.duration, 0.1)
            )
            .controlSize(.small)
            Text(verbatim: Self.time(player.duration, showsHours: showsHours))
                .frame(width: showsHours ? 62 : 44, alignment: .leading)

            Picker("Playback Speed", selection: Binding { player.rate } set: { player.setRate($0) }) {
                ForEach(ImportedAudioPlayer.rates, id: \.self) { rate in
                    Text(verbatim: rate.formatted(.number.precision(.fractionLength(0...2))) + "×").tag(rate)
                }
            }
            .labelsHidden()
            .fixedSize()
            .help("Playback Speed")
        }
        .font(.callout)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    /// A position in the audio, like "1:05" or "1:02:05".
    static func time(_ seconds: TimeInterval, showsHours: Bool) -> String {
        Duration.seconds(seconds.rounded(.down))
            .formatted(.time(pattern: showsHours ? .hourMinuteSecond : .minuteSecond))
    }
}
