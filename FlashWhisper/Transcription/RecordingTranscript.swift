//
//  RecordingTranscript.swift
//  FlashWhisper
//

import SwiftData
import SwiftUI

/// How a saved transcript is laid out.
enum TranscriptLayout: String, CaseIterable, Identifiable {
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

/// Timed text, speaker correction and synchronized playback for saved recordings.
struct RecordingTranscript<Header: View>: View {
    let recording: any SavedTranscript
    let player: ImportedAudioPlayer
    let waveform: [UInt8]
    let find: TranscriptFind
    /// Whether the notes and bookmarks are beside the text.
    let showsPanel: Bool
    /// Asks how to transcribe it again.
    var onRetranscribe: () -> Void
    @ViewBuilder var header: Header

    @Environment(\.recordingSearchTerm) private var incomingSearch
    @Environment(\.undoManager) private var undoManager
    @State private var revealed: Int?
    /// Whether the text has little room, as beside the panel in a small window.
    @State private var isCompact = false
    @AppStorage(SettingsKey.transcriptPanelPage) private var panelPage: TranscriptPanelPage = .notes
    @State private var snapshot: (input: NotesInput, notes: MeetingNotes)?
    @State private var history = CorrectionHistory()
    @AppStorage(SettingsKey.importTranscriptLayout) private var layout: TranscriptLayout = .segments

    /// A single extraction drives the review panel and the labels beside its sources.
    private struct NotesInput: Equatable, Sendable {
        let recordingID: PersistentIdentifier
        let text: String
        let segments: [Transcript.Segment]
        let marks: [TranscriptBookmark]
        let reviews: [MeetingReview]
        let names: [Int: String]
    }

