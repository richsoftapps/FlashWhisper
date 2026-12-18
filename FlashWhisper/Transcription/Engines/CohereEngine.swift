//
//  CohereEngine.swift
//  FlashWhisper
//

import FluidAudio
import Foundation

/// Cohere Transcribe running on Core ML through FluidAudio's `CoherePipeline`.
/// The model files come from FluidInference's conversions on Hugging Face.
nonisolated struct CohereEngine: TranscriptionEngine {
    static let engineID = "cohere"

    let id = CohereEngine.engineID
    let displayName = "Cohere"

    let models: [SpeechModel] = [
        SpeechModel(
            id: "\(CohereEngine.engineID)/transcribe-2-nano",
            engineID: CohereEngine.engineID,
            name: "Cohere Transcribe 2 Nano",
            summary: String(localized: "14 languages, smaller and faster"),
            downloadSize: 585_000_000,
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

    private static let languages = Set(CohereAsrConfig.Language.allCases.map(\.rawValue))

    /// Which Cohere checkpoint each model is.
    private static let checkpoints: [SpeechModel.ID: CohereAsrConfig.Model] = [
        "\(engineID)/transcribe-2-nano": .transcribe2Nano,
        "\(engineID)/transcribe-2": .transcribe2,
    ]

    func isInstalled(_ model: SpeechModel) async -> Bool {
        SpeechModelStorage.installedFolder(of: model) != nil
    }

    @concurrent
    func download(_ model: SpeechModel, onProgress: @escaping @Sendable (Double) -> Void) async throws {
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

    /// Below this length language detection is unreliable (Cohere's model card
    /// says to name the language for audio under 4 seconds).
    private static let minimumSecondsForDetection = 4.0

    init(model: SpeechModel, checkpoint: CohereAsrConfig.Model, loaded: CoherePipeline.LoadedModels) {
        self.model = model
        self.checkpoint = checkpoint
        self.loaded = loaded
    }

    func transcribe(_ audio: AudioSource, options: TranscriptionOptions) async throws -> Transcript {
        guard let loaded else { throw TranscriptionError.modelNotInstalled(name: model.name) }
        let samples = try audio.modelSamples()
        let seconds = Double(samples.count) / AudioSource.modelSampleRate
        let language = try resolvedLanguage(options.language, audioSeconds: seconds)

        let result = try await pipeline.transcribeLong(
            audio: samples, models: loaded, language: language, skipSilentWindows: true
        )
        let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        var segments = Self.sentences(from: result.wordTimings ?? [], joinWithoutSpaces: language?.writesWithoutSpaces ?? false)
        if segments.isEmpty, !text.isEmpty {
            segments = [Transcript.Segment(text: text, start: 0, end: seconds)]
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
        return audioSeconds < Self.minimumSecondsForDetection ? system : nil
    }

    /// Groups timed words into one segment per sentence.
    private static func sentences(from words: [WordTiming], joinWithoutSpaces: Bool) -> [Transcript.Segment] {
        let terminators: Set<Character> = [".", "?", "!", "。", "？", "！"]
        var segments: [Transcript.Segment] = []
        var current: [WordTiming] = []

        func flush() {
            guard let first = current.first, let last = current.last else { return }
            let text = current.map(\.word).joined(separator: joinWithoutSpaces ? "" : " ")
            segments.append(Transcript.Segment(text: text, start: first.startTime, end: last.endTime))
            current = []
        }
        for word in words {
            current.append(word)
            if let last = word.word.last, terminators.contains(last) {
                flush()
            }
        }
        flush()
        return segments
    }
}
