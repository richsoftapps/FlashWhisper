//
//  GigaAMEngine.swift
//  FlashWhisper
//

import CoreML
import Foundation

/// GigaAM, a Russian model by SaluteDevices that also knows English.
nonisolated struct GigaAMEngine: TranscriptionEngine {
    static let engineID = "gigaam"

    let id = GigaAMEngine.engineID
    let displayName = "GigaAM"

    let models: [SpeechModel] = [
        SpeechModel(
            id: GigaAMEngine.v4ID,
            engineID: GigaAMEngine.engineID,
            name: "GigaAM v4",
            summary: String(localized: "Russian and English"),
            downloadSize: (GigaAMEngine.encoderFiles + GigaAMEngine.decoderFiles).reduce(0) { $0 + $1.size },
            languages: ["ru", "en"],
            staysLoaded: true,
            usesVocabulary: true
        ),
    ]

    private static let v4ID = "\(engineID)/v4"

    // Both pinned to one revision, so that the files always have the sizes below.

    /// The encoder, with 8-bit weights: as accurate as the 16-bit one, at half
    /// the size.
    private static let encoderURL = URL(
        string: "https://huggingface.co/igyo/gigaam-v4-coreml/resolve/ea056ca71469e2b3353e257845c201d28ed05b7b/"
    )!
    private static let encoderFiles: [ModelFileDownloader.File] = [
        .init(path: "Encoder.mlmodelc/analytics/coremldata.bin", size: 243),
        .init(path: "Encoder.mlmodelc/coremldata.bin", size: 425),
        .init(path: "Encoder.mlmodelc/metadata.json", size: 2_952),
        .init(path: "Encoder.mlmodelc/model.mil", size: 5_460_151),
        .init(path: "Encoder.mlmodelc/weights/weight.bin", size: 238_010_624),
    ]

    /// The decoder, as plain numbers for `GigaAMRuntime`.
    private static let decoderURL = URL(
        string: "https://huggingface.co/beshkenadze/gigaam-v4-coreml/resolve/8ded1b3015fec8f844c77d786e7b65c02c5709ce/"
    )!
    private static let decoderFiles: [ModelFileDownloader.File] = [
        .init(path: "gigaam.json", size: 1_240),
        .init(path: "head.bin", size: 7_310_340),
        .init(path: "vocab.json", size: 9_038),
    ]

    func isInstalled(_ model: SpeechModel) async -> Bool {
        SpeechModelStorage.installedFolder(of: model) != nil
    }

    @concurrent
    func download(_ model: SpeechModel, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        guard model.id == Self.v4ID else { throw TranscriptionError.unknownModel(id: model.id) }
        let directory = SpeechModelStorage.directory(for: model)
        let share = Double(Self.encoderFiles.reduce(0) { $0 + $1.size }) / Double(model.downloadSize)
        try await ModelFileDownloader.download(Self.encoderFiles, from: Self.encoderURL, to: directory) {
            onProgress($0 * share)
        }
        try await ModelFileDownloader.download(Self.decoderFiles, from: Self.decoderURL, to: directory) {
            onProgress($0 == 1 ? 1 : share + $0 * (1 - share))
        }
        try Task.checkCancellation()
        try SpeechModelStorage.markInstalled(model, folder: directory)
    }

    func delete(_ model: SpeechModel) async throws {
        try SpeechModelStorage.remove(model)
    }

    @concurrent
    func loadTranscriber(for model: SpeechModel) async throws -> any Transcriber {
        guard model.id == Self.v4ID else { throw TranscriptionError.unknownModel(id: model.id) }
        guard let folder = SpeechModelStorage.installedFolder(of: model) else {
            throw TranscriptionError.modelNotInstalled(name: model.name)
        }
        // Not the Neural Engine: on an M1 it is reported to make this encoder
        // get a quarter more words wrong.
        let runtime = try await GigaAMRuntime(folder: folder, computeUnits: .cpuAndGPU)
        // The first run is slow; get it over with before someone is waiting.
        _ = try runtime.words(in: [Float](repeating: 0, count: Int(AudioSource.modelSampleRate))[...], vocabulary: [])
        return GigaAMTranscriber(model: model, runtime: runtime)
    }
}

private actor GigaAMTranscriber: Transcriber {
    nonisolated let model: SpeechModel
    private var runtime: GigaAMRuntime?

    /// Cutting at 25 seconds keeps the last piece longer than 5.
    private static let pieceSeconds = 25

    init(model: SpeechModel, runtime: sending GigaAMRuntime) {
        self.model = model
        self.runtime = runtime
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
        onProgress(TranscriptionUpdate(fraction: 0, text: ""))

        var segments: [Transcript.Segment] = []
        var text = ""
        let ranges = CohereAudio.chunks(
            of: samples, maximumSeconds: Self.pieceSeconds, searchSeconds: 10, lastSeconds: GigaAMRuntime.windowSeconds
        )
        for range in ranges {
            // Lets a second transcription, such as a dictation while a file is
            // being transcribed, have its turn between two pieces.
            await Task.yield()
            try Task.checkCancellation()
            guard let runtime else { throw TranscriptionError.modelNotInstalled(name: model.name) }
            if !CohereAudio.isSilent(samples[range]) {
                let offset = Double(range.lowerBound) / AudioSource.modelSampleRate
                let end = Double(range.upperBound) / AudioSource.modelSampleRate
                let words = try autoreleasepool {
                    try runtime.words(in: samples[range], vocabulary: options.vocabulary)
                }.map {
                    CohereAudio.TimedWord(text: $0.text, start: min($0.start + offset, end), end: min($0.end + offset, end))
                }
                let sentences = CohereAudio.sentences(from: words, joinWithoutSpaces: false)
                segments += sentences
                text = segments.map(\.text).joined(separator: " ")
            }
            onProgress(TranscriptionUpdate(
                fraction: Double(range.upperBound) / Double(max(samples.count, 1)), text: text, segments: segments
            ))
        }
        return Transcript(text: text, segments: segments, language: options.language)
    }

    func unload() async {
        runtime = nil
    }
}
