//
//  CohereEngine.swift
//  FlashWhisper
//

import CohereNanoKit
import FluidAudio
import Foundation

/// Cohere Transcribe running on Core ML.
///
/// The larger model is FluidInference's conversion from Hugging Face, with a
/// faster decoder of Rich Soft's own beside it: see `CohereLargeModel`. Where
/// that decoder is missing it runs through FluidAudio's `CoherePipeline`. The
/// Nano model runs through CohereNanoKit: see `CohereNanoModel`.
nonisolated struct CohereEngine: TranscriptionEngine {
    static let engineID = "cohere"

    let id = CohereEngine.engineID
    let displayName = "Cohere"

    let models: [SpeechModel] = [
        SpeechModel(
            id: CohereEngine.nanoID,
            engineID: CohereEngine.engineID,
            name: "Cohere Transcribe 2 Nano",
            summary: String(localized: "14 languages, smaller and faster"),
            downloadSize: CohereNanoModel.downloadSize,
            languages: CohereEngine.languages,
            staysLoaded: true
        ),
        SpeechModel(
            id: "\(CohereEngine.engineID)/transcribe-2",
            engineID: CohereEngine.engineID,
            name: "Cohere Transcribe 2",
            summary: String(localized: "14 languages, larger model"),
            downloadSize: 4_340_000_000 + CohereLargeModel.downloadSize,
            languages: CohereEngine.languages
        ),
    ]

    private static let nanoID = "\(engineID)/transcribe-2-nano"

    private static let languages = Set(CohereAsrConfig.Language.allCases.map(\.rawValue))

    /// Which Cohere checkpoint each model run by FluidAudio is.
    private static let checkpoints: [SpeechModel.ID: CohereAsrConfig.Model] = [
        "\(engineID)/transcribe-2": .transcribe2,
    ]

    func isInstalled(_ model: SpeechModel) async -> Bool {
        guard let folder = SpeechModelStorage.installedFolder(of: model) else { return false }
        return model.id != Self.nanoID || CohereNanoModel.isComplete(folder)
    }

    @concurrent
    func download(_ model: SpeechModel, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        if model.id == Self.nanoID {
            // Also clears the files an older version of the app downloaded.
            try SpeechModelStorage.remove(model)
            let directory = SpeechModelStorage.directory(for: model)
            try await ModelFileDownloader.download(
                CohereNanoModel.files, from: CohereNanoModel.baseURL, to: directory, onProgress: onProgress
            )
            try Task.checkCancellation()
            try SpeechModelStorage.markInstalled(model, folder: directory)
            return
        }
        guard let checkpoint = Self.checkpoints[model.id] else {
            throw TranscriptionError.unknownModel(id: model.id)
        }
        let directory = SpeechModelStorage.directory(for: model)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // FluidInference's files first, then the faster decoder.
        let decoderShare = Double(CohereLargeModel.downloadSize) / Double(model.downloadSize)
        try await ModelHub.download(checkpoint.repo, to: directory) { progress in
            onProgress(progress.fractionCompleted * (1 - decoderShare))
        }
        try Task.checkCancellation()
        do {
            try await ModelFileDownloader.download(
                CohereLargeModel.files, from: CohereLargeModel.baseURL,
                to: CohereLargeModel.decoderFolder(for: model)
            ) { onProgress(1 - decoderShare + $0 * decoderShare) }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // The model works without it, only slower: not worth failing a
            // download of several gigabytes over.
            try? FileManager.default.removeItem(at: CohereLargeModel.decoderFolder(for: model))
        }
        try Task.checkCancellation()
        try SpeechModelStorage.markInstalled(
            model, folder: directory.appending(path: checkpoint.repo.folderName, directoryHint: .isDirectory)
        )
    }

    func delete(_ model: SpeechModel) async throws {
        try SpeechModelStorage.remove(model)
    }

    @concurrent
    func loadTranscriber(for model: SpeechModel) async throws -> any Transcriber {
        if model.id == Self.nanoID {
            guard let folder = SpeechModelStorage.installedFolder(of: model), CohereNanoModel.isComplete(folder) else {
                throw TranscriptionError.modelNotInstalled(name: model.name)
            }
            return try await CohereNanoModel.loadTranscriber(for: model, in: folder)
        }
        guard let checkpoint = Self.checkpoints[model.id] else {
            throw TranscriptionError.unknownModel(id: model.id)
        }
        guard let folder = SpeechModelStorage.installedFolder(of: model) else {
            throw TranscriptionError.modelNotInstalled(name: model.name)
        }
        let decoder = CohereLargeModel.decoderFolder(for: model)
        if CohereLargeModel.isComplete(folder, decoder: decoder) {
            return try await CohereLargeModel.loadTranscriber(for: model, in: folder, decoder: decoder)
        }
        let loaded = try await CoherePipeline.loadModels(
            encoderDir: folder, decoderDir: folder, vocabDir: folder, model: checkpoint
        )
        return CohereTranscriber(model: model, checkpoint: checkpoint, loaded: loaded)
    }
}

