//
//  CohereNanoTranscriber.swift
//  FlashWhisper
//

import CohereNanoKit
import Foundation

/// Where Cohere Transcribe 2 Nano comes from and how it is loaded.
///
/// This model does not run through FluidAudio like the larger Cohere model:
/// CohereNanoKit, with Rich Soft's own Core ML conversion, transcribes four
/// windows at a time and is several times faster.
nonisolated enum CohereNanoModel {
    /// Folder the files are served from. A new conversion gets a new folder,
    /// so that installed copies of the app keep finding the files they expect.
    static let baseURL = URL(string: "https://models.richsoft.app/cohere-transcribe-2.0-nano-coreml/v1/")!

    static let downloadSize: Int64 = files.reduce(0) { $0 + $1.size }

    /// Every file of the model, as laid out below `baseURL`.
    static let files: [ModelFileDownloader.File] = [
        .init(path: "Decoder.mlmodelc/analytics/coremldata.bin", size: 243),
        .init(path: "Decoder.mlmodelc/coremldata.bin", size: 1_282),
        .init(path: "Decoder.mlmodelc/metadata.json", size: 23_501),
        .init(path: "Decoder.mlmodelc/model.mil", size: 744_759),
        .init(path: "Decoder.mlmodelc/weights/weight.bin", size: 87_106_944),
        .init(path: "Encoder.mlmodelc/analytics/coremldata.bin", size: 243),
        .init(path: "Encoder.mlmodelc/coremldata.bin", size: 946),
        .init(path: "Encoder.mlmodelc/metadata.json", size: 10_710),
        .init(path: "Encoder.mlmodelc/model.mil", size: 3_558_265),
        // Kept in two pieces: the host takes uploads of up to 300 MiB.
        .init(path: "Encoder.mlmodelc/weights/weight.bin", size: 359_837_120, parts: 2),
        .init(path: "NOTICE.txt", size: 12_585),
        .init(path: "alignment_tokenizer.json", size: 1_639_617),
        .init(path: "cohere_alignment_head.mlmodelc/analytics/coremldata.bin", size: 243),
        .init(path: "cohere_alignment_head.mlmodelc/coremldata.bin", size: 738),
        .init(path: "cohere_alignment_head.mlmodelc/metadata.json", size: 3_485),
        .init(path: "cohere_alignment_head.mlmodelc/model.mil", size: 55_308),
        .init(path: "cohere_alignment_head.mlmodelc/weights/weight.bin", size: 53_796_416),
        .init(path: "embed_tokens.bin", size: 33_554_432),
        .init(path: "vocab.json", size: 322_131),
    ]

    /// Whether `folder` holds every file the runtime needs. A folder left by
    /// an older version of the app, with FluidInference's files, does not.
    static func isComplete(_ folder: URL) -> Bool {
        runtime(in: folder).missingModelFiles().isEmpty
    }

    static func loadTranscriber(for model: SpeechModel, in folder: URL) async throws -> any Transcriber {
        let runtime = runtime(in: folder)
        try await runtime.prepare()
        return CohereNanoTranscriber(model: model, runtime: runtime)
    }

    private static func runtime(in folder: URL) -> CohereNanoRuntime {
        // Intel Macs have no Neural Engine.
        #if arch(arm64)
        let compute = CohereComputeTarget.neuralEngine
        #else
        let compute = CohereComputeTarget.cpuOnly
        #endif
        return CohereNanoRuntime(modelDirectory: folder, compute: compute, decoding: .batch4)
    }
}

private actor CohereNanoTranscriber: Transcriber {
    nonisolated let model: SpeechModel
    private let runtime: CohereNanoRuntime

    init(model: SpeechModel, runtime: CohereNanoRuntime) {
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

        // Windows go through the model four at a time. They stop at 30 of
        // the model's 35 seconds, so that the last one is never a scrap too
        // short to detect the language from.
        let ranges = CohereAudio.chunks(of: samples, maximumSeconds: 30, searchSeconds: 6)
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
            guard CohereNano.supportedLanguageCodes.contains(requested) else {
                throw TranscriptionError.unsupportedLanguage(language: requested, modelName: model.name)
            }
            return requested
        }
        // Too short to detect the language reliably: use the Mac's, if the
        // model knows it.
        guard audioSeconds < CohereAudio.minimumSecondsForDetection,
              let system = Locale.current.language.languageCode?.identifier,
              CohereNano.supportedLanguageCodes.contains(system) else { return nil }
        return system
    }
}
