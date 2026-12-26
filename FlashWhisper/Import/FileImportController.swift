//
//  FileImportController.swift
//  FlashWhisper
//

import AVFoundation
import Foundation
import Observation
import SwiftData
import UniformTypeIdentifiers

/// Transcribes new files and saved recordings one at a time.
@Observable
final class FileImportController {
    @Observable
    final class Job: Identifiable {
        enum State: Equatable {
            case waiting
            /// Pulling the audio track out of a video.
            case extractingAudio
            case readingAudio
            case transcribing
            /// Asked to pause; the model is stopping.
            case pausing
            case review(TranscriptCandidate)
            case failed(String)
        }

        let id: UUID
        let url: URL
        /// The file's name without its extension, as shown to the user.
        let title: String
        /// BCP-47 code of the spoken language, or `nil` to let the model detect it.
        fileprivate(set) var language: String?
        /// Whether `language` was named for this very job, so that a model
        /// that does not know it is an error. Otherwise it is the app-wide
        /// choice, and such a model detects the language.
        fileprivate(set) var requiresLanguage = false
        fileprivate(set) var pinnedModelID: SpeechModel.ID?
        fileprivate(set) var needsReview = false
        /// When set, use this recording's audio and replace only its transcript.
        let replacement: (any SavedTranscript)?
        /// Seconds of the audio that are already transcribed and kept, when
        /// this carries on a paused transcription. 0 to start at the beginning.
        fileprivate(set) var startOffset: TimeInterval = 0
        fileprivate(set) var state: State = .waiting
        /// The selection can change while this job is running.
        fileprivate(set) var modelName: String?
        /// What the model has produced so far, while `state` is `transcribing`.
        /// `nil` until the model is loaded and has started on the audio.
        fileprivate(set) var live: Live?
        /// Whether `url` needs `stopAccessingSecurityScopedResource` when the job ends.
        fileprivate var isSecurityScoped = false
        /// For a recorded meeting, when the microphone was the one talking
        /// (`MeetingMixer.Mix.speaking`). `nil` for an imported file.
        fileprivate var meetingSpeaking: Data?
        fileprivate var bookmarks: [TranscriptBookmark] = []
        fileprivate var discardAudio = false
        fileprivate var watchID: UUID?
        fileprivate var onFinish: (() -> Void)?
        /// The folder `MeetingRecorder` made for a recording, which is removed
        /// once the transcript is saved. `nil` for an imported file.
        fileprivate var recordingFolder: URL?

        var isMeeting: Bool { meetingSpeaking != nil }

        /// Whether this is the first transcript of something recorded in the
        /// app, whose audio is nowhere else.
        var isNewRecording: Bool { recordingFolder != nil && replacement == nil }

        /// Whether quitting now throws this away. A recording is found again
        /// at the next launch, and so is a file in the watched folder. One
        /// that failed has already said so.
        var isLostOnQuit: Bool {
            if case .failed = state { return false }
            return recordingFolder == nil && watchID == nil
        }

        var name: String { url.lastPathComponent }

        init(id: UUID = UUID(), url: URL, title: String? = nil, replacement: (any SavedTranscript)? = nil) {
            self.replacement = replacement
            self.id = id
            self.url = url
            self.title = title ?? Self.title(fromFileName: url.deletingPathExtension().lastPathComponent)
        }

        /// A file name as a title: downloaders write "Huang's Vision" as
        /// "Huang_s_Vision", since not every file system takes the original.
        static func title(fromFileName name: String) -> String {
            let title = name
                .replacing(/(\p{L})_s(?!\p{L})/) { "\($0.1)’s" }
                .replacing("_", with: " ")
                .split(separator: " ", omittingEmptySubsequences: true)
                .joined(separator: " ")
            return title.isEmpty ? name : title
        }
    }

