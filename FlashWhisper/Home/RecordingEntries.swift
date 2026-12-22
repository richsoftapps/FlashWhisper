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

    /// Whether anything was heard. A paused transcription may still find some.
    var hasSpeech: Bool {
        switch self {
        case .dictation(let dictation): !dictation.text.isEmpty
        case .file(let file): !file.transcript.isEmpty || file.pausedAt != nil
        }
    }

    /// Whether the title, the text or the app dictated into contains `term`.
    func matches(_ term: String) -> Bool {
        switch self {
        case .dictation(let dictation):
            dictation.text.localizedCaseInsensitiveContains(term)
                || dictation.appName.localizedCaseInsensitiveContains(term)
        case .file(let file):
            file.title.localizedCaseInsensitiveContains(term)
                || file.transcript.localizedCaseInsensitiveContains(term)
        }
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
        ImportDetailView(job: importer.job(withID: id), file: files.first, onBack: onBack)
    }
}

/// Rows for dictations and imported files, which play, open and delete them,
/// in one card. They share the player in the environment.
struct RecordingEntryList: View {
    let entries: [RecordingEntry]
    var onOpen: (OpenedRecording) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(SpeakerAnalysisController.self) private var speakers
    @Environment(ImportedAudioPlayer.self) private var player

    var body: some View {
        let firstID = entries.first?.id
        LazyVStack(spacing: 0) {
            ForEach(entries) { entry in
                VStack(spacing: 0) {
                    if entry.id != firstID {
                        // From where the text begins.
                        Divider().padding(.leading, 16 + RecordingLinkMetrics.timeWidth + RecordingLinkMetrics.spacing)
                    }
                    row(for: entry)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .cardBackground()
    }

    @ViewBuilder
    private func row(for entry: RecordingEntry) -> some View {
        switch entry {
        case .dictation(let dictation):
            DictationRow(dictation: dictation) {
                onOpen(.dictation(dictation))
            } onDelete: {
                if player.url == DictationAudioStore.url(forFileNamed: dictation.audioFileName) {
                    player.unload()
                }
                speakers.cancel(dictation)
                dictation.delete()
            }
        case .file(let file):
            ImportedFileRow(file: file) {
                onOpen(.file(file.stableID))
            } onDelete: {
                if player.url == ImportedAudioStore.url(forFileNamed: file.audioFileName) {
                    player.unload()
                }
                speakers.cancel(file)
                ImportedAudioStore.delete(fileNamed: file.audioFileName)
                modelContext.delete(file)
            }
        }
    }
}

enum RecordingLinkMetrics {
    static let timeWidth: CGFloat = 60
    static let spacing: CGFloat = 12
}

/// The part of a row that opens the recording: the time it was made, and next
/// to it what the row says.
struct RecordingLink<Content: View>: View {
    let date: Date
    var action: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: RecordingLinkMetrics.spacing) {
                Text(date, format: .dateTime.hour().minute())
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: RecordingLinkMetrics.timeWidth, alignment: .leading)
                content
                    .font(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

extension ImportedFile {
    /// Whether the title is the one a recording gets by itself, like
    /// "Recording, Dec 22, 2026 at 4:18 PM", and not a file's or the user's.
    var isNamedByDate: Bool { RecordingTitle.isKindAndDate(title) }
}
