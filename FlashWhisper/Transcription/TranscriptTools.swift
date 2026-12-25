import SwiftData
import SwiftUI

/// Finding and replacing in a transcript. Only there while it is used.
struct TranscriptFindBar: View {
    let recording: any SavedTranscript
    let search: TranscriptSearch
    let history: CorrectionHistory
    let speakers: [Int]
    @Bindable var find: TranscriptFind

    @Environment(\.undoManager) private var undoManager
    @FocusState private var focus: Field?
    @State private var preview: TranscriptCorrection?

    private enum Field { case query, replacement }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 9) {
                Button {
                    if find.expanded {
                        find.expanded = false
                        focus = .query
                    } else {
                        find.open(replacing: true)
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
                        navigation
                        if !speakers.isEmpty { speakerPicker }
                        Button("Done", action: finish)
                            .help("Close Find and list every speaker again")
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
        .task(id: find.focusRequests) {
            guard find.focusRequests > 0 else { return }
            focus = find.expanded && !search.term.isEmpty ? .replacement : .query
        }
        .sheet(item: $preview) { plan in
            CorrectionSheet(recording: recording, preview: plan) { excluded in
                if history.apply(plan, excluding: excluded, to: recording, undoManager: undoManager) {
                    find.selectFirst()
                }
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
        }.fixedSize()
    }

    private func replaceCurrent() {
        guard let hit = find.current(in: search), hit.allowed else { return }
        focus = nil
        find.replaceCurrent(in: search, recording: recording, history: history, undoManager: undoManager)
    }

    private func close() {
        focus = nil
        find.close()
    }

    private func finish() {
        close()
        find.speaker = nil
    }
}

/// ⌘F, ⌥⌘F and esc, which work whether or not the find bar is showing.
struct TranscriptFindShortcuts: View {
    let find: TranscriptFind

    var body: some View {
        Group {
            Button("Find") { find.open() }.keyboardShortcut("f", modifiers: .command)
            Button("Find and Replace") { find.open(replacing: true) }
                .keyboardShortcut("f", modifiers: [.command, .option])
            if find.handlesEscape {
                Button("Close Find") { find.close() }.keyboardShortcut(.cancelAction)
            }
        }
        .frame(width: 0, height: 0).opacity(0).allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct TranscriptNoteLabels: View {
    let markers: [MeetingNotes.Marker]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { labels }.fixedSize()
            VStack(alignment: .leading, spacing: 5) { labels }
        }
    }

    private var labels: some View {
        ForEach(markers, id: \.self) { marker in
            NoteLabel(kind: marker.kind, confirmed: marker.confirmed)
        }
    }
}

private struct NoteLabel: View {
    let kind: TranscriptBookmark.Kind
    let confirmed: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: kind.title).fontWeight(.semibold)
            if confirmed { Text("Confirmed").foregroundStyle(.secondary) }
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

/// What the panel beside a transcript shows.
enum TranscriptPanelPage: String {
    case notes, bookmarks
}

/// The notes and bookmarks of a recording, beside its transcript. It stays
/// open while going from one to the next.
struct TranscriptNotesPanel: View {
    static let width: CGFloat = 280

    let recording: any SavedTranscript
    let player: ImportedAudioPlayer
    @Binding var page: TranscriptPanelPage
    let notes: MeetingNotes?
    let refreshing: Bool
    var reveal: (Int, TimeInterval?) -> Void
    @State private var copied = false
    @State private var editing: MeetingReview.Key?
    @State private var draft = ""
    @State private var filter: Filter = .all
    @State private var hovered: MeetingNotes.Item.ID?

    private enum Filter { case all, actions, decisions, confirmed }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Panel", selection: $page) {
                Text("Notes").tag(TranscriptPanelPage.notes)
                Text("Bookmarks").tag(TranscriptPanelPage.bookmarks)
            }
            .labelsHidden().pickerStyle(.segmented)
            .disabled(editing != nil)
            if page == .notes {
                if let notes {
                    HStack {
                        Picker("Show notes", selection: $filter) {
                            Text("All").tag(Filter.all)
                            Text("Action items (\(notes.actions.count))").tag(Filter.actions)
                            Text("Decisions (\(notes.decisions.count))").tag(Filter.decisions)
                            Text("Confirmed (\(notes.confirmed.count))").tag(Filter.confirmed)
                        }
                        .labelsHidden().fixedSize()
                        .disabled(editing != nil)
                        Spacer()
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(notes.markdown, forType: .string)
                            copied = true
                        } label: {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        }
                        .buttonStyle(.borderless)
                        .disabled(refreshing || editing != nil)
                        .help("Copy the notes as Markdown")
                        .accessibilityLabel(copied ? "Copied" : "Copy the notes as Markdown")
                    }
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            switch filter {
                            case .all:
                                if !notes.own.isEmpty {
                                    Text("Your notes").font(.headline)
                                    group(notes.own)
                                    Text("Actions and decisions").font(.headline)
                                }
                                if notes.actions.isEmpty && notes.decisions.isEmpty {
                                    Text("No action items or decisions to review.").foregroundStyle(.secondary)
                                } else {
                                    group(notes.actions + notes.decisions)
                                }
                                if !notes.summary.isEmpty {
                                    Text("Key lines").font(.headline)
                                    group(notes.summary, picked: true)
                                }
                                if !notes.excluded.isEmpty {
                                    Text("Excluded").font(.headline)
                                    group(notes.excluded, excluded: true)
                                }
                            case .actions:
                                group(notes.actions)
                            case .decisions:
                                group(notes.decisions)
                            case .confirmed:
                                if notes.confirmed.isEmpty {
                                    Text("Confirm a decision or action item to see it here.").foregroundStyle(.secondary)
                                } else {
                                    group(notes.confirmed)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .id(filter)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                Button("Mark Current Time") { recording.mark(at: player.currentTime) }
                    .disabled(!player.isLoaded)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        let marks = recording.bookmarks
                        if marks.isEmpty {
                            Text("Point at a line of the transcript and click its bookmark.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(marks) { mark in
                            bookmark(mark)
                            Divider()
                        }
                    }
                }
            }
        }
        // The lists run to the lower edge, as the transcript beside them does.
        .contentMargins(.bottom, 16, for: .scrollContent)
        .padding([.horizontal, .top], 16)
        .frame(width: Self.width)
        .frame(maxHeight: .infinity, alignment: .top)
        .onChange(of: refreshing) { copied = false }
        .onChange(of: recording.persistentModelID) {
            editing = nil
            copied = false
            filter = .all
        }
    }

    @ViewBuilder
    private func group(_ items: [MeetingNotes.Item], excluded: Bool = false, picked: Bool = false) -> some View {
        if items.isEmpty { Text("None detected").foregroundStyle(.secondary) }
        ForEach(items) { item in
            VStack(alignment: .leading, spacing: 8) {
                Button { reveal(item.index, item.time) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        ViewThatFits(in: .horizontal) {
                            HStack { itemHeading(item) }
                            VStack(alignment: .leading, spacing: 6) { itemHeading(item) }
                        }
                        .padding(.trailing, item.reviewKey == nil || excluded ? 0 : 72)
                        // What the user wrote or confirmed stands out from what was picked out for them.
                        Text(verbatim: item.text)
                            .foregroundStyle(isPicked(item) || picked ? .secondary : .primary)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        if !item.quote.isEmpty, item.quote != item.text {
                            Text(verbatim: item.quote).font(.callout).foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show in transcript")
                if let key = item.reviewKey, excluded || editing == key {
                    reviewControls(item, key: key, excluded: excluded)
                        .disabled(refreshing)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let key = item.reviewKey, !excluded, editing != key {
                    // There for the item pointed at. VoiceOver finds them at any time.
                    reviewButtons(item, key: key)
                        .opacity(hovered == item.id ? 1 : 0.001)
                        .disabled(refreshing || editing != nil)
                }
            }
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { hovered = item.id } else if hovered == item.id { hovered = nil }
            }
            Divider()
        }
    }

    @ViewBuilder
    private func itemHeading(_ item: MeetingNotes.Item) -> some View {
        if let key = item.reviewKey {
            NoteLabel(kind: key.kind, confirmed: item.confirmed).fixedSize()
        }
        Text(verbatim: item.source)
            .font(.callout.weight(.medium)).monospacedDigit()
            .foregroundStyle(.secondary).lineLimit(1)
    }

    @ViewBuilder
    private func reviewControls(_ item: MeetingNotes.Item, key: MeetingReview.Key, excluded: Bool) -> some View {
        if excluded {
            Button("Restore") { recording.noteReviews.removeAll { $0.key == key } }.buttonStyle(.link)
        } else {
            TextField("Edit suggestion", text: $draft, axis: .vertical)
            HStack {
                Button("Cancel") { editing = nil }
                Button("Confirm") {
                    recording.review(key, text: draft.trimmingCharacters(in: .whitespacesAndNewlines))
                    editing = nil
                }.disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    /// Whether it was found in the transcript, and not written or confirmed by the user.
    private func isPicked(_ item: MeetingNotes.Item) -> Bool {
        guard let key = item.reviewKey else { return false }
        return key.bookmarkID == nil && !item.confirmed
    }

    private func reviewButtons(_ item: MeetingNotes.Item, key: MeetingReview.Key) -> some View {
        HStack(spacing: 0) {
            if !item.confirmed {
                reviewButton("Confirm", symbolName: "checkmark") { recording.review(key, text: item.text) }
            }
            reviewButton("Edit", symbolName: "pencil") { draft = item.text; editing = key }
            reviewButton("Exclude", symbolName: "xmark") { recording.review(key, text: nil) }
        }
    }

    private func reviewButton(_ title: LocalizedStringKey, symbolName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbolName)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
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
