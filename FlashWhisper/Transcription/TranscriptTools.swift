import SwiftUI

/// Results use original indices so playback and editing always refer to the same turn.
nonisolated struct TranscriptSearch {
    let rows: [Int]
    let matches: [Int]
    let term: String

    init(segments: [Transcript.Segment], query: String, speaker: Int?) {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        self.term = term
        let rows = segments.indices.filter { speaker == nil || segments[$0].speaker == speaker }
        self.rows = rows
        matches = term.isEmpty ? [] : rows.filter { segments[$0].text.localizedCaseInsensitiveContains(term) }
    }
}

struct TranscriptTools: View {
    let recording: any SavedTranscript
    let player: ImportedAudioPlayer
    let search: TranscriptSearch
    let speakers: [Int]
    @Binding var query: String
    @Binding var speaker: Int?
    @Binding var selected: Int?
    var jump: (Int) -> Void
    var reveal: (Int, TimeInterval) -> Void

    @State private var panel: Panel?
    private enum Panel: String, Identifiable {
        case bookmarks, notes
        var id: String { rawValue }
    }

    var body: some View {
        HStack(spacing: 8) {
            SearchField(prompt: "Find in transcript", text: $query)
                .onSubmit { next(1) }
            if !search.term.isEmpty {
                let current = selected.flatMap { search.matches.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
                Text("\(current)/\(search.matches.count)").monospacedDigit().font(.caption)
                Group {
                    Button { next(-1) } label: { Image(systemName: "chevron.up") }
                        .keyboardShortcut("g", modifiers: [.command, .shift]).help("Previous match")
                    Button { next(1) } label: { Image(systemName: "chevron.down") }
                        .keyboardShortcut("g", modifiers: .command).help("Next match")
                }.disabled(search.matches.isEmpty)
            }
            Spacer(minLength: 0)
            if !speakers.isEmpty {
                Picker("Speaker", selection: $speaker) {
                    Text("All speakers").tag(Int?.none)
                    ForEach(speakers, id: \.self) { number in
                        Text(verbatim: SpeakerStyle.name(for: number, in: recording.speakerNames)).tag(Optional(number))
                    }
                }
                .labelsHidden().frame(maxWidth: 135)
                .onChange(of: speakers) {
                    if let speaker, !speakers.contains(speaker) { self.speaker = nil }
                }
            }
            if !recording.segments.isEmpty {
                Button { panel = .bookmarks } label: {
                    Label("\(recording.bookmarks.count)", systemImage: "bookmark")
                }.help("Bookmarks")
                Button { panel = .notes } label: {
                    Label("Notes", systemImage: "list.bullet.rectangle")
                }.help("Summary, decisions and action items")
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 22)
        .padding(.vertical, 8)
        .popover(item: $panel) { panel in
            TranscriptNotesPanel(recording: recording, player: player, showingNotes: panel == .notes) { index, time in
                self.panel = nil
                reveal(index, time)
            }
        }
    }

    private func next(_ direction: Int) {
        let matches = search.matches
        guard !matches.isEmpty else { return }
        let pos = selected.flatMap { matches.firstIndex(of: $0) } ?? (direction > 0 ? -1 : 0)
        jump(matches[(pos + direction + matches.count) % matches.count])
    }
}

private struct TranscriptNotesPanel: View {
    let recording: any SavedTranscript
    let player: ImportedAudioPlayer
    let showingNotes: Bool
    var reveal: (Int, TimeInterval) -> Void
    @State private var notes: MeetingNotes?
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(showingNotes ? "Meeting notes" : "Bookmarks").font(.title3.bold())
                Spacer()
                if showingNotes {
                    Button(copied ? "Copied" : "Copy Markdown") {
                        guard let notes else { return }
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(notes.markdown, forType: .string)
                        copied = true
                    }.disabled(notes == nil)
                } else {
                    Button("Mark current time") { recording.mark(at: player.currentTime) }
                        .disabled(!player.isLoaded)
                }
            }
            Text(showingNotes
                 ? "Suggested excerpts from this transcript. Select a quote to check the original."
                 : "Select a time to go to the transcript. Right-click any segment to mark it.")
                .font(.callout).foregroundStyle(.secondary)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if showingNotes {
                        if let notes {
                            group("Summary", items: notes.summary)
                            group("Decisions", items: notes.decisions)
                            group("Action items", items: notes.actions)
                        } else {
                            ProgressView().frame(maxWidth: .infinity)
                        }
                    } else {
                        let marks = recording.bookmarks
                        if marks.isEmpty {
                            ContentUnavailableView("No bookmarks yet", systemImage: "bookmark")
                        }
                        ForEach(marks) { mark in
                            bookmark(mark)
                            Divider()
                        }
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 430, height: 430)
        .task(id: recording.segments) {
            guard showingNotes else { return }
            let segments = recording.segments, names = recording.speakerNames, marks = recording.bookmarks
            let result = await Task.detached(priority: .userInitiated) {
                MeetingNotes(segments: segments, names: names, marks: marks)
            }.value
            if !Task.isCancelled { notes = result }
        }
    }

    @ViewBuilder
    private func group(_ title: LocalizedStringKey, items: [MeetingNotes.Item]) -> some View {
        Text(title).font(.headline)
        if items.isEmpty { Text("None detected").foregroundStyle(.secondary) }
        ForEach(items) { item in
            Button { reveal(item.index, item.time) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: item.source).foregroundStyle(Color.accentColor).font(.caption)
                    Text(verbatim: item.text).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }

    private func bookmark(_ mark: TranscriptBookmark) -> some View {
        let index = mark.index(in: recording.segments)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button {
                    if let index { reveal(index, mark.time) }
                } label: {
                    Text(verbatim: MeetingClock.time(mark.time)).monospacedDigit()
                }.buttonStyle(.link)
                Picker("Type", selection: binding(mark, \.kind)) {
                    ForEach(TranscriptBookmark.Kind.allCases, id: \.self) { Text(verbatim: $0.title).tag($0) }
                }.labelsHidden().fixedSize()
                Spacer()
                Button {
                    recording.bookmarks.removeAll { $0.id == mark.id }
                } label: {
                    Image(systemName: "trash")
                }.buttonStyle(.borderless).help("Remove bookmark")
            }
            if let index {
                Text(verbatim: recording.segments[index].text).foregroundStyle(.secondary).lineLimit(2)
            }
            TextField("Add a note", text: binding(mark, \.note))
        }
    }

    private func binding<T>(_ mark: TranscriptBookmark, _ key: WritableKeyPath<TranscriptBookmark, T>) -> Binding<T> {
        Binding {
            (recording.bookmarks.first { $0.id == mark.id } ?? mark)[keyPath: key]
        } set: { newValue in
            var marks = recording.bookmarks
            guard let index = marks.firstIndex(where: { $0.id == mark.id }) else { return }
            marks[index][keyPath: key] = newValue
            recording.bookmarks = marks
        }
    }
}
