//
//  RecordingEntries.swift
//  FlashWhisper
//

import SwiftData
import SwiftUI

/// One row of a list of recordings: a dictation or an imported file.
enum RecordingEntry: Identifiable {
    case dictation(Dictation)
    case file(ImportedFile)

    var id: PersistentIdentifier {
        switch self {
        case .dictation(let dictation): dictation.persistentModelID
        case .file(let file): file.persistentModelID
        }
    }

    var date: Date {
        switch self {
        case .dictation(let dictation): dictation.createdAt
        case .file(let file): file.importedAt
        }
    }

    /// Whether anything was heard. A paused or failed transcription may still
    /// find some.
    var hasSpeech: Bool {
        switch self {
        case .dictation(let dictation):
            !dictation.text.isEmpty || dictation.pausedAt != nil || dictation.transcriptionFailed
        case .file(let file): !file.transcript.isEmpty || file.pausedAt != nil
        }
    }

    /// Whether the title, the text, a note or the app dictated into contains `term`.
    func matches(_ term: String) -> Bool {
        switch self {
        case .dictation(let dictation):
            dictation.text.localizedCaseInsensitiveContains(term)
                || dictation.appName.localizedCaseInsensitiveContains(term)
                || dictation.customTitle?.localizedCaseInsensitiveContains(term) == true
                || dictation.hasNote(containing: term)
        case .file(let file):
            file.title.localizedCaseInsensitiveContains(term)
                || file.transcript.localizedCaseInsensitiveContains(term)
                || file.hasNote(containing: term)
        }
    }

    var recording: any SavedTranscript {
        switch self {
        case .dictation(let dictation): dictation
        case .file(let file): file
        }
    }

    /// What Copy puts on the clipboard, with the names of the speakers.
    var copyText: String { recording.transcript.isEmpty ? "" : recording.textWithSpeakers }

    func delete(player: ImportedAudioPlayer, speakers: SpeakerAnalysisController, importer: FileImportController) {
        if player.url == recording.speakerAudioURL { player.unload() }
        if let job = importer.job(for: recording) { importer.remove(job.id) }
        speakers.cancel(recording)
        recording.delete()
    }

    /// Both kinds in one list.
    static func newestFirst(_ dictations: [Dictation], _ files: [ImportedFile]) -> [RecordingEntry] {
        (dictations.map(Self.dictation) + files.map(Self.file)).sorted { $0.date > $1.date }
    }
}

/// The recording whose detail screen is open.
enum OpenedRecording {
    /// The id of an import job, which its saved file keeps as `importID`, so
    /// the detail screen survives the job finishing.
    case file(UUID)
    case dictation(Dictation)

    var id: AnyHashable {
        switch self {
        case .file(let id): id
        case .dictation(let dictation): dictation.persistentModelID
        }
    }

    /// `false` for a dictation deleted since, which must not be shown. The
    /// detail screen of a file finds out by itself.
    var exists: Bool {
        switch self {
        case .file: true
        case .dictation(let dictation): dictation.modelContext != nil && !dictation.isDeleted
        }
    }
}

/// The detail screen of a dictation or an imported file.
struct RecordingDetail: View {
    let recording: OpenedRecording
    var onBack: () -> Void

    var body: some View {
        switch recording {
        case .file(let id): FileDetail(id: id, onBack: onBack)
        case .dictation(let dictation): DictationDetailView(dictation: dictation, onBack: onBack)
        }
    }
}

/// The detail screen of the import with the given id, whether it is still
/// running or already saved.
private struct FileDetail: View {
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
        TranscriptDetailView(job: importer.job(withID: id), recording: files.first, onBack: onBack)
    }
}

/// Rows for dictations and imported files, which play, open and delete them,
/// one under the other. They share the player in the environment.
struct RecordingEntryList: View {
    let entries: [RecordingEntry]
    var onOpen: (OpenedRecording) -> Void

    @Environment(FileImportController.self) private var importer
    @Environment(SpeakerAnalysisController.self) private var speakers
    @Environment(ImportedAudioPlayer.self) private var player
    @Environment(RecordingSelection.self) private var selection: RecordingSelection?
    @Environment(\.listsOnlyMeetings) private var showsCards
    /// Waits for the user to confirm: a deleted recording cannot be brought back.
    @State private var deleting: RecordingEntry?

    var body: some View {
        let firstID = entries.first?.id
        LazyVStack(spacing: showsCards ? MeetingCardMetrics.spacing : 0) {
            ForEach(entries) { entry in
                VStack(spacing: 0) {
                    if entry.id != firstID, !showsCards {
                        // From where the text begins.
                        Divider()
                            .opacity(0.7)
                            .padding(.leading, RecordingRowMetrics.textInset)
                            .padding(.leading, selection?.isActive == true ? RecordingRowMetrics.checkmarkWidth : 0)
                            .padding(.trailing, RecordingRowMetrics.inset)
                    }
                    row(for: entry)
                }
            }
        }
        // The text is in line with the page; the highlight reaches past it.
        .padding(.horizontal, showsCards ? 0 : -RecordingRowMetrics.inset)
        .confirmationDialog(
            "Delete this recording?",
            isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } },
            presenting: deleting
        ) { entry in
            Button("Delete", role: .destructive) {
                entry.delete(player: player, speakers: speakers, importer: importer)
            }
        } message: { _ in
            Text("Its text and audio are deleted. This can't be undone.")
        }
    }

    @ViewBuilder
    private func row(for entry: RecordingEntry) -> some View {
        switch entry {
        case .dictation(let dictation):
            DictationRow(dictation: dictation) {
                onOpen(.dictation(dictation))
            } onDelete: {
                deleting = entry
            }
        case .file(let file):
            ImportedFileRow(file: file) {
                onOpen(.file(file.stableID))
            } onDelete: {
                deleting = entry
            }
        }
    }
}

extension ImportedFile {
    /// Whether the title is the one a recording gets by itself, like
    /// "Recording, Dec 22, 2026 at 4:18 PM", and not a file's or the user's.
    var isNamedByDate: Bool { RecordingTitle.isKindAndDate(title) }

    /// The title in a list, which has the day and the time of its own.
    var listTitle: String { isMeeting ? RecordingTitle.callApp(in: title) ?? title : title }
}

/// Says that recordings are left out of a list because nothing was heard in
/// them, with the way to see them.
struct SilentRecordingsNote: View {
    let hiddenCount: Int

    @AppStorage(SettingsKey.showsSilentRecordings) private var showsSilent = false

    var body: some View {
        HStack(spacing: 6) {
            Text(hiddenCount == 1
                ? "1 recording without speech is hidden."
                : "\(hiddenCount) recordings without speech are hidden.")
                .foregroundStyle(.secondary)
            Button("Show") { showsSilent = true }
                .buttonStyle(.link)
        }
        .font(.caption)
        .frame(maxWidth: .infinity)
    }
}
