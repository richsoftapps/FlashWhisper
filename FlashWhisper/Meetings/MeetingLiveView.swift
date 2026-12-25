//
//  MeetingLiveView.swift
//  FlashWhisper
//

import SwiftUI

/// The meeting being recorded: what is said fills the page, and the recorder
/// stays under it.
struct MeetingLiveView: View {
    /// Shows the list, with the recording going on.
    var onBack: () -> Void
    /// Shows the meeting that has just ended, by the id of its import job.
    var onFinish: (UUID) -> Void

    @Environment(MeetingController.self) private var meetings
    @State private var confirmsDiscard = false
    @FocusState private var isWritingNote: Bool

    var body: some View {
        @Bindable var meetings = meetings
        VStack(spacing: 0) {
            PageBar {
                BarGroup {
                    Button(action: onBack) {
                        Image(systemName: "chevron.left")
                    }
                    .barTip("Back to Meetings", detail: "The recording goes on.")
                }
                Spacer()
                BarGroup {
                    Button { meetings.bookmark() } label: {
                        Label("Bookmark (\(meetings.bookmarks.count))", systemImage: "bookmark")
                    }
                    .keyboardShortcut("b", modifiers: .command)
                    .barTip("Bookmark this moment", keys: "⌘B")
                    Menu {
                        Button("Decision") { meetings.bookmark(.decision) }
                        Button("Action item") { meetings.bookmark(.action) }
                    } label: { Image(systemName: "chevron.down") }
                    .help("Mark a decision or action")
                }
                .disabled(!meetings.isRecording || meetings.isPaused)
                BarGroup {
                    Button("Discard…", role: .destructive) { confirmsDiscard = true }
                        .disabled(!meetings.isRecording)
                        .barTip("Discard…", detail: "Ends the recording and deletes it.")
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                // Named while it happens, when it is known what it is about.
                TextField("Untitled Meeting", text: $meetings.title)
                    .textFieldStyle(.plain)
                    .font(.title2.weight(.semibold))
                HStack(spacing: 14) {
                    Label(meetings.isPaused ? "Paused" : "Recording", systemImage: "circle.fill")
                        .labelStyle(MeetingStatusLabelStyle())
                        .foregroundStyle(meetings.isPaused ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                }
                .font(.callout)
                if meetings.isRecording, !meetings.recordsSystemAudio {
                    MicrophoneOnlyNote()
                        .padding(.top, 4)
                }
            }
            .padding(.top, 20)
            .padding(.bottom, 12)
            .meetingColumn()

            MeetingLiveTranscript()

            Divider()
            noteField
                .padding(.top, 14)
                .meetingColumn()
            recorder
                .padding(.vertical, 14)
                .meetingColumn()
        }
        .confirmationDialog("Discard this recording?", isPresented: $confirmsDiscard) {
            Button("Discard Recording", role: .destructive) { meetings.discard() }
            Button("Keep Recording", role: .cancel) {}
        } message: {
            Text("What has been recorded is deleted. This cannot be undone.")
        }
    }

    private var noteField: some View {
        @Bindable var meetings = meetings
        return HStack(spacing: 8) {
            TextField("Write a note", text: $meetings.noteDraft)
                .textFieldStyle(.plain)
                .focused($isWritingNote)
                .onSubmit(meetings.addNote)
            if !meetings.noteDraft.isEmpty {
                Button("Add", action: meetings.addNote)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .onTapGesture { isWritingNote = true }
        .help("Write a note (⌘N)")
        .background {
            Button("Write a note") { isWritingNote = true }
                .keyboardShortcut("n", modifiers: .command)
                .hidden()
        }
        .disabled(!meetings.isRecording)
    }

    @ViewBuilder
    private var recorder: some View {
        if meetings.phase == .saving {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Saving the recording…")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 36)
        } else {
            HStack(spacing: 14) {
                MeetingClock()
                    .font(.title2.weight(.medium))
                MeetingWaveform()
                    .frame(height: 36)
                Button {
                    meetings.setPaused(!meetings.isPaused)
                } label: {
                    Label(meetings.isPaused ? "Resume" : "Pause", systemImage: meetings.isPaused ? "play.fill" : "pause.fill")
                }
                .fixedSize()
                Button {
                    Task {
                        if let id = await meetings.stop() {
                            onFinish(id)
                        }
                    }
                } label: {
                    Label("End Meeting", systemImage: "stop.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .fixedSize()
                .help("End Meeting (⌘R)")
            }
            .controlSize(.large)
        }
    }
}

private extension View {
    /// The width and margins of a page's content.
    func meetingColumn() -> some View {
        padding(.horizontal, 28)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
    }
}

/// How long the meeting has been recorded for, like "12:05" or "1:02:05".
struct MeetingClock: View {
    @Environment(MeetingController.self) private var meetings

    var body: some View {
        // Redrawn by the clock, not by the levels.
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            Text(verbatim: Self.time(meetings.elapsed(at: context.date)))
                .monospacedDigit()
                .foregroundStyle(meetings.isPaused ? .secondary : .primary)
        }
        .fixedSize()
    }

    static func time(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds.rounded(.down))
            .formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}

/// Says that the others in the call are not being recorded.
private struct MicrophoneOnlyNote: View {
    @Environment(PermissionsModel.self) private var permissions

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "speaker.slash.fill")
                .font(.callout)
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Only your microphone is being recorded")
                    .font(.callout.weight(.medium))
                // A tap is made when the recording starts: allowing
                // it now does not add the call to this one.
                Text(permissions.status(of: .systemAudio) == .granted
                    ? "The sound from your Mac could not be recorded, so the others in the call are missing from this meeting."
                    : "The others in the call are missing from this meeting. Allowing system audio takes effect from the next recording.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            PermissionActionButton(permission: .systemAudio)
                .controlSize(.small)
                .fixedSize()
        }
    }
}

/// A small dot before the text.
private struct MeetingStatusLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.system(size: 7))
            configuration.title
        }
    }
}

