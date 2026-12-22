//
//  MeetingsView.swift
//  FlashWhisper
//

import SwiftData
import SwiftUI

/// The Meetings page: records a meeting, and lists the ones recorded before.
struct MeetingsView: View {
    @Environment(MeetingController.self) private var meetings
    @Environment(FileImportController.self) private var importer

    /// The open meeting: the id of its import job, which its saved file keeps.
    @State private var openID: UUID?
    @State private var search = ""

    var body: some View {
        if let openID {
            MeetingDetail(id: openID) {
                self.openID = nil
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Meetings")
                            .font(.title2.weight(.semibold))
                        Spacer()
                        MeetingSearchField(text: $search)
                    }

                    MeetingRecorderCard { openID = $0 }

                    let jobs = importer.jobs.filter(\.isMeeting)
                    if !jobs.isEmpty {
                        VStack(spacing: 10) {
                            ForEach(jobs) { job in
                                ImportJobRow(job: job) {
                                    openID = job.id
                                } onPause: {
                                    importer.pause(job.id)
                                } onRetry: {
                                    importer.retry(job.id)
                                } onRemove: {
                                    importer.remove(job.id)
                                }
                            }
                        }
                    }

                    MeetingHistory(search: search) { openID = $0 }
                }
                .padding(28)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
    }
}

private struct MeetingSearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search meetings", text: $text)
                .textFieldStyle(.plain)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
        .font(.callout)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .frame(width: 200)
        .background(.primary.opacity(0.06), in: Capsule())
    }
}

// MARK: - Recorder

/// Starts a recording, and while one runs shows how it is going and ends it.
private struct MeetingRecorderCard: View {
    /// Shows the meeting that has just ended, by the id of its import job.
    var onFinish: (UUID) -> Void

    @Environment(MeetingController.self) private var meetings
    @Environment(PermissionsModel.self) private var permissions
    @State private var confirmsDiscard = false