    struct Live: Equatable {
        /// Share of the audio transcribed, from 0 to 1.
        var fraction: Double = 0
        var text = ""
        /// Seconds since the model started on the audio.
        var elapsed: TimeInterval = 0
        /// Seconds of audio transcribed per second, or `nil` before the first
        /// part is done.
        var speed: Double?
        /// Estimated seconds left, or `nil` when there is no speed yet.
        var remaining: TimeInterval?
        /// Where in the audio this carries on from, if it resumes a paused
        /// transcription, and the text that was there before. `text` starts
        /// with it.
        var resumedAt: TimeInterval?
        var textBefore = ""

        /// What has been transcribed since resuming.
        var textSinceResuming: String {
            String(text.dropFirst(textBefore.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// What the file picker and drag and drop accept.
    static let contentTypes: [UTType] = [.audio, .movie]

    /// Keep failed jobs in their original positions without scanning them again
    /// for each new file. Only the row reporting progress needs to redraw.
    private struct JobQueue {
        private var slots: [Job?] = []
        private var positions: [Job.ID: Int] = [:]
        private var cursor = 0

        var jobs: [Job] { slots.compactMap { $0 } }

        subscript(id: Job.ID) -> Job? {
            guard let index = positions[id] else { return nil }
            return slots[index]
        }

        mutating func append(_ job: Job) {
            positions[job.id] = slots.count
            slots.append(job)
        }

        mutating func nextWaiting() -> Job? {
            while cursor < slots.count {
                let job = slots[cursor]
                cursor += 1
                if job?.state == .waiting { return job }
            }
            return nil
        }

        mutating func retry(_ id: Job.ID) -> Bool {
            guard let index = positions[id], let job = slots[index], case .failed = job.state else { return false }
            job.state = .waiting
            cursor = min(cursor, index)
            return true
        }

        mutating func remove(_ id: Job.ID) -> Job? {
            guard let index = positions.removeValue(forKey: id) else { return nil }
            let job = slots[index]
            slots[index] = nil
            // Reclaim holes in batches instead of moving the tail on every removal.
            if positions.count <= slots.count / 2 {
                slots.removeAll { $0 == nil }
                for (index, job) in slots.enumerated() {
                    if let job { positions[job.id] = index }
                }
                cursor = 0
            }
            return job
        }
    }

    let watcher = WatchFolder()
    var emptyMeetingWarnings: [String] = []
    var canTranscribe: Bool { speechModels.selectedModel != nil }

    func waitForSpeakers(_ recording: any SavedTranscript) async {
        await speakers.waitForResult(recording)
    }

    private var queue = JobQueue()
    /// Recordings on their way from the queue to the list, without a transcript.
    @ObservationIgnored private var foldersBeingKept: Set<URL> = []

    /// Files still being worked on, and files that failed, oldest first.
    var jobs: [Job] { queue.jobs }

    func job(withID id: Job.ID) -> Job? { queue[id] }

    func job(for recording: any SavedTranscript) -> Job? {
        jobs.first { $0.replacement === recording }
    }

    @ObservationIgnored private let speechModels: SpeechModelManager
    @ObservationIgnored private let speakers: SpeakerAnalysisController
    @ObservationIgnored private let modelContainer: ModelContainer
    @ObservationIgnored private var worker: Task<Void, Never>?
    /// The model call of the running job, kept so that removing the job stops it.
    @ObservationIgnored private var transcription: (jobID: Job.ID, task: Task<Transcript, Error>)?
    /// The live text of the running job with vocabulary applied, kept so each
    /// report only works on what is new.
    @ObservationIgnored private var liveText = GrowingReplacement()

    /// What has come to its end since the queue was last empty.
    @ObservationIgnored private var finished: [FinishedTranscript] = []
    /// Called once the queue is empty, with all that came to its end by then.
    /// Not with what came from the watched folder, which works unseen.
    @ObservationIgnored var onFinished: ([FinishedTranscript]) -> Void = { _ in }

    init(speechModels: SpeechModelManager, speakers: SpeakerAnalysisController, modelContainer: ModelContainer) {
        self.speechModels = speechModels
        self.speakers = speakers
        self.modelContainer = modelContainer
        watcher.start(importer: self)
    }

    /// Queues files for transcription.
    func enqueue(_ urls: [URL], watchID: UUID? = nil, onFinish: (() -> Void)? = nil) {
        for url in urls {
            let job = Job(url: url)
            job.watchID = watchID
            job.onFinish = onFinish
            job.language = UserDefaults.standard.spokenLanguage
            job.isSecurityScoped = url.startAccessingSecurityScopedResource()
            let type = UTType(filenameExtension: url.pathExtension)
            if type.map({ type in Self.contentTypes.contains { type.conforms(to: $0) } }) != true {
                job.state = .failed(String(localized: "This is not an audio or video file."))
            }
            queue.append(job)
        }
        startWorkerIfNeeded()
    }

    /// Queues a meeting that has just been recorded. Its audio is copied, and
    /// the folder it is in is removed once the transcript is saved.
    /// - Returns: The id of its job, which the saved file keeps as `importID`.
    @discardableResult
    func enqueueMeeting(
        audio url: URL, title: String, speaking: Data, bookmarks: [TranscriptBookmark] = [], discardAudio: Bool = false
    ) -> Job.ID {
        let job = Job(url: url, title: title)
        job.language = UserDefaults.standard.spokenLanguage
        job.meetingSpeaking = speaking
        job.bookmarks = bookmarks
        job.discardAudio = discardAudio
        job.recordingFolder = url.deletingLastPathComponent()
        queue.append(job)
        startWorkerIfNeeded()
        return job.id
    }

    /// Queues a recording that is not a meeting, in the same way.
    func enqueueRecording(_ finished: MeetingRecorder.Finished) {
        let date = finished.info.startedAt.formatted(date: .abbreviated, time: .shortened)
        let job = Job(url: finished.audio, title: String(localized: "Recording, \(date)"))
        job.language = UserDefaults.standard.spokenLanguage
        job.recordingFolder = finished.audio.deletingLastPathComponent()
        queue.append(job)
        startWorkerIfNeeded()
    }

    /// Whether the recording in `folder` is already queued.
    func hasRecording(in folder: URL) -> Bool {
        let folder = folder.standardizedFileURL
        return foldersBeingKept.contains(folder) || jobs.contains { $0.recordingFolder?.standardizedFileURL == folder }
    }

    /// A replacement stays in the queue across navigation. Its original
    /// recording and transcript remain on disk until the new result is saved.
    func retranscribe(_ recording: any SavedTranscript, language: String?, modelID: SpeechModel.ID? = nil) {
        guard let id = modelID ?? speechModels.selectedModelID else { return }
        enqueueReplacement(recording, language: language, startOffset: 0, reviewWith: id)
    }

    func resume(_ recording: any SavedTranscript) {
        guard let pausedAt = recording.pausedAt else { return }
        if recording.isNotTranscribedYet {
            // Nothing to be consistent with, and the language may be why it
            // was cancelled: take the one chosen now.
            enqueueReplacement(recording, language: UserDefaults.standard.spokenLanguage, startOffset: 0,
                               requiresLanguage: false)
        } else {
            enqueueReplacement(recording, language: recording.pausedLanguage, startOffset: pausedAt)
        }
    }

    private func enqueueReplacement(_ recording: any SavedTranscript, language: String?, startOffset: TimeInterval,
                                    requiresLanguage: Bool = true, reviewWith modelID: SpeechModel.ID? = nil) {
        guard job(for: recording) == nil, let url = recording.existingAudioURL else { return }
        let id = (recording as? ImportedFile)?.stableID ?? UUID()
        guard queue[id] == nil else { return }
        if modelID == nil { speakers.cancel(recording) }
        let job = Job(id: id, url: url, title: recording.title, replacement: recording)
        job.language = language
        job.requiresLanguage = requiresLanguage
        job.pinnedModelID = modelID
        job.needsReview = modelID != nil
        job.startOffset = startOffset
        queue.append(job)
        startWorkerIfNeeded()
    }

    /// Stops the model on a job that is transcribing and saves what it has
    /// so far as a paused file, which `resume` carries on later.
    func pause(_ id: Job.ID) {
        guard let job = queue[id], job.state == .transcribing, transcription?.jobID == id else { return }
        // Set directly: the live text stays on screen until the file is saved.
        job.state = .pausing
        transcription?.task.cancel()
    }

    /// Cancels a waiting or running job, or dismisses a failed one, as the
    /// user asks for. That is about the transcript: something recorded in the
    /// app stays, to be transcribed later or deleted from the list.
    func cancel(_ id: Job.ID) {
        guard let job = queue[id], job.isNewRecording, let folder = job.recordingFolder else {
            remove(id)
            return
        }
        foldersBeingKept.insert(folder.standardizedFileURL)
        remove(id)
        Task {
            do {
                try await keepWithoutTranscript(job)
                MeetingRecorder.discard(folder)
            } catch {
                // Back where it was, rather than gone until the next launch.
                ErrorLog.record(error, in: "Recording")
                let failed = Job(id: job.id, url: job.url, title: job.title)
                failed.language = job.language
                failed.meetingSpeaking = job.meetingSpeaking
                failed.bookmarks = job.bookmarks
                failed.discardAudio = job.discardAudio
                failed.recordingFolder = folder
                failed.state = .failed(error.localizedDescription)
                queue.append(failed)
            }
            foldersBeingKept.remove(folder.standardizedFileURL)
        }
    }

    /// Lists a recording as one that is paused before its first word.
    private func keepWithoutTranscript(_ job: Job) async throws {
        // Its own copy: the cancelled run deletes the one it made.
        let name = if let speaking = job.meetingSpeaking {
            try await ImportedAudioStore.storeMeeting(job.url, speaking: speaking)
        } else {
            try await ImportedAudioStore.store(job.url, isRecording: job.isNewRecording)
        }
        let context = modelContainer.mainContext
        let audio = try? AVAudioFile(forReading: job.url)
        let file = ImportedFile(
            importID: job.id, title: job.title,
            duration: audio.map { Double($0.length) / $0.fileFormat.sampleRate } ?? 0, audioFileName: name
        )
        file.bookmarks = job.bookmarks
        file.discardAudioAfterProcessing = job.discardAudio
        file.pausedAt = 0
        context.insert(file)
        do {
            try context.save()
        } catch {
            context.delete(file)
            ImportedAudioStore.delete(fileNamed: name)
            throw error
        }
    }

    /// Takes a job out of the queue, and stops it if it is running.
    func remove(_ id: Job.ID) {
        guard let job = queue.remove(id) else { return }
        job.onFinish?()
        if transcription?.jobID == id {
            transcription?.task.cancel()
        }
        if job.isSecurityScoped {
            job.url.stopAccessingSecurityScopedResource()
        }
    }

    func retry(_ id: Job.ID) {
        if queue.retry(id) { startWorkerIfNeeded() }
    }

    // MARK: Worker

    private func startWorkerIfNeeded() {
        guard worker == nil else { return }
        worker = Task {
            while let job = queue.nextWaiting() {
                await run(job)
            }
            worker = nil
            guard !finished.isEmpty else { return }
            let all = finished
            finished = []
            onFinished(all)
        }
    }

    private func noteFinished(_ job: Job, _ outcome: FinishedTranscript.Outcome) {
        let file = job.replacement as? ImportedFile
        guard job.watchID == nil, file?.pendingWatchID == nil else { return }
        finished.append(FinishedTranscript(
            id: job.id, title: job.title, isMeeting: job.isMeeting || file?.isMeeting == true,
            dictation: job.replacement as? Dictation, outcome: outcome
        ))
    }

    private func run(_ job: Job) async {
        var storedName = ""
        do {
            let audioURL: URL
            if job.replacement != nil {
                // The audio is already kept. `storedName` stays empty, so
                // nothing below deletes it.
                audioURL = job.url
            } else {
                // Keep the audio first, then transcribe the kept file, so the
                // transcript always matches what is stored.
                setState(VideoAudioExtractor.isVideo(job.url) ? .extractingAudio : .readingAudio, of: job)
                if let speaking = job.meetingSpeaking {
                    storedName = try await ImportedAudioStore.storeMeeting(job.url, speaking: speaking)
                } else {
                    storedName = try await ImportedAudioStore.store(job.url, isRecording: job.isNewRecording)
                }
                // A job removed while it was running is dropped at the next step.
                guard queue[job.id] === job, let stored = ImportedAudioStore.url(forFileNamed: storedName) else {
                    ImportedAudioStore.delete(fileNamed: storedName)
                    return
                }
                audioURL = stored
            }

            let context = modelContainer.mainContext
            // A paused transcription carries on with the audio it has not
            // heard yet; everything the model reports is relative to that.
            let kept = job.startOffset > 0 ? job.replacement : nil
            let keptText = kept?.transcript ?? ""
            if let kept {
                // Resuming goes straight back to where it was: the text so
                // far and its progress show at once, not the steps of a new
                // import, while the rest of the audio is read.
                beginResuming(job, at: job.startOffset, of: kept.duration, textBefore: keptText)
            } else {
                setState(.readingAudio, of: job)
            }
            // Read whole even when resuming: reading from the middle of a
            // compressed file starts a fraction of a second off, which would
            // drop or repeat words where the two parts meet.
            let samples = try await AudioFileDecoder.samples(from: audioURL)
            guard queue[job.id] === job else {
                ImportedAudioStore.delete(fileNamed: storedName)
                return
            }
            // While the samples are here: the file's page draws its
            // waveform at once instead of decoding the audio again.
            // Dictations already store a waveform with the history entry.
            let deletingAudio = job.discardAudio || (job.replacement as? ImportedFile)?.discardAudioAfterProcessing == true
            if !(job.replacement is Dictation), !deletingAudio {
                Task.detached(priority: .utility) {
                    ImportedAudioStore.keepWaveform(of: samples, forAudioAt: audioURL)
                }
            }

            if kept == nil {
                setState(.transcribing, of: job)
            }
            let replacer = context.vocabularyReplacer()
            let audioSeconds = Double(samples.count) / AudioSource.modelSampleRate
            let offset = kept == nil ? 0 : min(max(job.startOffset, 0), audioSeconds)
            let remainingSeconds = audioSeconds - offset
            let remainingSamples = offset > 0
                ? Array(samples[min(Int(offset * AudioSource.modelSampleRate), samples.count)...])
                : samples
            let progress = LatestProgress()
            let clock = ContinuousClock()
            // Set by the first progress report, so loading the model does not
            // count towards the speed.
            var started: ContinuousClock.Instant?
            let task = Task { [weak self, speechModels] in
                func attempt(_ language: String?) async throws -> Transcript {
                    try await speechModels.transcribe(
                        .samples(remainingSamples, sampleRate: AudioSource.modelSampleRate),
                        options: TranscriptionOptions(
                            language: language, detectsUnsupportedLanguage: !job.requiresLanguage
                        ),
                        using: job.pinnedModelID,
                        onModel: { model in
                            guard self?.queue[job.id] === job else { return }
                            job.modelName = model.name
                        }
                    ) { [weak self] update in
                        progress.record(update)
                        let now = clock.now
                        Task { @MainActor [weak self] in
                            let start = started ?? now
                            started = start
                            self?.report(
                                update, elapsed: (now - start).seconds, audioSeconds: remainingSeconds,
                                doneBefore: audioSeconds > 0 ? offset / audioSeconds : 0, textBefore: keptText,
                                replacer: replacer, for: job
                            )
                        }
                    }
                }
                return try await Self.transcribeWithRetry(
                    ifEmpty: deletingAudio && keptText.isEmpty, language: job.language, attempt: attempt
                )
            }
            transcription = (job.id, task)
            defer { transcription = nil }
            var transcript: Transcript
            // Seconds of the audio that are transcribed, if it was paused.
            var pausedAt: TimeInterval?
            do {
                transcript = try await task.value
            } catch {
                // Pausing stops the model the same way removing the job does;
                // what tells them apart is that the job is still there.
                guard queue[job.id] === job, job.state == .pausing else { throw error }
                let latest = progress.latest
                let reached = offset + latest.fraction * remainingSeconds
                transcript = Transcript(text: Self.joined(latest.segments.map(\.text)), segments: latest.segments)
                // Paused within a breath of the end is simply finished.
                pausedAt = reached < audioSeconds - 0.5 ? reached : nil
            }
            var transcriptionSeconds = started.map { (clock.now - $0).seconds } ?? 0
            guard queue[job.id] === job else {
                ImportedAudioStore.delete(fileNamed: storedName)
                return
            }

            let corrected = replacer.apply(to: transcript, offset: offset)
            var text = corrected.text
            var segments = corrected.segments
            if let kept {
                // Added to what was transcribed before the pause.
                text = Self.joined([kept.transcript, text])
                segments = kept.segments.map { Transcript.Segment(text: $0.text, start: $0.start, end: $0.end) }
                    + segments
                transcriptionSeconds += kept.transcriptionSeconds
            }
            // Only a resume keeps earlier model names.
            var names = kept?.transcriptionModelNames ?? []
            if let name = job.modelName, !names.contains(name), pausedAt != offset {
                names.append(name)
            }
            let file: any SavedTranscript
            if let existing = job.replacement {
                guard existing.modelContext != nil, !existing.isDeleted else {
                    remove(job.id)
                    return
                }
                if text.isEmpty, !existing.transcript.isEmpty {
                    // A pause before the first complete segment has nothing to save.
                    if pausedAt != nil {
                        remove(job.id)
                    } else {
                        let message = String(localized: "No voice found. The previous transcript was kept.")
                        setState(.failed(message), of: job)
                        noteFinished(job, .failed(message))
                    }
                    return
                }
                file = existing
            } else {
                let imported = ImportedFile(
                    importID: job.id, title: job.title, duration: audioSeconds, audioFileName: storedName
                )
                imported.bookmarks = job.bookmarks
                imported.discardAudioAfterProcessing = job.discardAudio
                context.insert(imported)
                file = imported
            }
            var result = TranscriptCandidate(text: text, segments: segments, models: names,
                                             seconds: transcriptionSeconds, pausedAt: pausedAt)
            // With nothing to compare it to, the result is used right away.
            if job.needsReview, !file.transcript.isEmpty {
                result.inheritSpeakers(from: file.segments)
                setState(.review(result), of: job)
                noteFinished(job, .toCompare)
                return
            }
            // Before saving, which settles whether it came from the watched folder.
            let isFromWatchedFolder = (file as? ImportedFile)?.pendingWatchID != nil
            try save(result, for: job, to: file)
            if pausedAt == nil, !isFromWatchedFolder { noteFinished(job, text.isEmpty ? .empty : .ready) }
            if deletingAudio, pausedAt == nil, text.isEmpty {
                emptyMeetingWarnings.append(job.title)
            }
        } catch {
            ImportedAudioStore.delete(fileNamed: storedName)
            // Nothing to show for a job the user removed, which is also what
            // cancels its model call.
            guard queue[job.id] === job else { return }
            ErrorLog.record(error, in: job.isMeeting ? "Meeting transcription" : "Import")
            setState(.failed(error.localizedDescription), of: job)
            noteFinished(job, .failed(error.localizedDescription))
        }
    }

    /// Only automatic deletion opts into a second pass. The caller holds the
    /// decoded samples through both passes. Cancellation must never finalize a job.
    static func transcribeWithRetry(
        ifEmpty retry: Bool, language: String?, attempt: (String?) async throws -> Transcript
    ) async throws -> Transcript {
        func normalized(_ result: Transcript) -> Transcript {
            guard result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return result }
            var result = result
            result.text = joined(result.segments.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) })
            return result
        }
        let first = normalized(try await attempt(language))
        try Task.checkCancellation()
        guard retry, first.text.isEmpty else { return first }
        do {
            let second = normalized(try await attempt(nil))
            try Task.checkCancellation()
            return second
        } catch {
            try Task.checkCancellation()
            // A failed retry follows the same deletion and warning path as an empty one.
            return first
        }
    }

