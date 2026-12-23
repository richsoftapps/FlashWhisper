//
//  CohereLargeTranscriber.swift
//  FlashWhisper
//

import CohereNanoKit
import FluidAudio
import Foundation

/// The faster decoder of the large Cohere Transcribe model: where it comes
/// from and how the model is loaded with it.
///
/// FluidInference's conversion decodes one window at a time and passes the
/// attention caches in and out of the model on every token. This decoder,
/// converted from the original checkpoint the way CohereNanoKit's is, keeps
/// them inside the model and decodes four windows per call. With
/// FluidInference's encoder unchanged that is 1.8 times faster on long audio
/// (M4 Pro, 5 minutes: 11.2 s to 6.2 s) for the same text.
nonisolated enum CohereLargeModel {
    /// Folder the decoder is served from. A new conversion gets a new folder.
    static let baseURL = URL(string: "https://models.richsoft.app/cohere-transcribe-2.0-coreml/v1/")!

    /// Name of the folder inside the model's own that holds the decoder.
    static let folderName = "fast-decoder"

    static let downloadSize: Int64 = files.reduce(0) { $0 + $1.size }

    /// Every file of the decoder, as laid out below `baseURL`.
    static let files: [ModelFileDownloader.File] = [
        .init(path: "Decoder.mlmodelc/analytics/coremldata.bin", size: 243),
        .init(path: "Decoder.mlmodelc/coremldata.bin", size: 1_284),
        .init(path: "Decoder.mlmodelc/metadata.json", size: 23_528),
        .init(path: "Decoder.mlmodelc/model.mil", size: 1_454_250),
        .init(path: "Decoder.mlmodelc/weights/weight.bin", size: 155_271_424),
        .init(path: "NOTICE.txt", size: noticeSize),
        .init(path: "embed_tokens.bin", size: 33_554_432),
    ]

    private static let noticeSize: Int64 = 12_633

    /// Where the decoder of `model` is kept.
    static func decoderFolder(for model: SpeechModel) -> URL {
        SpeechModelStorage.directory(for: model).appending(path: folderName, directoryHint: .isDirectory)
    }

    /// Whether everything the fast path needs is there: FluidInference's
    /// files in `folder` and every file of the decoder. Without the decoder
    /// the model still runs, through FluidAudio.
    static func isComplete(_ folder: URL, decoder: URL) -> Bool {
        guard runtime(in: folder, decoder: decoder).missingModelFiles().isEmpty else { return false }
        return files.allSatisfy { file in
            let size = try? decoder.appending(path: file.path).resourceValues(forKeys: [.fileSizeKey]).fileSize
            return size.map(Int64.init) == file.size
        }
    }

    static func loadTranscriber(for model: SpeechModel, in folder: URL, decoder: URL) async throws -> any Transcriber {
        let runtime = runtime(in: folder, decoder: decoder)
        try await runtime.prepare()
        return CohereLargeTranscriber(model: model, runtime: runtime)
    }

    private static func runtime(in folder: URL, decoder: URL) -> CohereLargeRuntime {
        // Intel Macs have no Neural Engine.
        #if arch(arm64)
        let compute = CohereComputeTarget.neuralEngine
        #else
        let compute = CohereComputeTarget.cpuOnly
        #endif
        return CohereLargeRuntime(modelDirectory: folder, decoderDirectory: decoder, compute: compute, decoding: .batch4)
    }
}

private actor CohereLargeTranscriber: Transcriber {
    nonisolated let model: SpeechModel
    private let runtime: CohereLargeRuntime

    init(model: SpeechModel, runtime: CohereLargeRuntime) {
        self.model = model
        self.runtime = runtime
    }

    func transcribe(
        _ audio: AudioSource,
        options: TranscriptionOptions,
        onProgress: @escaping @Sendable (TranscriptionUpdate) -> Void
    ) async throws -> Transcript {
        let samples = try audio.modelSamples()
        let seconds = Double(samples.count) / AudioSource.modelSampleRate
        let language = try resolvedLanguage(options.language, audioSeconds: seconds)
        let mode = (options.cleanSpeech.map { $0 ? CohereTranscriptMode.clean : .verbatim } ?? model.cohereTranscriptMode)
        onProgress(TranscriptionUpdate(fraction: 0, text: ""))

        // Windows go through the decoder four at a time, cut as they were
        // for FluidAudio's pipeline so that the text stays what it was.
        let ranges = CohereAudio.chunks(of: samples, maximumSeconds: 30, searchSeconds: 10)
        var text = ""
        var segments: [Transcript.Segment] = []
        for first in stride(from: 0, to: ranges.count, by: runtime.batchSize) {
            try Task.checkCancellation()
            let group = ranges[first..<min(first + runtime.batchSize, ranges.count)]
            let audible = group.filter { !CohereAudio.isSilent(samples[$0]) }
            if !audible.isEmpty {
                let results = try await runtime.transcribeWindows(
                    audible.map { Array(samples[$0]) }, language: language, mode: mode
                )
                for (range, result) in zip(audible, results) {
                    let windowText = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !windowText.isEmpty else { continue }
                    let spaceless = language.map(CohereNano.spacelessLanguageCodes.contains)
                        ?? CohereAudio.looksSpaceless(windowText)
                    let offset = Double(range.lowerBound) / AudioSource.modelSampleRate
                    let sentences = CohereAudio.sentences(
                        from: result.words.map {
                            CohereAudio.TimedWord(text: $0.text, start: $0.start + offset, end: $0.end + offset)
                        },
                        joinWithoutSpaces: spaceless
                    )
                    text += (text.isEmpty || spaceless ? "" : " ") + windowText
                    segments += sentences.isEmpty
                        ? [Transcript.Segment(
                            text: windowText, start: offset,
                            end: Double(range.upperBound) / AudioSource.modelSampleRate
                        )]
                        : sentences
                }
            }
            let end = group.last?.upperBound ?? samples.count
            onProgress(TranscriptionUpdate(
                fraction: Double(end) / Double(max(samples.count, 1)), text: text, segments: segments
            ))
        }
        return Transcript(text: text, segments: segments, language: language)
    }

    func unload() async {
        await runtime.unload()
    }

    /// The language to put in the prompt, or `nil` to let the model detect it.
    private func resolvedLanguage(_ requested: String?, audioSeconds: Double) throws -> String? {
        if let requested {
            guard CohereAsrConfig.Language(rawValue: requested) != nil else {
                throw TranscriptionError.unsupportedLanguage(language: requested, modelName: model.name)
            }
            return requested
        }
        // Too short to detect the language reliably: use the Mac's, if the
        // model knows it.
        guard audioSeconds < CohereAudio.minimumSecondsForDetection,
              let system = Locale.current.language.languageCode?.identifier,
              CohereAsrConfig.Language(rawValue: system) != nil else { return nil }
        return system
    }
}
