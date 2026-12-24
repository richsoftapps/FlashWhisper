//
//  RecordingCleaner.swift
//  FlashWhisper
//

import Foundation
import Observation
import SwiftUI
import SwiftData

extension ImportedFile {
    /// Only a new meeting explicitly marked for deletion can take this path.
    func discardProcessedAudio() {
        guard modelContext != nil, !isDeleted, isMeeting, discardAudioAfterProcessing, pausedAt == nil else { return }
        ImportedAudioStore.delete(fileNamed: audioFileName)
        guard existingAudioURL == nil else { return }
        discardAudioAfterProcessing = false
        try? modelContext?.save()
    }
}

/// How long the audio of what was recorded in the app is kept.
enum RecordingRetention: String, CaseIterable, Identifiable {
    case forever
    case day
    case week
    case twoWeeks
    case month
    case sixMonths
    case year

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .forever: "Forever"
        case .day: "1 day"
        case .week: "1 week"
        case .twoWeeks: "2 weeks"
        case .month: "1 month"
        case .sixMonths: "6 months"
        case .year: "1 year"
        }
    }

    /// Recordings made before this are no longer kept. `nil` keeps them all.
    func cutoff(from now: Date = .now) -> Date? {
        let age: DateComponents? = switch self {
        case .forever: nil
        case .day: DateComponents(day: -1)
        case .week: DateComponents(day: -7)
        case .twoWeeks: DateComponents(day: -14)
        case .month: DateComponents(month: -1)
        case .sixMonths: DateComponents(month: -6)
        case .year: DateComponents(year: -1)
        }
        return age.flatMap { Calendar.current.date(byAdding: $0, to: now) }
    }

    static var current: RecordingRetention {
        UserDefaults.standard.string(forKey: SettingsKey.recordingRetention).flatMap(Self.init(rawValue:)) ?? .forever
    }
}

/// Deletes the audio of dictations, recordings and meetings older than the
/// "Keep recordings for" setting allows. Their text stays in the history.
/// Dictations without any text go altogether after `daysWithoutText`.
///
/// Files the user imported are left alone: they are copies of the user's own
/// files and not recordings.
@Observable
final class RecordingCleaner {
    @ObservationIgnored private let modelContainer: ModelContainer
    @ObservationIgnored private let importer: FileImportController
    @ObservationIgnored private let speakers: SpeakerAnalysisController
    @ObservationIgnored private var schedule: Task<Void, Never>?

    /// The app runs for days at a time, so launch alone is not often enough.
    private static let interval = Duration.seconds(3600)
    /// How long a dictation in which no words were found is kept, to listen
    /// to in case they were missed.
    static let daysWithoutText = 7

    init(modelContainer: ModelContainer, importer: FileImportController, speakers: SpeakerAnalysisController) {
        self.modelContainer = modelContainer
        self.importer = importer
        self.speakers = speakers
    }

    /// Cleans up now and then once an hour, for as long as the app runs.
    func start() {
        guard schedule == nil else { return }
        schedule = Task { [weak self] in
            while !Task.isCancelled {
                self?.removeProcessedAudio()
                self?.sweep()
                self?.deleteDictationsWithoutText()
                try? await Task.sleep(for: Self.interval)
            }
        }
    }

    /// Also handles an app quit during speaker analysis, and retries file removal errors.
    private func removeProcessedAudio() {
        let pending = FetchDescriptor<ImportedFile>(predicate: #Predicate { $0.discardAudioAfterProcessing })
        let busy = busyRecordings
        for file in (try? modelContainer.mainContext.fetch(pending)) ?? [] {
            guard !busy.contains(file.persistentModelID), speakers.phase(for: file)?.isRunning != true else { continue }
            file.discardProcessedAudio()
        }
    }

    /// How many recordings would be deleted right away under `retention`.
    func expiredCount(for retention: RecordingRetention) -> Int {
        let expired = expired(for: retention)
        return expired.dictations.count + expired.files.count
    }

    /// Deletes the audio that `retention` no longer keeps.
    func sweep(for retention: RecordingRetention = .current) {
        let expired = expired(for: retention)
        guard !expired.dictations.isEmpty || !expired.files.isEmpty else { return }
        for dictation in expired.dictations {
            DictationAudioStore.delete(fileNamed: dictation.audioFileName)
            // Empty is how a dictation without a recording is told.
            dictation.audioFileName = ""
        }
        for file in expired.files {
            // The name stays: its prefix is what makes this a meeting. Screens
            // check that the file is there before offering to play it.
            ImportedAudioStore.delete(fileNamed: file.audioFileName)
        }
        do {
            try modelContainer.mainContext.save()
        } catch {
            ErrorLog.record(error, in: "Recording cleanup")
        }
    }

    /// Deletes the dictations that have had no text for `daysWithoutText`,
    /// with their recordings. Meetings and imported files are never deleted,
    /// and neither is what could not be transcribed while there is its audio.
    func deleteDictationsWithoutText(now: Date = .now) {
        guard let cutoff = Calendar.current.date(byAdding: .day, value: -Self.daysWithoutText, to: now) else { return }
        let context = modelContainer.mainContext
        do {
            let busy = busyRecordings
            let old = try context.fetch(FetchDescriptor<Dictation>(
                predicate: #Predicate { $0.text == "" && $0.createdAt < cutoff && $0.pausedAt == nil }
            )).filter {
                !busy.contains($0.persistentModelID) && !($0.transcriptionFailed && !$0.audioFileName.isEmpty)
            }
            guard !old.isEmpty else { return }
            let audioFileNames = old.map(\.audioFileName)
            old.forEach(context.delete)
            try context.save()
            audioFileNames.forEach(DictationAudioStore.delete(fileNamed:))
        } catch {
            ErrorLog.record(error, in: "Recording cleanup")
        }
    }

    private var busyRecordings: Set<PersistentIdentifier> {
        Set(importer.jobs.compactMap { $0.replacement?.persistentModelID })
    }

    private func expired(for retention: RecordingRetention) -> (dictations: [Dictation], files: [ImportedFile]) {
        guard let cutoff = retention.cutoff() else { return ([], []) }
        let context = modelContainer.mainContext

        let dictations = (try? context.fetch(FetchDescriptor<Dictation>(
            predicate: #Predicate { $0.createdAt < cutoff && $0.audioFileName != "" && $0.pausedAt == nil }
        ))) ?? []

        let meeting = ImportedAudioStore.meetingPrefix
        // Recordings without the prefix are from when they were kept whatever
        // was chosen, and still are.
        let recording = ImportedAudioStore.recordingPrefix
        // A paused transcription needs its audio to carry on.
        let files = (try? context.fetch(FetchDescriptor<ImportedFile>(
            predicate: #Predicate {
                $0.importedAt < cutoff && $0.pausedAt == nil
                    && ($0.audioFileName.starts(with: meeting) || $0.audioFileName.starts(with: recording))
            }
        ))) ?? []

        let busy = busyRecordings
        return (
            dictations.filter { !busy.contains($0.persistentModelID) && speakers.phase(for: $0)?.isRunning != true },
            files.filter { file in
                ImportedAudioStore.existingURL(forFileNamed: file.audioFileName) != nil
                    // Not while it is being transcribed again or its speakers worked out.
                    && !busy.contains(file.persistentModelID)
                    && speakers.phase(for: file)?.isRunning != true
            }
        )
    }
}