    func adopt(_ job: Job) throws {
        guard queue[job.id] === job, case .review(let result) = job.state, let file = job.replacement,
              file.modelContext != nil, !file.isDeleted else { return }
        speakers.cancel(file)
        try save(result, for: job, to: file)
    }

    private func save(_ result: TranscriptCandidate, for job: Job, to file: any SavedTranscript) throws {
        let context = modelContainer.mainContext
        let previous = (file.transcript, file.segments, file.speakerNames, file.transcriptionModelNames,
                        file.transcriptionSeconds, file.pausedAt, file.pausedLanguage, file.bookmarksData)
        let imported = file as? ImportedFile
        let previousWatchID = imported?.pendingWatchID
        let watchID = job.watchID ?? previousWatchID
        imported?.pendingWatchID = result.pausedAt == nil ? nil : watchID
        file.transcript = result.text
        file.segments = result.segments
        if job.needsReview { file.noteReviews = [] }
        else { file.speakerNames = [:] }
        file.transcriptionModelNames = result.models.isEmpty ? nil : result.models
        file.transcriptionSeconds = result.seconds
        file.pausedAt = result.pausedAt
        file.pausedLanguage = result.pausedAt == nil ? nil : job.language
        do {
            try context.save()
        } catch {
            if job.replacement == nil {
                context.delete(file)
            } else {
                imported?.pendingWatchID = previousWatchID
                (file.transcript, file.segments, file.speakerNames, file.transcriptionModelNames,
                 file.transcriptionSeconds, file.pausedAt, file.pausedLanguage, file.bookmarksData) = previous
            }
            throw error
        }
        if result.pausedAt == nil {
            if job.needsReview && (!file.speakerNames.isEmpty || result.segments.contains { $0.speaker != nil }) {
                // A second diarization would overwrite the speaker edits we just transferred.
                imported?.discardProcessedAudio()
            } else if imported?.isMeeting == true {
                speakers.analyze(file)
            } else {
                speakers.analyzeIfEnabled(file)
            }
            if let watchID { watcher.export(file, id: watchID) }
        }
        if let folder = job.recordingFolder { MeetingRecorder.discard(folder) }
        remove(job.id)
    }