private actor CohereTranscriber: Transcriber {
    nonisolated let model: SpeechModel
    private let checkpoint: CohereAsrConfig.Model
    private let pipeline = CoherePipeline()
    private var loaded: CoherePipeline.LoadedModels?

    /// Chunks of long audio in the model at once. The Neural Engine runs one
    /// prediction at a time, but with two chunks one is in the encoder while
    /// the other decodes on the CPU side between its steps: a third faster
    /// on an M4 Pro (27x to 36x real time), and no faster with more.
    private static let concurrentChunks = 2

    init(model: SpeechModel, checkpoint: CohereAsrConfig.Model, loaded: CoherePipeline.LoadedModels) {
        self.model = model
        self.checkpoint = checkpoint
        self.loaded = loaded
    }

    func transcribe(
        _ audio: AudioSource,
        options: TranscriptionOptions,
        onProgress: @escaping @Sendable (TranscriptionUpdate) -> Void
    ) async throws -> Transcript {
        guard let loaded else { throw TranscriptionError.modelNotInstalled(name: model.name) }
        let samples = try audio.modelSamples()
        let seconds = Double(samples.count) / AudioSource.modelSampleRate
        let language = try resolvedLanguage(options.language, audioSeconds: seconds)
        let mode: CohereAsrConfig.TranscriptMode = (options.cleanSpeech.map { $0 ? CohereTranscriptMode.clean : .verbatim } ?? model.cohereTranscriptMode) == .clean ? .clean : .verbatim
        onProgress(TranscriptionUpdate(fraction: 0, text: ""))

        // The model takes one window at a time and reports nothing while it
        // works on it, so long audio is cut at pauses and reported per chunk.
        let ranges = CohereAudio.chunks(of: samples, maximumSeconds: 30, searchSeconds: 10)
        var text = ""
        var segments: [Transcript.Segment] = []
        // Chunks finish out of order; they are added to the transcript in
        // order, each as soon as every one before it is there.
        var finished: [Int: CoherePipeline.TranscriptionResult?] = [:]
        var reported = 0

        func add(_ result: CoherePipeline.TranscriptionResult?, for range: Range<Int>) {
            if let result {
                let chunkText = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                let spaceless = language?.writesWithoutSpaces ?? CohereAudio.looksSpaceless(chunkText)
                let offset = Double(range.lowerBound) / AudioSource.modelSampleRate
                let sentences = CohereAudio.sentences(
                    from: (result.wordTimings ?? []).map {
                        CohereAudio.TimedWord(text: $0.word, start: $0.startTime + offset, end: $0.endTime + offset)
                    },
                    joinWithoutSpaces: spaceless
                )
                if !chunkText.isEmpty {
                    text += (text.isEmpty || spaceless ? "" : " ") + chunkText
                    segments += sentences.isEmpty
                        ? [Transcript.Segment(
                            text: chunkText, start: offset,
                            end: Double(range.upperBound) / AudioSource.modelSampleRate
                        )]
                        : sentences
                }
            }
            onProgress(TranscriptionUpdate(
                fraction: Double(range.upperBound) / Double(max(samples.count, 1)), text: text, segments: segments
            ))
        }

        let pipeline = pipeline
        try await withThrowingTaskGroup(of: (Int, CoherePipeline.TranscriptionResult?).self) { group in
            var next = 0
            func start() {
                guard next < ranges.count else { return }
                let index = next
                next += 1
                let chunk = Array(samples[ranges[index]])
                group.addTask {
                    try Task.checkCancellation()
                    guard !CohereAudio.isSilent(chunk[...]) else { return (index, nil) }
                    let result = try await pipeline.transcribe(
                        audio: chunk, models: loaded, language: language, transcriptMode: mode
                    )
                    return (index, result)
                }
            }
            for _ in 0..<Self.concurrentChunks { start() }
            while let (index, result) = try await group.next() {
                finished[index] = .some(result)
                while let ready = finished.removeValue(forKey: reported) {
                    add(ready, for: ranges[reported])
                    reported += 1
                }
                start()
            }
        }
        return Transcript(text: text, segments: segments, language: language?.rawValue)
    }

    func unload() async {
        loaded = nil
    }

    /// The language to put in the prompt, or `nil` to let the model detect it.
    private func resolvedLanguage(_ requested: String?, audioSeconds: Double) throws -> CohereAsrConfig.Language? {
        if let requested {
            guard let language = CohereAsrConfig.Language(rawValue: requested) else {
                throw TranscriptionError.unsupportedLanguage(language: requested, modelName: model.name)
            }
            return language
        }
        // No language given: fall back to the Mac's language where the model
        // cannot detect one, or the audio is too short to detect it reliably.
        let system = Locale.current.language.languageCode.flatMap { CohereAsrConfig.Language(rawValue: $0.identifier) }
        if !checkpoint.detectsLanguage {
            guard let system else { throw TranscriptionError.languageRequired(modelName: model.name) }
            return system
        }
        return audioSeconds < CohereAudio.minimumSecondsForDetection ? system : nil
    }
}

