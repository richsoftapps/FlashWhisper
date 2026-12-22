//
//  ParakeetEngine.swift
//  FlashWhisper
//

import FluidAudio
import Foundation

/// NVIDIA Parakeet running on Core ML through FluidAudio.
///
/// Parakeet Ultra is Moondream's further training of Parakeet TDT 0.6B v3, in
/// FluidInference's conversion. It is licensed under CC BY 4.0, which asks for
/// the credit shown in Settings under Model Licenses.
nonisolated struct ParakeetEngine: TranscriptionEngine {
    static let engineID = "parakeet"

    let id = ParakeetEngine.engineID
    let displayName = "Parakeet"

    let models: [SpeechModel] = [
        SpeechModel(
            id: ParakeetEngine.ultraID,
            engineID: ParakeetEngine.engineID,
            name: "Parakeet Ultra",
            summary: String(localized: "25 European languages, fastest"),
            downloadSize: ParakeetEngine.files.reduce(0) { $0 + $1.size },
            languages: ParakeetEngine.languages,
            staysLoaded: true
        ),
    ]

    private static let ultraID = "\(engineID)/ultra"

    /// The languages the model was trained on. FluidAudio's `Language` also
    /// has a few it was not.
    private static let languages: Set<String> = [
        "bg", "cs", "da", "de", "el", "en", "es", "et", "fi", "fr", "hr", "hu", "it",
        "lt", "lv", "mt", "nl", "pl", "pt", "ro", "ru", "sk", "sl", "sv", "uk",
    ]

    /// Pinned to one revision, so that the files always have the sizes below.
    private static let baseURL = URL(
        string: "https://huggingface.co/FluidInference/parakeet-ultra-coreml/resolve/95eaa59a39d4394f047a4dc5cce480388a60d1b6/"
    )!

    /// Every file the model needs, as laid out below `baseURL`.
    private static let files: [ModelFileDownloader.File] = [
        .init(path: "Decoder.mlmodelc/analytics/coremldata.bin", size: 243),
        .init(path: "Decoder.mlmodelc/coremldata.bin", size: 560),
        .init(path: "Decoder.mlmodelc/model.mil", size: 13_110),
        .init(path: "Decoder.mlmodelc/weights/weight.bin", size: 23_604_992),
        .init(path: "Encoder.mlmodelc/analytics/coremldata.bin", size: 243),
        .init(path: "Encoder.mlmodelc/coremldata.bin", size: 514),
        .init(path: "Encoder.mlmodelc/model.mil", size: 1_002_653),
        .init(path: "Encoder.mlmodelc/weights/weight.bin", size: 594_211_328),
        .init(path: "JointDecisionv3.mlmodelc/analytics/coremldata.bin", size: 243),
        .init(path: "JointDecisionv3.mlmodelc/coremldata.bin", size: 592),
        .init(path: "JointDecisionv3.mlmodelc/model.mil", size: 11_777),
        .init(path: "JointDecisionv3.mlmodelc/weights/weight.bin", size: 12_642_764),
        .init(path: "Preprocessor.mlmodelc/analytics/coremldata.bin", size: 243),
        .init(path: "Preprocessor.mlmodelc/coremldata.bin", size: 486),
        .init(path: "Preprocessor.mlmodelc/metadata.json", size: 2_841),
        .init(path: "Preprocessor.mlmodelc/model.mil", size: 28_181),
        .init(path: "Preprocessor.mlmodelc/weights/weight.bin", size: 491_072),
        .init(path: "parakeet_vocab.json", size: 151_122),
    ]

    func isInstalled(_ model: SpeechModel) async -> Bool {
        SpeechModelStorage.installedFolder(of: model) != nil
    }

    @concurrent
    func download(_ model: SpeechModel, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        guard model.id == Self.ultraID else { throw TranscriptionError.unknownModel(id: model.id) }
        let directory = SpeechModelStorage.directory(for: model)
        try await ModelFileDownloader.download(Self.files, from: Self.baseURL, to: directory, onProgress: onProgress)
        try Task.checkCancellation()
        try SpeechModelStorage.markInstalled(model, folder: directory)
    }

    func delete(_ model: SpeechModel) async throws {
        try SpeechModelStorage.remove(model)
    }

    @concurrent
    func loadTranscriber(for model: SpeechModel) async throws -> any Transcriber {
        guard model.id == Self.ultraID else { throw TranscriptionError.unknownModel(id: model.id) }
        guard let folder = SpeechModelStorage.installedFolder(of: model) else {
            throw TranscriptionError.modelNotInstalled(name: model.name)
        }
        // Earlier versions also downloaded a second model here, which is no longer used.
        try? FileManager.default.removeItem(at: folder.appending(path: "vocabulary", directoryHint: .isDirectory))
        // `loadLocal` never downloads anything by itself.
        let manager = AsrManager(models: try AsrModels.loadLocal(from: folder, version: .ultra))
        return ParakeetTranscriber(model: model, manager: manager)
    }
}