    /// Parts of a transcript as one text, with spaces between them unless
    /// the language is written without.
    private static func joined(_ parts: [String]) -> String {
        let parts = parts.filter { !$0.isEmpty }
        guard parts.count > 1 else { return parts.first ?? "" }
        let spaceless = CohereAudio.looksSpaceless(parts[0])
        return parts.joined(separator: spaceless ? "" : " ")
    }

    /// Puts a job that carries on a paused transcription on screen as it was
    /// left: transcribing, with the text so far and how far it had got.
    private func beginResuming(_ job: Job, at offset: TimeInterval, of duration: TimeInterval, textBefore: String) {
        job.state = .transcribing
        job.live = Live(
            fraction: duration > 0 ? min(offset / duration, 1) : 0,
            text: textBefore, resumedAt: offset, textBefore: textBefore
        )
        liveText = GrowingReplacement()
    }

    private func setState(_ state: Job.State, of job: Job) {
        job.state = state
        job.modelName = nil
        job.live = nil
        liveText = GrowingReplacement()
    }

    private func report(
        _ update: TranscriptionUpdate,
        elapsed: TimeInterval,
        audioSeconds: TimeInterval,
        doneBefore: Double,
        textBefore: String,
        replacer: VocabularyReplacer,
        for job: Job
    ) {
        guard queue[job.id] === job, job.state == .transcribing else { return }
        var live = job.live ?? Live()
        // A resumed job shows the whole file: what was done before the pause
        // counts, and its text comes first.
        let fraction = doneBefore + update.fraction * (1 - doneBefore)
        // Whisper throttles its drafts before reporting them. A correction
        // can have the same fraction and must supersede any late draft.
        guard fraction > live.fraction || (fraction == live.fraction && elapsed >= live.elapsed) else { return }
        live.fraction = fraction
        live.text = Self.joined([textBefore, liveText.apply(replacer, to: update.text)])
        live.elapsed = max(live.elapsed, elapsed)
        if update.fraction > 0, elapsed > 0 {
            let speed = update.fraction * audioSeconds / elapsed
            live.speed = speed
            live.remaining = (1 - update.fraction) * audioSeconds / speed
        }
        job.live = live
    }
}

/// The furthest progress report of a running transcription, kept where any
/// thread can leave it, so that pausing has the finished segments to save.
private nonisolated final class LatestProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var update = TranscriptionUpdate(fraction: 0, text: "")

