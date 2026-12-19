//
//  SpeakerDiarizer.swift
//  FlashWhisper
//

import FluidAudio
import Foundation

/// Who is speaking when, for one piece of audio.
nonisolated struct SpeakerTimeline: Sendable {
    /// Seconds per frame.
    static let frameSeconds = 0.01

    /// Chance that each speaker is talking in each frame, as
    /// `frameCount * speakerCount` values, frame by frame.
    let probabilities: [Float]
    let frameCount: Int
    let speakerCount: Int

    /// The speaker who talks for most of the given span, or `nil` if nobody
    /// is heard in it.
    func speaker(from start: TimeInterval, to end: TimeInterval) -> Int? {
        let first = max(0, Int((start / Self.frameSeconds).rounded(.down)))
        let last = min(frameCount, Int((end / Self.frameSeconds).rounded(.up)))
        guard first < last else { return nil }
        var active = [Int](repeating: 0, count: speakerCount)
        for frame in first..<last {
            for speaker in 0..<speakerCount where probabilities[frame * speakerCount + speaker] > 0.5 {
                active[speaker] += 1
            }
        }
        guard let most = active.max(), most > 0 else { return nil }
        return active.firstIndex(of: most)
    }

    /// Gives each segment the speaker heard for most of it. Speakers are
    /// numbered from 0 in the order they first speak. A segment in which
    /// nobody is heard keeps the speaker before it, since a transcript
    /// segment is by definition someone talking.
    func assigningSpeakers(to segments: [Transcript.Segment]) -> [Transcript.Segment] {
        var numbers: [Int: Int] = [:]
        var previous: Int?
        var result = segments
        for index in result.indices {
            let heard = speaker(from: result[index].start, to: result[index].end).map { raw in
                numbers[raw] ?? {
                    numbers[raw] = numbers.count
                    return numbers.count - 1
                }()
            }
            result[index].speaker = heard ?? previous
            previous = result[index].speaker
        }
        // Segments before the first voice belong to whoever speaks first.
        if let first = result.first(where: { $0.speaker != nil })?.speaker {
            for index in result.indices where result[index].speaker == nil {
                result[index].speaker = first
            }
        }
        return result
    }
}

/// Tells speakers apart with NVIDIA's Nemotron 3 diarization model, run
/// on-device through FluidAudio. Up to eight speakers.
///
/// The model (about 190 MB) is downloaded on first use and kept in memory
/// afterwards.
actor SpeakerDiarizer {
    static let shared = SpeakerDiarizer()

    /// The preset for recorded audio on a Mac: the most accurate one, and the
    /// fastest for whole files. Its 30 s latency does not matter here.
    private static let config = Nemotron3Config.offline

    private var diarizer: Nemotron3Diarizer?
    /// The load in progress, shared by callers that overlap.
    private var loading: Task<Void, Error>?

    /// Where the model is kept: next to the speech models.
    private static var modelDirectory: URL {
        URL.applicationSupportDirectory
            .appending(path: Bundle.main.bundleIdentifier ?? "FlashWhisper", directoryHint: .isDirectory)
            .appending(path: "Models", directoryHint: .isDirectory)
            .appending(path: "speakers", directoryHint: .isDirectory)
    }

    /// Downloads the model if needed and loads it. Does nothing once loaded.
    /// - Parameter onDownload: Called on any thread with a fraction from 0 to
    ///   1, only if something has to be downloaded.
    func prepare(onDownload: @escaping @Sendable (Double) -> Void) async throws {
        guard diarizer == nil else { return }
        if let loading {
            return try await loading.value
        }
        let task = Task {
            try FileManager.default.createDirectory(at: Self.modelDirectory, withIntermediateDirectories: true)
            let models = try await Nemotron3Models.loadFromHuggingFace(
                config: Self.config, cacheDirectory: Self.modelDirectory
            ) { progress in
                onDownload(progress.fractionCompleted)
            }
            self.diarizer = Nemotron3Diarizer(config: Self.config, models: models)
        }
        loading = task
        defer { loading = nil }
        try await task.value
    }

    /// Loads the model ahead of the first analysis, so that it starts at once.
    /// Does so only if the model is already on disk, or new imports are
    /// analyzed without being asked: nothing is downloaded for someone who
    /// has never used speakers. A failure is left for `prepare` to report.
    func preload() async {
        guard diarizer == nil else { return }
        let isDownloaded = (try? FileManager.default.contentsOfDirectory(atPath: Self.modelDirectory.path))?
            .contains { !$0.hasPrefix(".") } ?? false
        guard isDownloaded || UserDefaults.standard.bool(forKey: SettingsKey.identifySpeakersOnImport) else { return }
        try? await prepare { _ in }
    }

    /// Works out who speaks when in 16 kHz mono `samples`. Call `prepare` first.
    /// - Parameter onProgress: Called on any thread with a fraction from 0 to 1.
    func timeline(
        of samples: [Float], onProgress: @escaping @Sendable (Double) -> Void
    ) throws -> SpeakerTimeline {
        guard let diarizer else { throw CocoaError(.featureUnsupported) }
        let speakerCount = Self.config.numSpeakers
        var probabilities: [Float] = []
        probabilities.reserveCapacity(samples.count / 160 * speakerCount)
        var frameCount = 0

        // Fed in pieces, which gives the same result as the whole buffer at
        // once, to report progress and to stop when cancelled.
        diarizer.reset()
        let step = Int(AudioSource.modelSampleRate) * 30
        var position = 0
        while position < samples.count {
            try Task.checkCancellation()
            let end = min(position + step, samples.count)
            diarizer.appendAudio(Array(samples[position..<end]))
            for chunk in try diarizer.processBufferedAudio() {
                probabilities += chunk.probabilities
                frameCount += chunk.frameCount
            }
            position = end
            onProgress(Double(position) / Double(samples.count))
        }
        for chunk in try diarizer.finishStream() {
            probabilities += chunk.probabilities
            frameCount += chunk.frameCount
        }
        return SpeakerTimeline(probabilities: probabilities, frameCount: frameCount, speakerCount: speakerCount)
    }
}