/// What has been said so far, newest at the bottom. Follows it until the user
/// scrolls up to read, and again once they are back at the end.
private struct MeetingLiveTranscript: View {
    @Environment(MeetingController.self) private var meetings
    @State private var followsNewest = true

    /// What was said and what the user noted, in the order it happened.
    private enum Entry: Identifiable {
        /// Named when it is someone else than in the entry before.
        case line(MeetingController.LiveLine, isNamed: Bool)
        case mark(TranscriptBookmark)

        var id: String {
            switch self {
            case .line(let line, _): "\(line.id)"
            case .mark(let mark): mark.id.uuidString
            }
        }

        static func inOrder(_ lines: [MeetingController.LiveLine], _ marks: [TranscriptBookmark]) -> [Entry] {
            var marks = marks[...]
            var entries: [Entry] = []
            var speaker: Bool?
            for line in lines {
                while let mark = marks.first, mark.time < line.start {
                    entries.append(.mark(mark))
                    marks.removeFirst()
                    speaker = nil
                }
                entries.append(.line(line, isNamed: line.isUser != speaker))
                speaker = line.isUser
            }
            return entries + marks.map(Entry.mark)
        }
    }

    var body: some View {
        let lines = meetings.liveLines
        let draft = meetings.liveDraft
        let marks = meetings.bookmarks
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if lines.isEmpty, draft == nil {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(meetings.isLiveTranscriptOn ? "Listening…" : "The transcript is written when the meeting ends.")
                            Text("Let the others know that you are recording.")
                                .font(.callout)
                        }
                        .foregroundStyle(.secondary)
                    }
                    ForEach(Entry.inOrder(lines, marks)) { entry in
                        switch entry {
                        case .line(let line, let isNamed): row(line, isNamed: isNamed)
                        case .mark(let mark): MeetingLiveMark(mark: mark)
                        }
                    }
                    if let draft {
                        // Can still change.
                        row(draft, isNamed: marks.last.map { $0.time >= draft.start } == true || lines.last?.isUser != draft.isUser).opacity(0.6)
                    }
                    Color.clear.frame(height: 1).id(Self.bottom)
                }
                .padding(.vertical, 8)
                .meetingColumn()
            }
            .frame(maxHeight: .infinity)
            .onScrollPhaseChange { old, new, context in
                if new == .interacting {
                    followsNewest = false
                } else if new == .idle, old == .interacting || old == .decelerating {
                    let geometry = context.geometry
                    followsNewest = geometry.visibleRect.maxY >= geometry.contentSize.height - 40
                }
            }
            .onAppear { proxy.scrollTo(Self.bottom, anchor: .bottom) }
            .onChange(of: draft ?? lines.last) {
                guard followsNewest else { return }
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(Self.bottom, anchor: .bottom)
                }
            }
            .onChange(of: marks.count) { old, new in
                // The user is writing now, so they want to see it.
                guard new > old else { return }
                followsNewest = true
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(Self.bottom, anchor: .bottom) }
            }
            .overlay(alignment: .bottom) {
                if !followsNewest {
                    Button {
                        followsNewest = true
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(Self.bottom, anchor: .bottom)
                        }
                    } label: {
                        Label("Jump to Latest", systemImage: "arrow.down")
                            .font(.callout.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.regularMaterial, in: Capsule())
                            .overlay { Capsule().strokeBorder(.primary.opacity(0.1)) }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 12)
                }
            }
        }
    }

    private func row(_ line: MeetingController.LiveLine, isNamed: Bool) -> some View {
        MeetingLiveRow(time: line.start) {
            if isNamed {
                Text(line.isUser ? "You" : "Others")
                    .font(.callout.weight(.semibold))
            }
            Text(verbatim: line.text)
                .lineSpacing(3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private static let bottom = "bottom"
}

/// Something in the live transcript, with its time in the margin.
private struct MeetingLiveRow<Content: View>: View {
    let time: TimeInterval
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(verbatim: MeetingClock.time(time))
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A note or bookmark among the lines. What it says can still be changed.
private struct MeetingLiveMark: View {
    let mark: TranscriptBookmark

    @Environment(MeetingController.self) private var meetings
    @State private var isHovered = false

    /// Laid out like what was said around it.
    var body: some View {
        MeetingLiveRow(time: mark.time) {
            HStack(spacing: 6) {
                Text(verbatim: mark.kind == .bookmark ? String(localized: "Note") : mark.kind.title)
                    .fontWeight(.semibold)
                Spacer()
                Button("Remove") { meetings.removeBookmark(mark.id) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .opacity(isHovered ? 1 : 0)
            }
            .font(.callout)
            TextField(
                "Add a note", text: Binding { mark.note } set: { meetings.setNote($0, of: mark.id) }, axis: .vertical
            )
            .textFieldStyle(.plain)
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }
}

/// The last few seconds as bars, newest on the right.
///
/// Reads the levels itself: they change ten times a second, and the card
/// around it should not be redrawn with them.
private struct MeetingWaveform: View {
    @Environment(MeetingController.self) private var meetings

    var body: some View {
        let history = meetings.history
        let isPaused = meetings.isPaused
        Canvas { context, size in
            let count = MeetingController.historyLength
            let step = size.width / CGFloat(count)
            let width = max(step * 0.55, 2)
            // Right-aligned: an empty history is a row of dots.
            let offset = count - history.count
            for index in 0..<count {
                let moment = index >= offset ? history[index - offset] : nil
                let level = CGFloat(max(moment?.microphone ?? 0, moment?.system ?? 0))
                let height = max(size.height * level, width)
                let rect = CGRect(
                    x: CGFloat(index) * step + (step - width) / 2, y: (size.height - height) / 2, width: width, height: height
                )
                let color = Color.primary.opacity(level > 0.05 && !isPaused ? 0.6 : 0.18)
                context.fill(Path(roundedRect: rect, cornerRadius: width / 2), with: .color(color))
            }
        }
        .animation(.linear(duration: 0.1), value: history)
        .accessibilityElement()
        .accessibilityLabel("Sound level")
        .accessibilityValue(Text(Double(max(history.last?.microphone ?? 0, history.last?.system ?? 0)), format: .percent.precision(.fractionLength(0))))
    }
}
