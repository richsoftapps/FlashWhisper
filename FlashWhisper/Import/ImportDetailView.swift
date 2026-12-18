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
    private static let resumeMarkerID = "resume-marker"

    @Environment(FileImportController.self) private var importer
    @Environment(SpeakerAnalysisController.self) private var speakers
    @Environment(\.modelContext) private var modelContext
    @AppStorage(SettingsKey.importTranscriptLayout) private var layout: ImportTranscriptLayout = .segments
    @State private var player = ImportedAudioPlayer()
    @State private var exportError: String?
    @State private var isRetranscribing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            toolbar
            Divider()
            // A file that is being transcribed again has both: the work shows
            // until it is done, then the file with its new transcript.
            if let job {
                running(job)
            } else if let file {
                finished(file)
            } else {
                // Cancelled or deleted from elsewhere while open.
                Color.clear.onAppear(perform: onBack)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(isPresented: $isRetranscribing) {
            if let file {
                RetranscribeSheet(file: file) { language in
                    player.unload()
                    importer.retranscribe(file, language: language)
                }
            }
        }
        .alert(
            "Could Not Export",
            isPresented: Binding { exportError != nil } set: { if !$0 { exportError = nil } }
        ) {
            Button("OK") { exportError = nil }
        } message: {
            Text(verbatim: exportError ?? "")
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Button(action: onBack) {
                Label("Home", systemImage: "chevron.left")
            }
            .keyboardShortcut(.cancelAction)
            Spacer()
            if let job {
                if case .failed = job.state {
                    Button("Try Again") { importer.retry(job.id) }
                    Button("Dismiss") {
                        importer.remove(job.id)
                        // A file transcribed again is still there to go back to.
                        if file == nil { onBack() }
                    }
                } else {
                    // Pausing keeps what is transcribed so far; cancelling does not.
                    if job.state == .transcribing, job.live != nil {
                        Button {
                            importer.pause(job.id)
                        } label: {
                            Label("Pause", systemImage: "pause.fill")
                        }
                    }
                    Button("Cancel") {
                        importer.remove(job.id)
                        if file == nil { onBack() }
                    }
                    .disabled(job.state == .pausing)
                }
            } else if let file {
                let audioURL = ImportedAudioStore.url(forFileNamed: file.audioFileName)
                if audioURL != nil {
                    Button {
                        isRetranscribing = true
                    } label: {
                        Label("Transcribe Again…", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Self.fullText(of: file, segments: file.segments), forType: .string)
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .disabled(file.transcript.isEmpty)
                Menu {
                    let formats = TranscriptExport.allCases.filter { $0.isAvailable(for: file) }
                    ForEach(formats) { format in
                        // The audio is a different kind of thing from the texts.
                        if format == .audio, formats.count > 1 { Divider() }
                        Button {
                            Task { exportError = await format.save(file) }
                        } label: {
                            Label(format.title, systemImage: format.symbolName)
                        }
                    }
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .fixedSize()
                .disabled(!TranscriptExport.allCases.contains { $0.isAvailable(for: file) })
                // The rarely used actions stay out of the way.
                Menu {
                    if let audioURL {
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
        let actions = SpeakerActions(
            rename: { file.renameSpeaker($0, to: $1) },
            playSample: player.isLoaded
                ? { speaker in
                    guard let sample = SpeakerEditing.sample(of: speaker, in: file.segments) else { return }
                    player.play(from: sample.start, until: sample.end)
                }
                : nil,
            merge: { file.mergeSpeaker($0, into: $1) }
        )
        return VStack(spacing: 0) {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        EditableImportTitle(file: file)
                        ImportedFileMeta(file: file)
                        TranscriptionModelLabel(name: file.transcriptionModelNames?.formatted(.list(type: .and)))
                    }
                    if file.pausedAt != nil {
                        PausedTranscriptionCard(file: file) {
                            player.unload()
                            importer.resume(file)
                        } onStartOver: {
                            isRetranscribing = true
                        }
                        .disabled(file.audioFileName.isEmpty)
                    }
                    // Speakers are told apart from the kept audio, per timed segment.
                    // Not while paused: resuming replaces the segments' speakers.
                    if !segments.isEmpty, !file.audioFileName.isEmpty, file.pausedAt == nil {
                        SpeakerStatusCard(
                            speakerCount: speakerCount,
                            names: speakerNames,
                            phase: speakers.phases[file.stableID],
                            editing: actions
                        ) {
                            speakers.analyze(file)
                        } onCancel: {
                            speakers.cancel(file.stableID)
                        }
                    }
                    // A file imported before segments were kept has only its text.
                    if !segments.isEmpty {
                        Picker("Transcript Layout", selection: $layout) {
                            ForEach(ImportTranscriptLayout.allCases) { layout in
                                Text(layout.title).tag(layout)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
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
                            player: player,
                            actions: actions
                        ) { index, speaker in
                            file.assignSegment(at: index, to: speaker)
                        } onEdit: { index, text in
                            file.replaceSegment(at: index, with: text)
                        } onMergeUp: { index in
                            file.mergeSegmentWithPrevious(at: index)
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
        // Splitting and joining segments moves where they start.
        .onChange(of: segments.map(\.start)) { _, starts in
            player.markers = starts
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
    static func fullText(of file: ImportedFile, segments: [Transcript.Segment]) -> String {
        segments.contains { $0.speaker != nil }
            ? SpeakerStyle.labeledTranscript(of: segments, names: file.speakerNames)
            : file.transcript
    }

    private func running(_ job: FileImportController.Job) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: job.title)
                    .font(.title2.weight(.semibold))
                if let name = job.modelName {
                    Text("Transcribing with \(name)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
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
                } else if job.state == .transcribing {
                    // Waiting for the model: shows how far its load has got.
                    ModelLoadProgressBar()
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 14)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let live = job.live, let resumedAt = live.resumedAt {
                            // A resumed transcription shows what was there
                            // before, dimmed, then a line marking where it
                            // carries on, then what is new.
                            if !live.textBefore.isEmpty {
                                Text(verbatim: live.textBefore)
                                    .foregroundStyle(.secondary)
                            }
                            ResumeMarker(position: resumedAt)
                                .id(Self.resumeMarkerID)
                            Text(verbatim: live.textSinceResuming)
                        } else {
                            Text(verbatim: job.live?.text ?? "")
                        }
                    }
                    .font(.body)
                    .lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.bottom, 28)
                    .frame(maxWidth: 720, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .id(Self.liveTextID)
                }
                .onAppear {
                    // Opens at the point it carries on from, not at the top
                    // of a transcript the user has already seen.
                    if job.live?.resumedAt != nil {
                        proxy.scrollTo(Self.resumeMarkerID, anchor: .center)
                    }
                }
                // Follow the text, so the newest words are always on screen.
                .onChange(of: job.live?.text) { old, _ in
                    // The first text of a resumed job is the old transcript:
                    // stay at the marker until something new arrives.
                    if job.live?.resumedAt != nil, job.live?.textSinceResuming.isEmpty != false {
                        if old == nil { proxy.scrollTo(Self.resumeMarkerID, anchor: .center) }
                    } else {
                        proxy.scrollTo(Self.liveTextID, anchor: .bottom)
                    }
                }
            }
        }
    }
}

/// The line in a resumed transcription between what was transcribed before
/// the pause and what is being transcribed now.
private struct ResumeMarker: View {
    /// Seconds into the audio where it carries on.
    let position: TimeInterval

    var body: some View {
        HStack(spacing: 10) {
            line
            Label("Resumed from \(ImportedFileMeta.position(position, in: position))", systemImage: "play.circle.fill")
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(Color.accentColor)
                .fixedSize()
            line
        }
        .accessibilityElement(children: .combine)
    }

    private var line: some View {
        Rectangle()
            .fill(Color.accentColor.opacity(0.35))
            .frame(height: 1)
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
    let actions: SpeakerActions
    /// Moves the segment at an index to another speaker.
    var onAssign: (Int, Int) -> Void
    /// Replaces the segment at an index with one segment per line of a text.
    var onEdit: (Int, String) -> Void
    /// Joins the segment at an index to the one before it.
    var onMergeUp: (Int) -> Void

    /// Number keys only count while this window has the keyboard, not while
    /// a popover over it is being typed in.
    @Environment(\.controlActiveState) private var controlActiveState

    /// The row under the pointer, which the number keys act on. An object,
    /// not view state, so moving the pointer does not redraw the list.
    @State private var pointer = PointedSegment()

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(segments.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 0) {
                    // A name opens each turn: where the speaker changes.
                    if let speaker = segments[index].speaker,
                       index == 0 || segments[index - 1].speaker != speaker {
                        SpeakerLabel(
                            speaker: speaker, speakerCount: speakerCount, names: speakerNames, actions: actions
                        )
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
                        onAssign: { onAssign(index, $0) },
                        onEdit: { onEdit(index, $0) },
                        onMergeUp: index > 0 ? { onMergeUp(index) } : nil,
                        onPoint: { isPointedAt in
                            // Entering the next row can be reported before
                            // leaving this one.
                            if isPointedAt {
                                pointer.index = index
                            } else if pointer.index == index {
                                pointer.index = nil
                            }
                        }
                    )
                }
            }
        }
        // Lines the times up with the title above.
        .padding(.horizontal, -8)
        .background {
            // 1, 2, 3… give the line under the pointer to that speaker. One
            // past the last speaker makes a new one, as in the menu.
            if speakerCount > 0 {
                ForEach(0...min(speakerCount, 7), id: \.self) { speaker in
                    Button {
                        if let index = pointer.index, segments.indices.contains(index) {
                            onAssign(index, speaker)
                        }
                    } label: {
                        Text(verbatim: "")
                    }
                    .keyboardShortcut(KeyEquivalent(Character(String(speaker + 1))), modifiers: [])
                    .disabled(controlActiveState != .key)
                }
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)
            }
        }
    }
}

/// Which segment row the pointer is over, if any.
@Observable
private final class PointedSegment {
    @ObservationIgnored var index: Int?
}

private struct ImportSegmentRow: View {
    let segment: Transcript.Segment
    let showsHours: Bool
    let isActive: Bool
    let speakerNames: [Int: String]
    let speakerCount: Int
    var onPlay: (() -> Void)?
    var onAssign: (Int) -> Void
    /// Replaces this segment with one segment per line of the text.
    var onEdit: (String) -> Void
    /// Joins this segment to the one before it, or `nil` for the first.
    var onMergeUp: (() -> Void)?
    /// Tells the list when the pointer enters and leaves the row.
    var onPoint: (Bool) -> Void

    @State private var isHovered = false
    @State private var isEditing = false
    @State private var draft = ""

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
        .onHover {
            isHovered = $0
            onPoint($0)
        }
        .help(onPlay == nil ? "" : "Play from here")
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .popover(isPresented: $isEditing, arrowEdge: .bottom) { editor }
        .contextMenu {
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(segment.text, forType: .string)
            }
            Divider()
            Button("Edit or Split…") {
                draft = segment.text
                isEditing = true
            }
            if let onMergeUp {
                Button("Merge with Previous", action: onMergeUp)
            }
            if speakerCount > 0 {
                // One past the last speaker makes a new one.
                Menu("Change Speaker") {
                    ForEach(0...min(speakerCount, 7), id: \.self) { speaker in
                        Button {
                            onAssign(speaker)
                        } label: {
                            // The number is the key that does the same.
                            if speaker == speakerCount {
                                Text(verbatim: "\(speaker + 1)  ") + Text("New Speaker")
                            } else {
                                Text(verbatim: "\(speaker + 1)  " + SpeakerStyle.name(for: speaker, in: speakerNames))
                            }
                        }
                        .disabled(speaker == segment.speaker)
                    }
                }
            }
        }
    }

    /// The segment's text to correct, where each line becomes a segment.
    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Edit Segment")
                .font(.headline)
            TextEditor(text: $draft)
                .font(.body)
                .lineSpacing(3)
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(width: 420, height: 130)
                .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            Text("Press Return where a new segment should start. Each line becomes its own segment.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { isEditing = false }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    isEditing = false
                    onEdit(draft)
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("Save (⌘↩)")
            }
        }
        .padding(14)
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