    var body: some View {
        let text = recording.transcript
        let segments = recording.segments
        let speakerNames = recording.speakerNames
        let speakerCount = (segments.compactMap(\.speaker).max() ?? -1) + 1
        let actions = SpeakerActions(recording: recording, player: player) {
            history.mergeSpeaker(recording, $0, into: $1, undoManager: undoManager)
        }
        let showsHours = recording.duration >= 3600
        let search = TranscriptSearch(segments: segments, query: find.query, speaker: find.speaker, body: text)
        let current = find.current(in: search)
        let speakers = Set(segments.compactMap(\.speaker)).sorted()
        let searching = !search.term.isEmpty || find.speaker != nil
        let marks = recording.bookmarks
        let bookmarks = Set(marks.filter { $0.kind == .bookmark }.compactMap { $0.index(in: segments) })
        let reviews = recording.noteReviews
        // Keep extraction lazy for recordings with no visible annotations.
        let needsNotes = (showsPanel && panelPage == .notes) || marks.contains { $0.kind != .bookmark }
            || reviews.contains { $0.text != nil }
        let input = needsNotes ? NotesInput(recordingID: recording.persistentModelID, text: text, segments: segments,
                                           marks: marks, reviews: reviews, names: speakerNames) : nil
        let refreshing = snapshot?.input != input
        let sameSource = snapshot?.input.recordingID == input?.recordingID
            && snapshot?.input.text == text && snapshot?.input.segments == segments
        let notes = sameSource ? snapshot?.notes : nil
        let markers = notes?.markers ?? [:]
        let showingSource = segments.isEmpty && (revealed != nil || !markers.isEmpty)
        let showsSegments = ((layout == .segments && !segments.isEmpty) || searching || showingSource) && !text.isEmpty

        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                if !text.isEmpty {
                    if find.isVisible {
                        TranscriptFindBar(
                            recording: recording, search: search, history: history, speakers: speakers, find: find
                        )
                    }
                    CorrectionBar(recording: recording, history: history)
                    if find.isVisible { Divider() }
                }
                HStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            header
                            // Resuming replaces the partial transcript's speaker assignments.
                            if !segments.isEmpty, recording.pausedAt == nil, player.isLoaded {
                                SpeakerStatusCard(
                                    recording: recording, speakerCount: speakerCount, editing: actions,
                                    showsSegments: showsSegments
                                )
                            }
                            if let warning = TranscriptExport.omissionMessage(search.document.omittedSentences) {
                                Label(warning, systemImage: "captions.bubble").font(.callout).foregroundStyle(.secondary)
                            }
                            if text.isEmpty {
                                if let meeting = recording as? ImportedFile, meeting.isMeeting,
                                   meeting.existingAudioURL == nil, meeting.pausedAt == nil {
                                    Label("No speech was transcribed. The meeting audio is no longer available.",
                                          systemImage: "exclamationmark.triangle")
                                        .foregroundStyle(.secondary)
                                } else if recording.pausedAt == nil {
                                    EmptyTranscript(recording: recording, onRetranscribe: onRetranscribe)
                                }
                            } else if showsSegments {
                                TranscriptSegmentList(
                                    segments: segments, search: search, current: current?.id,
                                    selected: searching ? current?.row : revealed, bookmarks: bookmarks, markers: markers,
                                    isCompact: isCompact,
                                    onMark: { time, kind in recording.mark(at: time, as: kind) },
                                    onUnmark: { index in
                                        recording.bookmarks.removeAll { $0.kind == .bookmark && $0.index(in: segments) == index }
                                    },
                                    speakerNames: speakerNames,
                                    speakerCount: speakerCount,
                                    showsHours: showsHours,
                                    player: player,
                                    actions: actions,
                                    onAssign: { history.assign(recording, index: $0, to: $1, undoManager: undoManager) },
                                    onEdit: { history.edit(recording, index: $0, text: $1, undoManager: undoManager) },
                                    onMergeUp: { history.mergeUp(recording, index: $0, undoManager: undoManager) }
                                )
                            } else {
                                Text(verbatim: recording.textWithSpeakers)
                                    .font(.body)
                                    .lineSpacing(4)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(isCompact ? 20 : 28)
                        .frame(maxWidth: 720, alignment: .leading)
                        .frame(maxWidth: .infinity)
                    }
                    .onGeometryChange(for: Bool.self) { $0.size.width < 520 } action: { isCompact = $0 }
                    .onAppear { find.show(incomingSearch) }
                    .onChange(of: speakers) {
                        if let speaker = find.speaker, !speakers.contains(speaker) { find.speaker = nil }
                    }
                    .onChange(of: current?.row, initial: true) { _, row in
                        guard let row else { return }
                        revealed = nil
                        Task { @MainActor in
                            await Task.yield()
                            if find.current(in: search)?.row == row {
                                proxy.scrollTo(TranscriptSegmentID(index: row), anchor: .center)
                            }
                        }
                    }
                    .onChange(of: player.activeMarker) { _, active in
                        guard !searching, showsSegments, player.isLoaded, let active else { return }
                        // What was picked in the panel comes to the middle.
                        // Playback then moves on from it, and so does the highlight.
                        let isPicked = revealed == active
                        if !isPicked { revealed = nil }
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo(TranscriptSegmentID(index: active), anchor: isPicked ? .center : nil)
                        }
                    }
                    if showsPanel {
                        Divider()
                        TranscriptNotesPanel(
                            recording: recording, player: player, page: $panelPage, notes: notes, refreshing: refreshing
                        ) { index, time in
                            find.close()
                            find.speaker = nil
                            layout = .segments
                            Task { @MainActor in
                                await Task.yield()
                                revealed = index
                                proxy.scrollTo(TranscriptSegmentID(index: index), anchor: .center)
                                if let time, player.isLoaded { player.seek(to: time); player.play() }
                            }
                        }
                    }
                }
                if player.isLoaded {
                    Divider()
                    TranscriptPlayerBar(player: player, showsHours: showsHours, segments: segments, waveform: waveform)
                }
            }
        }
        .background { if !text.isEmpty { TranscriptFindShortcuts(find: find) } }
        .task(id: input) {
            guard let input else { snapshot = nil; return }
            // Editing a bookmark writes every keystroke. Wait for a pause before re-reading the transcript.
            if showsPanel, panelPage == .bookmarks {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
            }
            let notes = await Task.detached(priority: .userInitiated) {
                MeetingNotes(segments: input.segments, names: input.names, marks: input.marks,
                             reviews: input.reviews, transcript: input.text)
            }.value
            guard !Task.isCancelled else { return }
            snapshot = (input, notes)
        }
        .onChange(of: recording.persistentModelID) {
            undoManager?.removeAllActions(withTarget: history)
            history = CorrectionHistory()
            find.close()
            find.speaker = nil
            find.show(incomingSearch)
            revealed = nil
        }
        .onDisappear {
            undoManager?.removeAllActions(withTarget: history)
            find.close()
        }
        // Splitting and joining segments moves the playback markers.
        .onChange(of: segments.map(\.start), initial: true) { _, starts in
            player.markers = starts
        }
    }
}