private actor ParakeetTranscriber: Transcriber {
    nonisolated let model: SpeechModel
    private var manager: AsrManager?

    /// Length of the pieces long audio is handed over in. FluidAudio splits
    /// each into the model's 15-second windows, which overlap, and joins them
    /// again; it only returns timed words once a whole piece is done. A
    /// minute takes well under a second, so progress still moves steadily,
    /// and a paused transcription can carry on from the last piece.
    private static let pieceSeconds = 60
    /// Whatever is left once it is no longer than this is one last piece.
    private static let lastPieceSeconds = 75
    /// The model refuses audio under 0.3 seconds; silence fills it up.
    private static let minimumSamples = Int(AudioSource.modelSampleRate)

    init(model: SpeechModel, manager: AsrManager) {
        self.model = model
        self.manager = manager
    }

    func transcribe(
        _ audio: AudioSource,
        options: TranscriptionOptions,
        onProgress: @escaping @Sendable (TranscriptionUpdate) -> Void
    ) async throws -> Transcript {
        guard let manager else { throw TranscriptionError.modelNotInstalled(name: model.name) }
        // Without a language the model works it out itself. Naming one only
        // keeps it from writing in another alphabet.
        let language = try options.language.map { code in
            guard model.supports(language: code), let language = Language(rawValue: code) else {
                throw TranscriptionError.unsupportedLanguage(language: code, modelName: model.name)
            }
            return language
        }
        let samples = try audio.modelSamples()
        onProgress(TranscriptionUpdate(fraction: 0, text: ""))

        var text = ""
        var segments: [Transcript.Segment] = []
        let ranges = CohereAudio.chunks(
            of: samples, maximumSeconds: Self.pieceSeconds, searchSeconds: 10, lastSeconds: Self.lastPieceSeconds
        )
        for range in ranges {
            try Task.checkCancellation()
            if !CohereAudio.isSilent(samples[range]) {
                var piece = Array(samples[range])
                if piece.count < Self.minimumSamples {
                    piece += Array(repeating: 0, count: Self.minimumSamples - piece.count)
                }
                var state = try TdtDecoderState()
                let result = try await manager.transcribe(piece, decoderState: &state, language: language)
                let pieceText = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                let words = Self.wordTimings(from: result.tokenTimings ?? [])
                if !pieceText.isEmpty {
                    let offset = Double(range.lowerBound) / AudioSource.modelSampleRate
                    let end = Double(range.upperBound) / AudioSource.modelSampleRate
                    let sentences = CohereAudio.sentences(
                        from: words.map {
                            CohereAudio.TimedWord(
                                text: $0.word, start: min($0.startTime + offset, end), end: min($0.endTime + offset, end)
                            )
                        },
                        joinWithoutSpaces: false
                    )
                    text += (text.isEmpty ? "" : " ") + pieceText
                    segments += sentences.isEmpty
                        ? [Transcript.Segment(text: pieceText, start: offset, end: end)]
                        : sentences
                }
            }
            onProgress(TranscriptionUpdate(
                fraction: Double(range.upperBound) / Double(max(samples.count, 1)), text: text, segments: segments
            ))
        }
        return Transcript(text: text, segments: segments, language: options.language)
    }

    /// The words with their times, each ending where its last letters do.
    ///
    /// The model gives a punctuation mark the pause that follows it, which
    /// can be several seconds, so its duration does not count.
    private static func wordTimings(from tokens: [TokenTiming]) -> [WordTiming] {
        buildWordTimings(from: tokens.map { token in
            let isPunctuation = !token.token.contains { $0.isLetter || $0.isNumber }
            guard isPunctuation else { return token }
            return TokenTiming(
                token: token.token, tokenId: token.tokenId, startTime: token.startTime, endTime: token.startTime,
                confidence: token.confidence
            )
        })
    }

    func unload() async {
        await manager?.cleanup()
        manager = nil
    }
}
