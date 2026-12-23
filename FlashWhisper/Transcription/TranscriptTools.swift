import SwiftUI

struct TranscriptTools: View {
    let recording: any SavedTranscript
    let player: ImportedAudioPlayer
    let search: TranscriptSearch
    let history: CorrectionHistory
    let speakers: [Int]
    @Bindable var find: TranscriptFind
    var reveal: (Int, TimeInterval?) -> Void

    @Environment(\.undoManager) private var undoManager
    @FocusState private var focus: Field?
    @State private var preview: TranscriptCorrection?
    @State private var panel: Panel?

    private enum Field { case query, replacement }
    private enum Panel: String, Identifiable {
        case bookmarks, notes
        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 9) {
                Button {
                    if find.expanded {
                        find.expanded = false
                        focus = .query
                    } else {
                        expand()
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.body.weight(.medium))
                        .rotationEffect(.degrees(find.expanded ? 90 : 0))
                        .frame(width: 16, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help(find.expanded ? "Hide Replace" : "Show Replace (⌥⌘F)")
                .accessibilityLabel(find.expanded ? "Hide Replace" : "Show Replace")

                VStack(spacing: 7) {
                    input(.query, text: $find.query)
                    if find.expanded { input(.replacement, text: $find.replacement) }
                }

                VStack(alignment: .trailing, spacing: 7) {
                    HStack(spacing: 9) {
                        if !search.term.isEmpty || find.expanded { navigation }
                        if !speakers.isEmpty { speakerPicker }
                        if !recording.segments.isEmpty || !recording.bookmarks.isEmpty {
                            Button { panel = .bookmarks } label: {
                                Label("\(recording.bookmarks.count)", systemImage: "bookmark")
                            }.help("Bookmarks")
                        }
                        Button { panel = .notes } label: {
                            Label("Notes", systemImage: "list.bullet.rectangle")
                        }.help("Summary, decisions and action items")
                    }
                    .buttonStyle(.borderless)
                    .frame(height: 32)
                    if find.expanded { replaceControls.frame(height: 32) }
                }
            }
            if find.expanded, find.current(in: search)?.allowed == false {
                Label("This match crosses speakers, a pause or an untimed boundary.", systemImage: "lock")
                    .font(.caption).foregroundStyle(.secondary).padding(.leading, 25)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .onChange(of: focus) { find.fieldFocused = focus != nil }
        .background {
            // Keep keyboard commands independent of the disclosure button's toggle.
            Group {
                Button("Find") { focus = .query }.keyboardShortcut("f", modifiers: .command)
                Button("Find and Replace", action: expand).keyboardShortcut("f", modifiers: [.command, .option])
                if find.handlesEscape {
                    Button("Close Find", action: close).keyboardShortcut(.cancelAction)
                }
            }
            .frame(width: 0, height: 0).opacity(0).allowsHitTesting(false).accessibilityHidden(true)
        }
        .sheet(item: $preview) { plan in
            CorrectionSheet(recording: recording, preview: plan) { excluded in
                if history.apply(plan, excluding: excluded, to: recording, undoManager: undoManager) {
                    find.selectFirst()
                }
            }
        }
        .popover(item: $panel) { panel in
            TranscriptNotesPanel(recording: recording, player: player, showingNotes: panel == .notes) { index, time in
                self.panel = nil
                close()
                reveal(index, time)
            }
        }
    }

    private func input(_ field: Field, text: Binding<String>) -> some View {
        HStack(spacing: 7) {
            Image(systemName: field == .query ? "magnifyingglass" : "arrow.turn.down.right")
                .foregroundStyle(.secondary)
            TextField(field == .query ? "Find in transcript" : "Replace with", text: text)
                .textFieldStyle(.plain)
                .focused($focus, equals: field)
                .onExitCommand(perform: close)
                .onSubmit {
                    if field == .query { find.move(1, in: search) }
                    else { replaceCurrent() }
                }
            if !text.wrappedValue.isEmpty {
                Button { text.wrappedValue = ""; focus = field } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain).accessibilityLabel("Clear")
            }
            if field == .query, !search.term.isEmpty {
                let number = find.current(in: search).map { $0.id + 1 } ?? 0
                Text("\(number)/\(search.hits.count)").font(.callout).monospacedDigit()
                    .foregroundStyle(.secondary).fixedSize()
            }
        }
        .padding(.horizontal, 11)
        .frame(minWidth: 112, maxWidth: .infinity).frame(height: 32)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(focus == field ? Color.accentColor : .primary.opacity(0.16),
                              lineWidth: focus == field ? 2 : 1)
                .allowsHitTesting(false)
        }
    }

    private var navigation: some View {
        HStack(spacing: 8) {
            Button { find.move(-1, in: search) } label: { Image(systemName: "chevron.up") }
                .keyboardShortcut("g", modifiers: [.command, .shift]).help("Previous match")
            Button { find.move(1, in: search) } label: { Image(systemName: "chevron.down") }
                .keyboardShortcut("g", modifiers: .command).help("Next match")
        }.disabled(search.hits.isEmpty)
    }