    var latest: TranscriptionUpdate {
        lock.withLock { update }
    }

    func record(_ new: TranscriptionUpdate) {
        lock.withLock {
            // A report between two segments has the same fraction and
            // segments; an earlier one never replaces a later one.
            if new.fraction >= update.fraction { update = new }
        }
    }
}

/// Applies vocabulary replacements to a text that keeps growing at its end,
/// without redoing the part already done: an hour of speech is reported
/// thousands of times, each time in full.
///
/// A term that straddles the point where the done part ends is missed. That
/// only affects the live text; the finished transcript is replaced in one go.
private struct GrowingReplacement {
    /// Start of the text as it came in, and the same with replacements made.
    private var source = ""
    private var replaced = ""

    /// The newest text is left out of the done part by this many bytes: the
    /// model is still changing it.
    private static let unsettledBytes = 1_500
    private static let minimumAdvanceBytes = 2_500

    mutating func apply(_ replacer: VocabularyReplacer, to text: String) -> String {
        guard !replacer.isEmpty else { return text }
        // Compared as bytes: the offset below is in bytes too.
        if !text.utf8.starts(with: source.utf8) {
            // An earlier part was decoded again and came out differently.
            source = ""
            replaced = ""
        }
        let utf8 = text.utf8
        let rest = text[utf8.index(utf8.startIndex, offsetBy: source.utf8.count)...]
        let result = replaced + replacer.apply(to: String(rest))

        if rest.utf8.count > Self.unsettledBytes + Self.minimumAdvanceBytes {
            let limit = rest.utf8.index(rest.utf8.endIndex, offsetBy: -Self.unsettledBytes)
            // Cut after whitespace, so no word is split.
            if let space = rest[..<limit].lastIndex(where: \.isWhitespace) {
                let cut = rest.index(after: space)
                source += rest[..<cut]
                replaced += replacer.apply(to: String(rest[..<cut]))
            }
        }
        return result
    }
}

private extension Duration {
    var seconds: TimeInterval {
        TimeInterval(components.seconds) + TimeInterval(components.attoseconds) / 1e18
    }
}