    var body: some View {
        Group {
            switch meetings.phase {
            case .idle, .starting:
                idle
            case .recording:
                recording
            case .saving:
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Saving the recording…")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
    }

    private var idle: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: "person.2.wave.2.fill")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.tint)
                    .frame(width: 42, height: 42)
                    .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 3) {
                    Text("New Meeting")
                        .font(.headline)
                    if let call = meetings.activeCall {
                        Label("\(call.appName) call in progress", systemImage: "phone.fill")
                            .font(.callout)
                            .foregroundStyle(.green)
                    } else {
                        Text("Records you and the call, then writes down who said what.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 12)
                Button {
                    Task { await meetings.start() }
                } label: {
                    HStack(spacing: 7) {
                        Circle().fill(.white).frame(width: 8, height: 8)
                        Text("Start Recording")
                    }
                    .padding(.horizontal, 4)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.large)
                .keyboardShortcut("r", modifiers: .command)
                .disabled(meetings.phase == .starting)
                .help("Start Recording (⌘R)")
            }

            SystemAudioNote()

            if let message = meetings.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            HStack(spacing: 16) {
                MeetingPromise(title: "No bot joins the call", symbolName: "person.crop.circle.badge.xmark")
                MeetingPromise(title: "Stays on this Mac", symbolName: "lock")
                MeetingPromise(title: "Works with any meeting app", symbolName: "video")
                Spacer(minLength: 0)
            }
            Text("Let the others know that you are recording.")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    private var recording: some View {
        @Bindable var meetings = meetings
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                // Named while it happens, when it is known what it is about.
                TextField("Untitled Meeting", text: $meetings.title)
                    .textFieldStyle(.plain)
                    .font(.title3.weight(.semibold))
                Label(meetings.isPaused ? "Paused" : "Happening now", systemImage: "circle.fill")
                    .labelStyle(MeetingStatusLabelStyle())
                    .font(.callout.weight(.medium))
                    .foregroundStyle(meetings.isPaused ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
            }

            // The recorder itself: what is heard, and for how long.
            HStack(spacing: 16) {
                MeetingWaveform()
                    .frame(height: 44)
                // Redrawn by the clock, not by the levels.
                TimelineView(.periodic(from: .now, by: 0.5)) { context in
                    Text(verbatim: Self.time(meetings.elapsed(at: context.date)))
                        .font(.system(size: 30, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(meetings.isPaused ? .secondary : .primary)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))

            if meetings.isLiveTranscriptOn {
                MeetingLiveTranscript()
            }

            if meetings.recordsSystemAudio {
                HStack(spacing: 14) {
                    MeetingLegend(title: "You", color: .accentColor)
                    MeetingLegend(title: "Others", color: .green)
                    Spacer(minLength: 0)
                }
            } else {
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

            HStack(spacing: 10) {
                Button("Discard…", role: .destructive) {
                    confirmsDiscard = true
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                Spacer()
                Button {
                    meetings.setPaused(!meetings.isPaused)
                } label: {
                    Label(meetings.isPaused ? "Resume" : "Pause", systemImage: meetings.isPaused ? "play.fill" : "pause.fill")
                }
                .controlSize(.large)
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
                .controlSize(.large)
                .keyboardShortcut("r", modifiers: .command)
                .help("End Meeting (⌘R)")
            }
        }
        .confirmationDialog("Discard this recording?", isPresented: $confirmsDiscard) {
            Button("Discard Recording", role: .destructive) { meetings.discard() }
            Button("Keep Recording", role: .cancel) {}
        } message: {
            Text("What has been recorded is deleted. This cannot be undone.")
        }
    }

    /// Like "12:05" or "1:02:05".
    private static func time(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds.rounded(.down))
            .formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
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

/// One thing that holds of every recording, said in a few words.
private struct MeetingPromise: View {
    let title: LocalizedStringKey
    let symbolName: String

    var body: some View {
        Label(title, systemImage: symbolName)
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }
}

private struct MeetingLegend: View {
    let title: LocalizedStringKey
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }
}

/// What has been said so far, with the newest at the bottom and in view.
private struct MeetingLiveTranscript: View {
    @Environment(MeetingController.self) private var meetings

    var body: some View {
        let lines = meetings.liveLines
        let draft = meetings.liveDraft
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if lines.isEmpty, draft == nil {
                        Text("Listening…")
                            .font(.callout)
                            .foregroundStyle(.tertiary)
                    }
                    ForEach(lines) { line in row(line) }
                    if let draft { row(draft) }
                    Color.clear.frame(height: 1).id(Self.bottom)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
            .frame(height: 200)
            .background(.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12))
            .onChange(of: draft ?? lines.last) {
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(Self.bottom, anchor: .bottom)
                }
            }
        }
    }

    private func row(_ line: MeetingController.LiveLine) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(line.isUser ? "You" : "Others")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(line.isUser ? Color.accentColor : .green)
                Text(verbatim: Self.time(line.start))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
            Text(verbatim: line.text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private static let bottom = "bottom"

    private static func time(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds.rounded(.down))
            .formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}

/// The last few seconds as bars, newest on the right, in the colour of the
/// side that was the louder: the user or the others.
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
                let color: Color = if let moment, level > 0.05, !isPaused {
                    moment.microphone >= moment.system ? .accentColor : .green
                } else {
                    .primary.opacity(0.18)
                }
                context.fill(Path(roundedRect: rect, cornerRadius: width / 2), with: .color(color))
            }
        }
        .animation(.linear(duration: 0.1), value: history)
        .accessibilityElement()
        .accessibilityLabel("Sound level")
        .accessibilityValue(Text(Double(max(history.last?.microphone ?? 0, history.last?.system ?? 0)), format: .percent.precision(.fractionLength(0))))
    }
}

// MARK: - History

/// Meetings recorded before, newest first, a day at a time.
private struct MeetingHistory: View {
    let search: String
    var onOpen: (UUID) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(SpeakerAnalysisController.self) private var speakers
    @Query private var files: [ImportedFile]

    init(search: String, onOpen: @escaping (UUID) -> Void) {
        self.search = search
        self.onOpen = onOpen
        let prefix = ImportedAudioStore.meetingPrefix
        _files = Query(
            filter: #Predicate<ImportedFile> { $0.audioFileName.starts(with: prefix) },
            sort: \.importedAt, order: .reverse
        )
    }

