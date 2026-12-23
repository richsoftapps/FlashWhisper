//
//  MeetingsView.swift
//  FlashWhisper
//

import SwiftData
import SwiftUI

/// The Meetings page: the meetings recorded before, with the button that
/// records a new one always in the header. While a meeting runs, what is being
/// said takes the whole page; the list is one click away.
struct MeetingsView: View {
    @Environment(MeetingController.self) private var meetings

    /// The open meeting: the id of its import job, which its saved file keeps.
    @State private var openID: UUID?
    /// Whether the user went back to the list while a meeting is recorded.
    @State private var leftLiveMeeting = false
    @State private var search = ""
    @State private var showsSearch = false
    @Environment(AppNavigation.self) private var navigation
    @State private var selection = RecordingSelection()

    var body: some View {
        Group {
            if let openID {
                MeetingDetail(id: openID) {
                    self.openID = nil
                }
                .environment(\.recordingSearchTerm, search)
            } else if meetings.isUnderWay, !leftLiveMeeting {
                MeetingLiveView {
                    leftLiveMeeting = true
                } onFinish: {
                    openID = $0
                }
            } else {
                list
            }
        }
        .onChange(of: meetings.phase) { _, phase in
            // The next meeting opens by itself again.
            if phase == .idle { leftLiveMeeting = false }
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            if selection.isActive {
                SelectionHeader(selection: selection)
            } else {
                PageHeader(title: "Meetings") {
                    EmptyView()
                } actions: {
                    if showsSearch {
                        SearchField(prompt: "Search meetings", text: $search) { showsSearch = false }
                    } else {
                        BarGroup {
                            Button { showsSearch = true } label: {
                                Image(systemName: "magnifyingglass")
                            }
                            .keyboardShortcut("f", modifiers: .command)
                            .barTip("Search meetings", keys: "⌘F")
                        }
                    }
                    BarGroup {
                        Button { navigation.openSettings(.meetings) } label: {
                            Image(systemName: "gearshape")
                        }
                        .barTip("Meeting settings")
                    }
                    if !meetings.isUnderWay {
                        StartMeetingButton()
                    }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if meetings.isUnderWay {
                        MeetingUnderWayBar { leftLiveMeeting = false }
                    } else if search.isEmpty, !selection.isActive {
                        // Out of the way of what is searched for or picked.
                        MeetingNotices()
                        MeetingsComingUp()
                    }
                    MeetingJobs { openID = $0 }
                    MeetingHistory(search: search, selection: selection) { openID = $0 }
                }
                .padding(.horizontal, 28)
                .padding(.top, 20)
                .padding(.bottom, 28)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
    }
}

// MARK: - Above the list

private struct StartMeetingButton: View {
    @Environment(MeetingController.self) private var meetings

    var body: some View {
        Button {
            Task { await meetings.start() }
        } label: {
            Label("Record", systemImage: "record.circle")
        }
        .buttonStyle(.borderedProminent)
        .tint(.red)
        .fixedSize()
        .keyboardShortcut("r", modifiers: .command)
        .disabled(meetings.phase != .idle)
        .help("Record a meeting (⌘R)")
    }
}

/// What to know before recording: a call that is going on, that only half of
/// it would be heard, and why the last recording failed. Nothing otherwise.
private struct MeetingNotices: View {
    @Environment(MeetingController.self) private var meetings
    @Environment(MeetingCalendar.self) private var calendar
    @Environment(PermissionsModel.self) private var permissions

    var body: some View {
        let needsSystemAudio = permissions.status(of: .systemAudio) != .granted
        // One in the calendar has its own row below, with the same button.
        let call = meetings.activeCall.flatMap { calendar.event(for: $0) == nil ? $0 : nil }
        if call != nil || needsSystemAudio || meetings.errorMessage != nil {
            VStack(alignment: .leading, spacing: 14) {
                if let call {
                    HStack(spacing: 12) {
                        Text("\(call.appName) call in progress")
                        Spacer(minLength: 12)
                        Button("Record") {
                            Task { await meetings.start() }
                        }
                        .disabled(meetings.phase != .idle)
                    }
                    .padding(.horizontal, MeetingCardMetrics.inset)
                    .padding(.vertical, 12)
                    .meetingCard()
                }
                SystemAudioNote()
                if let message = meetings.errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// The meeting that is being recorded, over the list. Leads back to it.
private struct MeetingUnderWayBar: View {
    var onOpen: () -> Void

    @Environment(MeetingController.self) private var meetings

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 10) {
                Circle()
                    .fill(meetings.isPaused ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text(verbatim: meetings.title.isEmpty ? String(localized: "Untitled Meeting") : meetings.title)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                Text(meetings.phase == .saving ? "Saving the recording…" : meetings.isPaused ? "Paused" : "Happening now")
                    .foregroundStyle(.secondary)
                Spacer(minLength: 12)
                if meetings.phase == .recording {
                    MeetingClock()
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .meetingCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show the meeting being recorded")
    }
}

/// Meetings that are being transcribed, or could not be. Shows nothing without any.
private struct MeetingJobs: View {
    var onOpen: (UUID) -> Void

    @Environment(FileImportController.self) private var importer

    var body: some View {
        let jobs = importer.jobs.filter(\.isMeeting)
        if !jobs.isEmpty {
            VStack(spacing: 10) {
                ForEach(jobs) { job in
                    ImportJobRow(job: job) {
                        onOpen(job.id)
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
    }
}

/// The page before the first meeting: what recording one does.
private struct MeetingsIntroduction: View {
    @Environment(MeetingController.self) private var meetings

    var body: some View {
        VStack(spacing: 6) {
            Text("No Meetings Yet")
                .font(.system(size: 13, weight: .semibold))
            Text("Record a call and read who said what. It stays on this Mac. Let the others know that you are recording.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 290)
            Button("Record") { Task { await meetings.start() } }
                .disabled(meetings.phase != .idle)
                .padding(.top, 12)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 64)
    }
}

// MARK: - History

/// Meetings recorded before, newest first, a day at a time.
private struct MeetingHistory: View {
    let search: String
    let selection: RecordingSelection
    var onOpen: (UUID) -> Void

    @Environment(MeetingController.self) private var meetings
    @Environment(FileImportController.self) private var importer
    /// All rows share one player.
    @State private var player = ImportedAudioPlayer()
    @AppStorage(SettingsKey.showsSilentRecordings) private var showsSilent = false
    @Query private var files: [ImportedFile]

    init(search: String, selection: RecordingSelection, onOpen: @escaping (UUID) -> Void) {
        self.search = search
        self.selection = selection
        self.onOpen = onOpen
        let prefix = ImportedAudioStore.meetingPrefix
        _files = Query(
            filter: #Predicate<ImportedFile> { $0.audioFileName.starts(with: prefix) },
            sort: \.importedAt, order: .reverse
        )
    }

    /// Those the search finds, with and without speech.
    private var found: [ImportedFile] {
        let term = search.trimmingCharacters(in: .whitespaces)
        return files.filter {
            term.isEmpty || $0.title.localizedCaseInsensitiveContains(term)
                || $0.transcript.localizedCaseInsensitiveContains(term)
        }
    }

    private static func days(of files: [ImportedFile]) -> [(day: Date, files: [ImportedFile])] {
        let calendar = Calendar.current
        var days: [(day: Date, files: [ImportedFile])] = []
        // The query already returns newest first, so each day's files are adjacent.
        for file in files {
            let day = calendar.startOfDay(for: file.importedAt)
            if days.last?.day != day { days.append((day, [])) }
            days[days.count - 1].files.append(file)
        }
        return days
    }

    var body: some View {
        if files.isEmpty {
            // Not while the first one is recorded or transcribed.
            if !meetings.isUnderWay, !importer.jobs.contains(where: \.isMeeting) {
                MeetingsIntroduction()
            }
        } else {
            let found = found
            let heard = found.filter { RecordingEntry.file($0).hasSpeech }
            let days = Self.days(of: showsSilent ? found : heard)
            let silentCount = found.count - heard.count
            if found.isEmpty {
                ContentUnavailableView.search(text: search)
                    .frame(maxWidth: .infinity)
            }
            LazyVStack(alignment: .leading, spacing: 16) {
                if !days.isEmpty { MeetingSectionTitle(title: "Recorded") }
                ForEach(days, id: \.day) { day in
                    VStack(alignment: .leading, spacing: 8) {
                        MeetingDayTitle(title: Self.heading(for: day.day))
                        RecordingEntryList(entries: day.files.map(RecordingEntry.file)) { opened in
                            if case .file(let id) = opened { onOpen(id) }
                        }
                    }
                }
            }
            .selectable(days.flatMap(\.files).map(RecordingEntry.file), with: selection)
            .environment(player)
            .environment(\.listsOnlyMeetings, true)
            .environment(\.recordingSearchTerm, search.trimmingCharacters(in: .whitespaces))
            .onChange(of: search) { player.unload() }
            .onDisappear { player.unload() }
            if silentCount > 0 {
                if showsSilent {
                    Button("Hide Recordings Without Speech") { showsSilent = false }
                        .buttonStyle(.link)
                        .font(.caption)
                        .frame(maxWidth: .infinity)
                } else {
                    SilentRecordingsNote(hiddenCount: silentCount)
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
        TranscriptDetailView(
            job: importer.job(withID: id), recording: files.first, backTip: "Back to Meetings", onBack: onBack
        )
    }
}
