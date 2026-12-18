//
//  WhisperKitEngine.swift
//  FlashWhisper
//

import Foundation
import WhisperKit

/// OpenAI Whisper running on Core ML through WhisperKit.
nonisolated struct WhisperKitEngine: TranscriptionEngine {
    static let engineID = "whisperkit"

    let id = WhisperKitEngine.engineID
    let displayName = "WhisperKit"

    let models: [SpeechModel] = [
        SpeechModel(
            id: "\(WhisperKitEngine.engineID)/large-v3-turbo",
            engineID: WhisperKitEngine.engineID,
            name: "Whisper Large V3 Turbo",
            summary: String(localized: "100 languages"),
            downloadSize: 646_000_000,
            languages: []
        ),
    ]

    /// Folder name of each model in the `argmaxinc/whisperkit-coreml` repository.
    private static let variants: [SpeechModel.ID: String] = [
        "\(engineID)/large-v3-turbo": "openai_whisper-large-v3-v20240930_turbo_632MB",
    ]

    func isInstalled(_ model: SpeechModel) async -> Bool {
        SpeechModelStorage.installedFolder(of: model) != nil
    }

    @concurrent
    func download(_ model: SpeechModel, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        guard let variant = Self.variants[model.id] else {
            throw TranscriptionError.unknownModel(id: model.id)
        }
        let directory = SpeechModelStorage.directory(for: model)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let folder = try await WhisperKit.download(variant: variant, downloadBase: directory) { progress in
            onProgress(progress.fractionCompleted)
        }
        try Task.checkCancellation()
        try SpeechModelStorage.markInstalled(model, folder: folder)
    }

    func delete(_ model: SpeechModel) async throws {
        try SpeechModelStorage.remove(model)
    }

    @concurrent
    func loadTranscriber(for model: SpeechModel) async throws -> any Transcriber {
        guard let folder = SpeechModelStorage.installedFolder(of: model) else {
            throw TranscriptionError.modelNotInstalled(name: model.name)
        }
        let directory = SpeechModelStorage.directory(for: model)
        // The tokenizer is a small separate download on first load. Keep it
        // next to the model instead of WhisperKit's default in ~/Documents.
        let config = WhisperKitConfig(
            downloadBase: directory,
            modelFolder: folder.path(percentEncoded: false),
            tokenizerFolder: directory.appending(path: "tokenizer", directoryHint: .isDirectory),
            verbose: false,
            logLevel: .error,
            prewarm: true,
            load: true,
            download: false
        )
        return WhisperKitTranscriber(model: model, kit: try await WhisperKit(config))
    }
}

private actor WhisperKitTranscriber: Transcriber {
    nonisolated let model: SpeechModel
    private var kit: WhisperKit?

    init(model: SpeechModel, kit: WhisperKit) {
        self.model = model
        self.kit = kit
    }

    func transcribe(_ audio: AudioSource, options: TranscriptionOptions) async throws -> Transcript {
        guard let kit else { throw TranscriptionError.modelNotInstalled(name: model.name) }
        let samples = try audio.modelSamples()

        var decoding = DecodingOptions()
        decoding.language = options.language
        decoding.detectLanguage = options.language == nil
        decoding.skipSpecialTokens = true
        // Guards against repeated or made-up text on silence (Whisper defaults).
        decoding.compressionRatioThreshold = 2.4
        decoding.noSpeechThreshold = 0.6
        if !options.vocabulary.isEmpty, let tokenizer = kit.tokenizer {
            // Whisper has no word list; a prompt of the words nudges spelling.
            decoding.promptTokens = tokenizer
                .encode(text: " " + options.vocabulary.joined(separator: ", "))
                .filter { $0 < tokenizer.specialTokens.specialTokenBegin }
        }

        let results = try await kit.transcribe(audioArray: samples, decodeOptions: decoding)
        let segments = results.flatMap(\.segments).map { segment in
            Transcript.Segment(
                text: segment.text.trimmingCharacters(in: .whitespacesAndNewlines),
                start: TimeInterval(segment.start),
                end: TimeInterval(segment.end)
            )
        }
        return Transcript(
            text: results.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines),
            segments: segments,
            language: results.first?.language ?? options.language
        )
    }

    func unload() async {
        await kit?.unloadModels()
        kit = nil
    }
}