    private var days: [(day: Date, files: [ImportedFile])] {
        let term = search.trimmingCharacters(in: .whitespaces)
        let calendar = Calendar.current
        var days: [(day: Date, files: [ImportedFile])] = []
        // The query already returns newest first, so each day's files are adjacent.
        for file in files {
            guard term.isEmpty || file.title.localizedCaseInsensitiveContains(term)
                || file.transcript.localizedCaseInsensitiveContains(term) else { continue }
            let day = calendar.startOfDay(for: file.importedAt)
            if days.last?.day != day { days.append((day, [])) }
            days[days.count - 1].files.append(file)
        }
        return days
    }

    var body: some View {
        if files.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: 26))
                    .foregroundStyle(.tertiary)
                Text("No meetings yet")
                    .font(.headline)
                Text("Start a recording when your next call begins.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
        } else {
            let days = days
            if days.isEmpty {
                Text("No meetings match “\(search)”.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            }
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(days, id: \.day) { day in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(verbatim: Self.heading(for: day.day))
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 4)
                        VStack(spacing: 0) {
                            ForEach(day.files) { file in
                                if file.persistentModelID != day.files.first?.persistentModelID {
                                    Divider().padding(.leading, 86)
                                }
                                MeetingRow(file: file) {
                                    onOpen(file.stableID)
                                } onDelete: {
                                    speakers.cancel(file)
                                    ImportedAudioStore.delete(fileNamed: file.audioFileName)
                                    modelContext.delete(file)
                                }
                            }
                        }
                        .cardBackground()
                    }
                }
            }
        }
    }

    /// "Today", "Yesterday", or the day, like "Thursday, December 17".
    private static func heading(for day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return String(localized: "Today") }
        if Calendar.current.isDateInYesterday(day) { return String(localized: "Yesterday") }
        return day.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }
}

/// One meeting: when, what it was called, how long, and how many spoke.
private struct MeetingRow: View {
    let file: ImportedFile
    var onOpen: () -> Void
    var onDelete: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onOpen) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(file.importedAt, format: .dateTime.hour().minute())
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 58, alignment: .leading)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: file.title)
                        .fontWeight(.semibold)
                        .lineLimit(1)
                    if file.transcript.isEmpty {
                        Text(file.pausedAt == nil ? "No voice found in recording" : "Transcription paused")
                            .italic()
                            .foregroundStyle(.secondary)
                    } else {
                        // One line is shown; an hour of text is not laid out for it.
                        Text(verbatim: String(file.transcript.prefix(200)))
                            .lineLimit(1)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        Label {
                            Text(
                                Duration.seconds(file.duration.rounded()),
                                format: .units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2)
                            )
                        } icon: {
                            Image(systemName: "clock")
                        }
                        let speakerCount = Set(file.segments.compactMap(\.speaker)).count
                        if speakerCount > 0 {
                            Text(verbatim: "·").foregroundStyle(.tertiary)
                            Label("\(speakerCount) speakers", systemImage: "person.2")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .labelStyle(.titleAndIcon)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .opacity(isHovered ? 1 : 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(isHovered ? 0.04 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Open", action: onOpen)
            if !file.transcript.isEmpty {
                Button("Copy Transcript") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(file.transcript, forType: .string)
                }
            }
            Divider()
            Button("Delete", role: .destructive, action: onDelete)
        }
    }
}

/// The detail screen of the meeting with the given id, whether it is still
/// being transcribed or already saved.
private struct MeetingDetail: View {
    let id: UUID
    var onBack: () -> Void

    @Environment(FileImportController.self) private var importer
    @Query private var files: [ImportedFile]

    init(id: UUID, onBack: @escaping () -> Void) {
        self.id = id
        self.onBack = onBack
        _files = Query(filter: #Predicate<ImportedFile> { $0.importID == id })
    }

    var body: some View {
        ImportDetailView(job: importer.job(withID: id), file: files.first, onBack: onBack)
    }
}