    private var speakerPicker: some View {
        Picker("Speaker", selection: $find.speaker) {
            Text("All speakers").tag(Int?.none)
            ForEach(speakers, id: \.self) { number in
                Text(verbatim: SpeakerStyle.name(for: number, in: recording.speakerNames)).tag(Optional(number))
            }
        }
        .labelsHidden().frame(maxWidth: 128)
        .help("Limit search and replacement to a speaker")
    }

    private var replaceControls: some View {
        let current = find.current(in: search)
        let replacement = find.replacement.trimmingCharacters(in: .whitespacesAndNewlines)
        let canReplace = { (hit: TranscriptSearch.Hit) in
            hit.allowed && !replacement.isEmpty && search.document.text[hit.range] != replacement
        }
        return HStack(spacing: 8) {
            Button("Replace", action: replaceCurrent)
                .disabled(current.map(canReplace) != true)
                .help("Replace this occurrence and find the next one (Return)")
            Button("Replace All…") {
                focus = nil
                preview = TranscriptCorrection(search: search, replacement: replacement)
            }
            .disabled(!search.hits.contains(where: canReplace))
            .help("Review the matches before replacing them")
            Button("Done", action: close).buttonStyle(.borderless)
        }.fixedSize()
    }

    private func replaceCurrent() {
        guard let hit = find.current(in: search), hit.allowed else { return }
        focus = nil
        find.replaceCurrent(in: search, recording: recording, history: history, undoManager: undoManager)
    }

    private func expand() {
        find.expanded = true
        focus = search.term.isEmpty ? .query : .replacement
    }

    private func close() {
        focus = nil
        find.close()
    }
}

struct TranscriptNotesPanel: View {
    let recording: any SavedTranscript
    let player: ImportedAudioPlayer
    let showingNotes: Bool
    var reveal: (Int, TimeInterval?) -> Void
    @State private var notes: MeetingNotes?
    @State private var displayed: Input?
    @State private var copied = false
    @State private var editing: MeetingReview.Key?
    @State private var draft = ""

    private struct Input: Equatable {
        let transcript: String
        let segments: [Transcript.Segment]
        let marks: [TranscriptBookmark]
        let reviews: [MeetingReview]
        let names: [Int: String]
    }

    private var input: Input {
        Input(transcript: recording.transcript, segments: recording.segments, marks: recording.bookmarks,
              reviews: recording.noteReviews, names: recording.speakerNames)
    }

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
                    }.disabled(notes == nil || displayed != input || editing != nil)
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
                            group("Decisions", items: notes.decisions)
                            group("Action items", items: notes.actions)
                            group("Summary", items: notes.summary)
                            if !notes.excluded.isEmpty { group("Excluded", items: notes.excluded, excluded: true) }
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
        .task(id: input) {
            guard showingNotes else { return }
            let input = input
            copied = false
            let result = await Task.detached(priority: .userInitiated) {
                MeetingNotes(segments: input.segments, names: input.names, marks: input.marks,
                             reviews: input.reviews, transcript: input.transcript)
            }.value
            guard !Task.isCancelled else { return }
            notes = result
            displayed = input
        }
    }

    @ViewBuilder
    private func group(_ title: LocalizedStringKey, items: [MeetingNotes.Item], excluded: Bool = false) -> some View {
        Text(title).font(.headline)
        if items.isEmpty { Text("None detected").foregroundStyle(.secondary) }
        ForEach(items) { item in
            VStack(alignment: .leading, spacing: 6) {
                Button { reveal(item.index, item.time) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: item.source).foregroundStyle(Color.accentColor).font(.caption)
                        Text(verbatim: item.text).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        if !item.quote.isEmpty, item.quote != item.text {
                            Text(verbatim: item.quote).font(.callout).foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
                if let key = item.reviewKey {
                    reviewControls(item, key: key, excluded: excluded)
                }
            }
        }
    }

    @ViewBuilder
    private func reviewControls(_ item: MeetingNotes.Item, key: MeetingReview.Key, excluded: Bool) -> some View {
        if excluded {
            Button("Restore") { recording.noteReviews.removeAll { $0.key == key } }.buttonStyle(.link)
        } else if editing == key {
            TextField("Edit suggestion", text: $draft, axis: .vertical)
            HStack {
                Button("Cancel") { editing = nil }
                Button("Confirm") {
                    recording.review(key, text: draft.trimmingCharacters(in: .whitespacesAndNewlines))
                    editing = nil
                }.disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        } else {
            HStack(spacing: 14) {
                if item.confirmed {
                    Label("Confirmed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Button("Confirm") { recording.review(key, text: item.text) }
                }
                Button("Edit") { draft = item.text; editing = key }
                Button("Exclude") { recording.review(key, text: nil) }
            }
            .buttonStyle(.link)
            .font(.callout)
        }
    }

    private func bookmark(_ mark: TranscriptBookmark) -> some View {
        let index = mark.index(in: recording.segments)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button {
                    reveal(index ?? -1, mark.time)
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
            guard marks[index] != mark else { return }
            recording.noteReviews.removeAll { $0.key.bookmarkID == mark.id }
            recording.bookmarks = marks
        }
    }
}
