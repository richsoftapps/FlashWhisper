//
//  FileImportController.swift
//  FlashWhisper
//

import Foundation
import Observation
import SwiftData
import UniformTypeIdentifiers

/// Transcribes imported audio and video files, one at a time, and saves each
/// transcript as an `ImportedFile`.
@Observable
final class FileImportController {
    struct Job: Identifiable {
        enum State: Equatable {
            case waiting
            /// Pulling the audio track out of a video.
            case extractingAudio
            case readingAudio
            case transcribing
            case failed(String)
        }

        let id = UUID()
        let url: URL
        var state: State = .waiting
        /// What the model has produced so far, while `state` is `transcribing`.
        /// `nil` until the model is loaded and has started on the audio.
        var live: Live?
        /// Whether `url` needs `stopAccessingSecurityScopedResource` when the job ends.
        fileprivate var isSecurityScoped = false

        var name: String { url.lastPathComponent }
        var title: String { url.deletingPathExtension().lastPathComponent }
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
    }

    /// What the file picker and drag and drop accept.
    static let contentTypes: [UTType] = [.audio, .movie]

    /// Files still being worked on, and files that failed, oldest first.
    private(set) var jobs: [Job] = []

    @ObservationIgnored private let speechModels: SpeechModelManager
    @ObservationIgnored private let speakers: SpeakerAnalysisController
    @ObservationIgnored private let modelContainer: ModelContainer
    @ObservationIgnored private var worker: Task<Void, Never>?
    /// The model call of the running job, kept so that removing the job stops it.
    @ObservationIgnored private var transcription: (jobID: Job.ID, task: Task<Transcript, Error>)?

    init(speechModels: SpeechModelManager, speakers: SpeakerAnalysisController, modelContainer: ModelContainer) {
        self.speechModels = speechModels
        self.speakers = speakers
        self.modelContainer = modelContainer
    }

    /// Queues files for transcription.
    func enqueue(_ urls: [URL]) {
        for url in urls {
            var job = Job(url: url)
            job.isSecurityScoped = url.startAccessingSecurityScopedResource()
            let type = UTType(filenameExtension: url.pathExtension)
            if type.map({ type in Self.contentTypes.contains { type.conforms(to: $0) } }) != true {
                job.state = .failed(String(localized: "This is not an audio or video file."))
            }
            jobs.append(job)
        }
        startWorkerIfNeeded()
    }

    /// Cancels a waiting or running job, or dismisses a failed one.
    func remove(_ id: Job.ID) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        let job = jobs.remove(at: index)
        if transcription?.jobID == id {
            transcription?.task.cancel()
        }
        if job.isSecurityScoped {
            job.url.stopAccessingSecurityScopedResource()
        }
    }

    func retry(_ id: Job.ID) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), case .failed = jobs[index].state else { return }
        jobs[index].state = .waiting
        startWorkerIfNeeded()
    }

    // MARK: Worker

    private func startWorkerIfNeeded() {
        guard worker == nil else { return }
        worker = Task {
            while let job = jobs.first(where: { $0.state == .waiting }) {
                await run(job)
            }
            worker = nil
        }
    }

    private func run(_ job: Job) async {
        var storedName = ""
        do {
            // Keep the audio first, then transcribe the kept file, so the
            // transcript always matches what is stored.
            setState(VideoAudioExtractor.isVideo(job.url) ? .extractingAudio : .readingAudio, of: job.id)
            storedName = try await ImportedAudioStore.store(job.url)
            // A job removed while it was running is dropped at the next step.
            guard isQueued(job.id), let audioURL = ImportedAudioStore.url(forFileNamed: storedName) else {
                ImportedAudioStore.delete(fileNamed: storedName)
                return
            }

            setState(.readingAudio, of: job.id)
            let samples = try await AudioFileDecoder.samples(from: audioURL)
            guard isQueued(job.id) else {
                ImportedAudioStore.delete(fileNamed: storedName)
                return
            }

            setState(.transcribing, of: job.id)
            let context = modelContainer.mainContext
            let vocabulary = context.vocabulary()
            let audioSeconds = Double(samples.count) / AudioSource.modelSampleRate
            let clock = ContinuousClock()
            // Set by the first progress report, so loading the model does not
            // count towards the speed.
            var started: ContinuousClock.Instant?
            let task = Task { [weak self, speechModels] in
                try await speechModels.transcribe(
                    .samples(samples, sampleRate: AudioSource.modelSampleRate),
                    options: TranscriptionOptions(vocabulary: vocabulary.hints)
                ) { [weak self] update in
                    let now = clock.now
                    Task { @MainActor [weak self] in
                        let start = started ?? now
                        started = start
                        self?.report(
                            update, elapsed: (now - start).seconds, audioSeconds: audioSeconds,
                            replacer: vocabulary.replacer, for: job.id
                        )
                    }
                }
            }
            transcription = (job.id, task)
            defer { transcription = nil }
            let transcript = try await task.value
            let transcriptionSeconds = started.map { (clock.now - $0).seconds } ?? 0
            guard isQueued(job.id) else {
                ImportedAudioStore.delete(fileNamed: storedName)
                return
            }

            let file = ImportedFile(
                importID: job.id,
                title: job.title,
                duration: audioSeconds,
                transcript: vocabulary.replacer.apply(to: transcript.text)
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                audioFileName: storedName,
                transcriptionSeconds: transcriptionSeconds,
                segments: transcript.segments.compactMap { segment in
                    let text = vocabulary.replacer.apply(to: segment.text)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    return text.isEmpty ? nil : Transcript.Segment(text: text, start: segment.start, end: segment.end)
                }
            )
            context.insert(file)
            try context.save()
            // Carries on after the import is done; the detail screen shows it.
            if SpeakerAnalysisController.analyzesNewImports, !file.segments.isEmpty {
                speakers.analyze(file)
            }
            remove(job.id)
        } catch {
            ImportedAudioStore.delete(fileNamed: storedName)
            // Nothing to show for a job the user removed, which is also what
            // cancels its model call.
            setState(.failed(error.localizedDescription), of: job.id)
        }
    }

    private func isQueued(_ id: Job.ID) -> Bool {
        jobs.contains { $0.id == id }
    }

    private func setState(_ state: Job.State, of id: Job.ID) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[index].state = state
        jobs[index].live = nil
    }

    private func report(
        _ update: TranscriptionUpdate,
        elapsed: TimeInterval,
        audioSeconds: TimeInterval,
        replacer: VocabularyReplacer,
        for id: Job.ID
    ) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), jobs[index].state == .transcribing else { return }
        var live = jobs[index].live ?? Live()
        // Reports hop to the main actor one by one and can arrive out of order.
        guard update.fraction >= live.fraction else { return }
        live.fraction = update.fraction
        live.text = replacer.apply(to: update.text)
        live.elapsed = max(live.elapsed, elapsed)
        if update.fraction > 0, elapsed > 0 {
            let speed = update.fraction * audioSeconds / elapsed
            live.speed = speed
            live.remaining = (1 - update.fraction) * audioSeconds / speed
        }
        jobs[index].live = live
    }
}

private extension Duration {
    var seconds: TimeInterval {
        TimeInterval(components.seconds) + TimeInterval(components.attoseconds) / 1e18
    }
}
