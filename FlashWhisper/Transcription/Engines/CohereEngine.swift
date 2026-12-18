//
//  CohereEngine.swift
//  FlashWhisper
//

import FluidAudio
import Foundation

/// Cohere Transcribe running on Core ML.
///
/// The larger model runs through FluidAudio's `CoherePipeline`, with
/// FluidInference's conversion from Hugging Face. The Nano model runs through
/// CohereNanoKit instead, which is several times faster: see `CohereNanoModel`.
nonisolated struct CohereEngine: TranscriptionEngine {
    static let engineID = "cohere"

    let id = CohereEngine.engineID
    let displayName = "Cohere"

    let models: [SpeechModel] = [
        SpeechModel(
            id: CohereEngine.nanoID,
            engineID: CohereEngine.engineID,
            name: "Cohere Transcribe 2.0 Nano",
            summary: String(localized: "14 languages, smaller and faster"),
            downloadSize: CohereNanoModel.downloadSize,
            languages: CohereEngine.languages
        ),
        SpeechModel(
            id: "\(CohereEngine.engineID)/transcribe-2",
            engineID: CohereEngine.engineID,
            name: "Cohere Transcribe 2.0",
            summary: String(localized: "14 languages, larger model"),
            downloadSize: 4_340_000_000,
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
        try await ModelHub.download(checkpoint.repo, to: directory) { progress in
            onProgress(progress.fractionCompleted)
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
        onProgress(TranscriptionUpdate(fraction: 0, text: ""))

        // The model takes one window at a time and reports nothing while it
        // works on it, so long audio is cut at pauses and reported per chunk.
        var text = ""
        var segments: [Transcript.Segment] = []
        for range in CohereAudio.chunks(of: samples, maximumSeconds: 30, searchSeconds: 10) {
            try Task.checkCancellation()
            let chunk = samples[range]
            if !CohereAudio.isSilent(chunk) {
                let result = try await pipeline.transcribe(audio: Array(chunk), models: loaded, language: language)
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
            onProgress(TranscriptionUpdate(fraction: Double(range.upperBound) / Double(max(samples.count, 1)), text: text))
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

/// What both Cohere models share: cutting long audio into windows and turning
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
    static func chunks(of samples: [Float], maximumSeconds: Int, searchSeconds: Int) -> [Range<Int>] {
        let rate = Int(AudioSource.modelSampleRate)
        let window = Int(CohereAsrConfig.maxAudioSeconds) * rate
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
