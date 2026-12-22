//
//  HaasEngine.swift
//  FlashWhisper
//

import CoreML
import Foundation
import HaasCoreML

/// Third Intelligence's Haas, a Japanese model, running on Core ML through
/// their own HaasCoreML package: see `Packages/HaasCoreML`.
nonisolated struct HaasEngine: TranscriptionEngine {
    static let engineID = "haas"

    let id = HaasEngine.engineID
    let displayName = "Haas"

    let models: [SpeechModel] = [
        SpeechModel(
            id: HaasEngine.japaneseID,
            engineID: HaasEngine.engineID,
            name: "Haas-ja 1.5",
            summary: String(localized: "Japanese only"),
            downloadSize: HaasEngine.files.reduce(0) { $0 + $1.size },
            languages: ["ja"],
            staysLoaded: true,
            usesVocabulary: true
        ),
    ]

    private static let japaneseID = "\(engineID)/ja-1.5"

    /// Pinned to one revision, so that the files always have the sizes below.
    private static let baseURL = URL(
        string: "https://huggingface.co/third-intelligence/Haas-ja-v1.5-CoreML/resolve/d94a9ea278fe0b23d2e4fcc3c4d5e11d547ee061/Haas-ja-v1.5-int8/"
    )!

    /// Every file transcribing needs, as laid out below `baseURL`. The 8-bit
    /// build is as accurate as the 16-bit one, at half the size. Left out is
    /// the network that learns a speaker's voice, which the app does not use.
    private static let files: [ModelFileDownloader.File] = [
        .init(path: "config.json", size: 916),
        .init(path: "decoder.bin", size: 25_019_004),
        .init(path: "encoder.mlpackage/Data/com.apple.CoreML/model.mlmodel", size: 4_522_092),
        .init(path: "encoder.mlpackage/Data/com.apple.CoreML/weights/weight.bin", size: 635_690_510),
        .init(path: "encoder.mlpackage/Manifest.json", size: 617),
        .init(path: "mel_filterbank.f32", size: 131_584),
        .init(path: "mel_window.f32", size: 1_600),
        .init(path: "tokenizer.json", size: 405_686),
        .init(path: "vocab.json", size: 23_661),
    ]

    func isInstalled(_ model: SpeechModel) async -> Bool {
        SpeechModelStorage.installedFolder(of: model) != nil
    }

    @concurrent
    func download(_ model: SpeechModel, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        guard model.id == Self.japaneseID else { throw TranscriptionError.unknownModel(id: model.id) }
        let directory = SpeechModelStorage.directory(for: model)
        try await ModelFileDownloader.download(
            Self.files, from: Self.baseURL, to: directory, onProgress: onProgress
        )
        try Task.checkCancellation()
        // Compiled here, the model stays in its own folder and goes away with
        // it. The package would keep a second copy in the user's caches.
        let package = directory.appending(path: "encoder.mlpackage")
        let compiled = directory.appending(path: "encoder.mlmodelc")
        let temporary = try await MLModel.compileModel(at: package)
        try? FileManager.default.removeItem(at: compiled)
        try FileManager.default.moveItem(at: temporary, to: compiled)
        try FileManager.default.removeItem(at: package)
        try Task.checkCancellation()
        try SpeechModelStorage.markInstalled(model, folder: directory)
    }

    func delete(_ model: SpeechModel) async throws {
        try SpeechModelStorage.remove(model)
    }

    @concurrent
    func loadTranscriber(for model: SpeechModel) async throws -> any Transcriber {
        guard model.id == Self.japaneseID else { throw TranscriptionError.unknownModel(id: model.id) }
        guard let folder = SpeechModelStorage.installedFolder(of: model) else {
            throw TranscriptionError.modelNotInstalled(name: model.name)
        }
        let recognizer = try await HaasTranscriber.load(directory: folder, computeUnits: .cpuAndNeuralEngine)
        // One Core ML function per length of audio, all sharing their weights.
        try await recognizer.prepare()
        return HaasJapaneseTranscriber(model: model, recognizer: recognizer)
    }
}

private actor HaasJapaneseTranscriber: Transcriber {
    nonisolated let model: SpeechModel
    private var recognizer: HaasTranscriber?

    /// The model takes up to 30 seconds at once. Cutting at 25 keeps the last
    /// piece longer than 5 seconds.
    private static let pieceSeconds = 25
    private static let lastPieceSeconds = 30

    init(model: SpeechModel, recognizer: sending HaasTranscriber) {
        self.model = model
        self.recognizer = recognizer
    }

    func transcribe(
        _ audio: AudioSource,
        options: TranscriptionOptions,
        onProgress: @escaping @Sendable (TranscriptionUpdate) -> Void
    ) async throws -> Transcript {
        if let language = options.language, !model.supports(language: language) {
            throw TranscriptionError.unsupportedLanguage(language: language, modelName: model.name)
        }
        let samples = try audio.modelSamples()
        // Words the model cannot spell are no reason not to transcribe.
        let vocabulary = options.vocabulary.isEmpty ? nil : try? Vocabulary(options.vocabulary)
        onProgress(TranscriptionUpdate(fraction: 0, text: ""))

        var text = ""
        var segments: [Transcript.Segment] = []
        let ranges = CohereAudio.chunks(
            of: samples, maximumSeconds: Self.pieceSeconds, searchSeconds: 10, lastSeconds: Self.lastPieceSeconds
        )
        for range in ranges {
            // Lets a second transcription, such as a dictation while a file is
            // being transcribed, have its turn between two pieces.
            await Task.yield()
            try Task.checkCancellation()
            guard let recognizer else { throw TranscriptionError.modelNotInstalled(name: model.name) }
            if !CohereAudio.isSilent(samples[range]) {
                let offset = Double(range.lowerBound) / AudioSource.modelSampleRate
                for sentence in try recognizer.timedSentences(in: Array(samples[range]), vocabulary: vocabulary) {
                    text += sentence.text
                    segments.append(Transcript.Segment(
                        text: sentence.text, start: offset + sentence.start, end: offset + sentence.end
                    ))
                }
            }
            onProgress(TranscriptionUpdate(
                fraction: Double(range.upperBound) / Double(max(samples.count, 1)), text: text, segments: segments
            ))
        }
        return Transcript(text: text, segments: segments, language: "ja")
    }

    func unload() async {
        recognizer = nil
    }
}