/// What to do about a recording without any text.
private struct EmptyTranscript: View {
    let recording: any SavedTranscript
    var onRetranscribe: () -> Void

    @AppStorage(SettingsKey.dictationLanguage) private var language = ""

    var body: some View {
        let failed = (recording as? Dictation)?.transcriptionFailed == true
        VStack(alignment: .leading, spacing: 6) {
            Text(failed ? "Transcription failed" : "No voice found in recording")
                .font(.headline)
            if recording.existingAudioURL != nil {
                advice(failed: failed)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Transcribe Again…", action: onRetranscribe)
                    .padding(.top, 6)
            }
        }
    }

    private func advice(failed: Bool) -> Text {
        if failed { return Text("The audio was kept, so you do not have to say it again.") }
        if language.isEmpty { return Text("If someone was speaking, try another model, or name the language.") }
        let name = Locale.current.localizedString(forLanguageCode: language) ?? language
        return Text("If someone was speaking, try another model or language. Your language is set to \(name).")
    }
}

/// The transcript as one row per timed segment. Clicking anywhere on a row
/// plays from its start, and the row being played is highlighted.
private struct TranscriptSegmentList: View {
    let segments: [Transcript.Segment]
    let search: TranscriptSearch
    let current: Int?
    let selected: Int?
    let bookmarks: Set<Int>
    let markers: [Int: [MeetingNotes.Marker]]
    let isCompact: Bool
    var onMark: (TimeInterval, TranscriptBookmark.Kind) -> Void
    /// Takes the bookmark off the segment at an index.
    var onUnmark: (Int) -> Void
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
            ForEach(search.rows.map(TranscriptSegmentID.init), id: \.self) { id in
                let index = id.index
                if index < 0 {
                    VStack(alignment: .leading, spacing: 4) {
                        if let labels = markers[index] { TranscriptNoteLabels(markers: labels) }
                        Text("No timing").font(.caption).foregroundStyle(.secondary)
                        Text(search.highlighted(row: index, current: current))
                            .textSelection(.enabled)
                    }
                    .padding(8)
                    .background(selected == index ? Color.accentColor.opacity(0.15) : .clear)
                } else {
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
                        TranscriptSegmentRow(
                            segment: search.document.displaySegment(at: index),
                            displayText: search.highlighted(row: index, current: current),
                            bookmarked: bookmarks.contains(index),
                            markers: markers[index] ?? [],
                            isCompact: isCompact,
                            onMark: { onMark(segments[index].start, $0) },
                            onUnmark: { onUnmark(index) },
                            showsHours: showsHours,
                            isActive: selected == index || (player.isLoaded && player.activeMarker == index),
                            speakerNames: speakerNames,
                            speakerCount: speakerCount,
                            // Without audio there is nowhere to jump to.
                            onPlay: player.isLoaded ? { player.play(fromMarker: index) } : nil,
                            onAssign: { onAssign(index, $0) },
                            onEdit: { onEdit(index, $0) },
                            onMergeUp: search.document.separator(before: index) != nil ? { onMergeUp(index) } : nil,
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
        }
        // Lines the times up with the title above.
        .padding(.horizontal, -8)
        .background {
            // 1, 2, 3… give the line under the pointer to that speaker. One
            // past the last speaker makes a new one, as in the menu.
            if speakerCount > 0 {
                ForEach(0...min(speakerCount, 7), id: \.self) { speaker in
                    Button {
                        // A number typed into a field is not meant for the line
                        // the pointer happens to be over.
                        guard (NSApp.keyWindow?.firstResponder as? NSTextView)?.isEditable != true else { return }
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

/// Names a segment row to scroll to. A type of its own, because a bare
/// number is also the name of other views in the same scroll view, such as
/// the number-key buttons behind the list, and scrolling would go to those.
private struct TranscriptSegmentID: Hashable {
    let index: Int
}

/// Which segment row the pointer is over, if any.
@Observable
private final class PointedSegment {
    @ObservationIgnored var index: Int?
}

private struct TranscriptSegmentRow: View {
    let segment: Transcript.Segment
    let displayText: AttributedString
    let bookmarked: Bool
    let markers: [MeetingNotes.Marker]
    let isCompact: Bool
    var onMark: (TranscriptBookmark.Kind) -> Void
    var onUnmark: () -> Void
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
    /// The buttons are made the first time the pointer is on the row, and then
    /// stay: taking them away would close the menu of the last one.
    @State private var hasActions = false
    @State private var isEditing = false
    @State private var draft = ""

    private static let actionWidth: CGFloat = 24

    var body: some View {
        line
        // Over the text, not beside it, so that it can use the whole width.
        .overlay(alignment: .topTrailing) { rowActions }
        .onHover {
            isHovered = $0
            if $0 { hasActions = true }
            onPoint($0)
        }
        .appPopover(isPresented: $isEditing) { editor }
        .contextMenu { menuItems }
    }

    /// Bookmark, edit and everything else, while the pointer is on the row. A
    /// bookmark stays to be seen.
    private var rowActions: some View {
        HStack(spacing: 0) {
            if hasActions || bookmarked {
                let isShown = isHovered || isEditing
                Button(action: toggleBookmark) {
                    rowIcon(bookmarked ? "bookmark.fill" : "bookmark")
                        .foregroundStyle(bookmarked ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                }
                .help(bookmarked ? "Remove Bookmark" : "Bookmark")
                .opacity(isShown || bookmarked ? 1 : 0)
                if hasActions {
                    Group {
                        Button(action: edit) { rowIcon("pencil") }
                            .help("Edit or Split…")
                        Menu { menuItems } label: { rowIcon("ellipsis") }
                            .menuStyle(.button)
                            .menuIndicator(.hidden)
                            .help("More")
                    }
                    .foregroundStyle(.secondary)
                    .opacity(isShown ? 1 : 0)
                    .allowsHitTesting(isShown)
                } else if !isCompact {
                    Color.clear.frame(width: Self.actionWidth * 2, height: 1)
                }
            }
        }
        .buttonStyle(.plain)
        .background {
            // Without room of their own they are over the end of the first line.
            if isCompact, isHovered {
                RoundedRectangle(cornerRadius: 6).fill(Color.contentBackground)
                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.15)) }
            }
        }
        .padding(.trailing, 4)
        .padding(.top, 1)
        .accessibilityHidden(true)
    }

    private func rowIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.callout)
            .frame(width: Self.actionWidth, height: 22)
            .contentShape(Rectangle())
    }

    private func toggleBookmark() {
        if bookmarked { onUnmark() } else { onMark(.bookmark) }
    }

    private func edit() {
        draft = segment.text
        isEditing = true
    }

    @ViewBuilder
    private var menuItems: some View {
        Button("Copy") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(segment.text, forType: .string)
        }
        Divider()
        Menu("Mark this segment") {
            ForEach(TranscriptBookmark.Kind.allCases, id: \.self) { kind in
                Button { onMark(kind) } label: { Label(kind.title, systemImage: kind.symbol) }
            }
        }
        Button("Edit or Split…", action: edit)
        if let onMergeUp {
            Button("Merge with Previous", action: onMergeUp)
        }
        if speakerCount > 0 {
            Divider()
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

    private var line: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            // It is what plays: the text is left to be selected.
            Button { onPlay?() } label: {
                HStack(spacing: 3) {
                    if onPlay != nil {
                        Image(systemName: "play.fill")
                            .font(.system(size: 7))
                            .opacity(isHovered || isActive ? 1 : 0)
                    }
                    Text(verbatim: TranscriptPlayerBar.time(segment.start, showsHours: showsHours))
                        .font(.caption)
                        .monospacedDigit()
                }
                .foregroundStyle(isActive ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                .frame(width: showsHours ? 62 : 48, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Without audio there is nothing to play.
            .allowsHitTesting(onPlay != nil)
            .help(onPlay == nil ? "" : "Play from here")
            .accessibilityLabel(onPlay == nil ? "Time" : "Play from here")
            .accessibilityRemoveTraits(onPlay == nil ? .isButton : [])
            .accessibilityValue(TranscriptPlayerBar.time(segment.start, showsHours: showsHours))
            VStack(alignment: .leading, spacing: 5) {
                Text(displayText)
                    .font(.body)
                    .lineSpacing(4)
                    .multilineTextAlignment(.leading)
                    .textSelection(.enabled)
                    .accessibilityValue(bookmarked ? Text("Bookmark") : Text(verbatim: ""))
                    .accessibilityAddTraits(isActive ? .isSelected : [])
                    .accessibilityActions {
                        Button(bookmarked ? "Remove Bookmark" : "Bookmark", action: toggleBookmark)
                        Button("Edit or Split…", action: edit)
                    }
                if !markers.isEmpty { TranscriptNoteLabels(markers: markers) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Kept free, so that the text does not move when the buttons come.
            if !isCompact {
                Color.clear.frame(width: Self.actionWidth * 3 - 6, height: 1)
            } else if bookmarked {
                Color.clear.frame(width: Self.actionWidth - 10, height: 1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(background, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(RoundedRectangle(cornerRadius: 6))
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

    private var background: Color {
        if isActive { return Color.accentColor.opacity(0.14) }
        return isHovered && onPlay != nil ? Color.primary.opacity(0.06) : .clear
    }
}

/// Playback controls for a saved recording: the timeline on top,
/// the transport centered under it, the speed at its side.
private struct TranscriptPlayerBar: View {
    let player: ImportedAudioPlayer
    let showsHours: Bool
    /// Drawn on the timeline in each speaker's color.
    var segments: [Transcript.Segment] = []
    /// The audio's loudness, one byte per bar; empty draws a flat line.
    var waveform: [UInt8] = []

    /// Whether the time on the right counts down instead of showing the length.
    @AppStorage(SettingsKey.playerShowsRemainingTime) private var showsRemaining = false

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 10) {
                Text(verbatim: Self.time(player.currentTime, showsHours: showsHours))
                    .frame(width: timeWidth, alignment: .trailing)
                PlayerTimeline(player: player, segments: segments, waveform: waveform, showsHours: showsHours)
                Button {
                    showsRemaining.toggle()
                } label: {
                    Text(verbatim: showsRemaining
                        ? "−" + Self.time(player.duration - player.currentTime, showsHours: showsHours)
                        : Self.time(player.duration, showsHours: showsHours))
                        .frame(width: timeWidth + 8, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(showsRemaining ? "Show Total Time" : "Show Time Remaining")
            }

            ZStack {
                transport
                HStack {
                    speedMenu
                    Spacer()
                }
            }
        }
        .font(.callout)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private var timeWidth: CGFloat { showsHours ? 62 : 44 }

    private var transport: some View {
        HStack(spacing: 14) {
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
                    .font(.title3)
            }
            .keyboardShortcut(.leftArrow, modifiers: [])
            .help("Back 10 Seconds (←)")
            Button {
                player.togglePlayback()
            } label: {
                Label(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.85))
                    .frame(width: 34, height: 34)
                    .background(.primary.opacity(0.08), in: Circle())
                    .contentShape(Circle())
            }
            .keyboardShortcut(.space, modifiers: [])
            .help(player.isPlaying ? "Pause (Space)" : "Play (Space)")
            Button {
                player.skip(by: 10)
            } label: {
                Label("Forward 10 Seconds", systemImage: "goforward.10")
                    .font(.title3)
            }
            .keyboardShortcut(.rightArrow, modifiers: [])
            .help("Forward 10 Seconds (→)")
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
        .buttonStyle(.plain)
    }

    /// The speed as a small button that says what it is set to. Kept from
    /// one file to the next.
    private var speedMenu: some View {
        Menu {
            Picker("Playback Speed", selection: Binding { player.rate } set: { player.setRate($0) }) {
                ForEach(ImportedAudioPlayer.rates, id: \.self) { rate in
                    Text(verbatim: Self.speed(rate)).tag(rate)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Text(verbatim: Self.speed(player.rate))
                .font(.caption.weight(.semibold))
                .foregroundStyle(player.rate == 1 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.primary.opacity(0.07), in: Capsule())
                .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Playback Speed")
    }

    private static func speed(_ rate: Float) -> String {
        rate.formatted(.number.precision(.fractionLength(0...2))) + "×"
    }

    /// A position in the audio, like "1:05" or "1:02:05".
    static func time(_ seconds: TimeInterval, showsHours: Bool) -> String {
        Duration.seconds(max(seconds, 0).rounded(.down))
            .formatted(.time(pattern: showsHours ? .hourMinuteSecond : .minuteSecond))
    }
}

/// The audio as a waveform to click or drag: how loud it is where, who is
/// talking in each speaker's color, how far playback has got, and the time
/// under the pointer.
private struct PlayerTimeline: View {
    let player: ImportedAudioPlayer
    let segments: [Transcript.Segment]
    /// One byte per bar; empty draws a flat line.
    let waveform: [UInt8]
    let showsHours: Bool

    /// Where the pointer is over the bar, as a fraction of its width.
    @State private var hover: Double?
    /// The position being dragged to, which the playhead follows at once.
    @State private var scrub: Double?

    private static let height: CGFloat = 30
    private static let barWidth: CGFloat = 2
    private static let barStep: CGFloat = 3

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let duration = max(player.duration, 0.1)
            let progress = scrub ?? min(max(player.currentTime / duration, 0), 1)
            ZStack(alignment: .leading) {
                Canvas { context, size in
                    let count = max(1, Int(size.width / Self.barStep))
                    let spoken = segments.filter { $0.speaker != nil }.sorted { $0.start < $1.start }
                    // Bars and segments both run forward in time, so the
                    // segment under a bar is found by walking on from the last.
                    var next = 0
                    for bar in 0..<count {
                        // As many bars as fit, each as tall as the loudest of
                        // the stored ones it stands for.
                        var level: CGFloat = 0
                        if !waveform.isEmpty {
                            let first = bar * waveform.count / count
                            let last = max(first + 1, (bar + 1) * waveform.count / count)
                            level = CGFloat(waveform[first..<min(last, waveform.count)].max() ?? 0) / 255
                        }
                        let barHeight = max(2, level * size.height)
                        let rect = CGRect(
                            x: CGFloat(bar) * Self.barStep, y: (size.height - barHeight) / 2,
                            width: Self.barWidth, height: barHeight
                        )
                        let fraction = (Double(bar) + 0.5) / Double(count)
                        let time = fraction * duration
                        while next < spoken.count, spoken[next].end <= time {
                            next += 1
                        }
                        // Faint ahead of the playhead, full behind it.
                        let isPlayed = fraction <= progress
                        let color: Color
                        if spoken.isEmpty {
                            color = isPlayed ? .accentColor : .primary.opacity(0.25)
                        } else if next < spoken.count, spoken[next].start <= time {
                            color = SpeakerStyle.color(for: spoken[next].speaker ?? 0).opacity(isPlayed ? 1 : 0.35)
                        } else {
                            color = .primary.opacity(isPlayed ? 0.45 : 0.18)
                        }
                        context.fill(Path(roundedRect: rect, cornerRadius: Self.barWidth / 2), with: .color(color))
                    }
                }
                if let hover, scrub == nil {
                    Rectangle()
                        .fill(.primary.opacity(0.35))
                        .frame(width: 1, height: Self.height)
                        .offset(x: width * hover)
                }
                Capsule()
                    .fill(.primary)
                    .frame(width: 2, height: Self.height)
                    .offset(x: min(max(width * progress - 1, 0), width - 2))
            }
            .frame(maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                if let shown = scrub ?? hover {
                    Text(verbatim: TranscriptPlayerBar.time(shown * duration, showsHours: showsHours))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
                        .fixedSize()
                        .alignmentGuide(.leading) { $0.width / 2 }
                        .offset(x: min(max(width * shown, 20), width - 20), y: -20)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): hover = min(max(point.x / max(width, 1), 0), 1)
                case .ended: hover = nil
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let fraction = min(max(value.location.x / max(width, 1), 0), 1)
                        scrub = fraction
                        player.seek(to: fraction * duration)
                    }
                    .onEnded { _ in scrub = nil }
            )
        }
        .frame(height: Self.height)
        .accessibilityRepresentation {
            Slider(
                value: Binding { player.currentTime } set: { player.seek(to: $0) },
                in: 0...max(player.duration, 0.1)
            ) {
                Text("Position")
            }
        }
    }
}