/// What the Cohere models and Parakeet share: cutting long audio into windows and turning
/// timed words into segments.
nonisolated enum CohereAudio {
    /// Below this length language detection is unreliable (Cohere's model card
    /// says to name the language for audio under 4 seconds).
    static let minimumSecondsForDetection = 4.0

    /// A word with its position in the whole audio, in seconds.
    struct TimedWord {
        let text: String
        let start: TimeInterval
        let end: TimeInterval
    }

    /// Splits audio longer than one model window into chunks of at most
    /// `maximumSeconds`, each ending in the middle of the longest pause in its
    /// last `searchSeconds`, so that cuts fall between sentences where
    /// possible and never inside a word.
    /// - Parameter lastSeconds: How long the last chunk may be. Must be at
    ///   least `maximumSeconds`. Defaults to one window of the Cohere models.
    static func chunks(
        of samples: [Float], maximumSeconds: Int, searchSeconds: Int,
        lastSeconds: Int = Int(CohereAsrConfig.maxAudioSeconds)
    ) -> [Range<Int>] {
        let rate = Int(AudioSource.modelSampleRate)
        let window = lastSeconds * rate
        let maximum = maximumSeconds * rate
        let search = searchSeconds * rate
        let frame = rate / 20

        var ranges: [Range<Int>] = []
        var start = 0
        // Whatever is left once it fits a window is one last chunk, which
        // keeps that chunk longer than 5 seconds.
        while samples.count - start > window {
            let searchStart = start + maximum - search
            let energies = stride(from: searchStart, to: start + maximum, by: frame).map { position in
                samples[position..<position + frame].reduce(Float(0)) { $0 + $1 * $1 }
            }
            // A frame is a pause if it is about as quiet as the quietest one.
            let threshold = max((energies.min() ?? 0) * 4, Float(frame) * 1e-6)
            var best = (start: energies.count - 1, length: 0)
            var run = (start: 0, length: 0)
            for (index, energy) in energies.enumerated() {
                if energy <= threshold {
                    run = run.length == 0 ? (index, 1) : (run.start, run.length + 1)
                    if run.length >= best.length { best = run }
                } else {
                    run.length = 0
                }
            }
            let cut = searchStart + (best.start * 2 + max(best.length, 1)) * frame / 2
            ranges.append(start..<cut)
            start = cut
        }
        ranges.append(start..<samples.count)
        return ranges
    }

    /// Whether a chunk never rises above -60 dBFS.
    static func isSilent(_ samples: ArraySlice<Float>) -> Bool {
        !samples.contains { abs($0) > 0.001 }
    }

    /// Whether text is mostly Chinese characters or kana, which are written
    /// without spaces between words.
    static func looksSpaceless(_ text: String) -> Bool {
        let letters = text.unicodeScalars.filter(\.properties.isAlphabetic)
        let spaceless = letters.filter {
            (0x3040...0x30FF).contains($0.value) || (0x3400...0x9FFF).contains($0.value)
        }
        return !letters.isEmpty && spaceless.count * 2 > letters.count
    }

    /// Groups timed words into one segment per sentence.
    static func sentences(from words: [TimedWord], joinWithoutSpaces: Bool) -> [Transcript.Segment] {
        let terminators: Set<Character> = [".", "?", "!", "。", "？", "！"]
        var segments: [Transcript.Segment] = []
        var current: [TimedWord] = []

        func flush() {
            guard let first = current.first, let last = current.last else { return }
            let text = current.map(\.text).joined(separator: joinWithoutSpaces ? "" : " ")
            segments.append(Transcript.Segment(text: text, start: first.start, end: last.end))
            current = []
        }
        for word in words {
            current.append(word)
            if let last = word.text.last, terminators.contains(last) {
                flush()
            }
        }
        flush()
        return segments
    }
}
