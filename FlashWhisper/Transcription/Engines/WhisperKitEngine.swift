//
//  WhisperKitEngine.swift
//  FlashWhisper
//

import CoreML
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
            downloadSize: 1_638_000_000,
            languages: [],
            staysLoaded: true
        ),
    ]

    /// Folder name of each model in the `argmaxinc/whisperkit-coreml` repository.
    ///
    /// The turbo model without weight compression: 1.6 GB instead of the
    /// 632 MB of the 4-bit one the app used before. It transcribes at the
    /// same speed, and the Neural Engine takes 75 seconds to get it ready
    /// the first time where the compressed one takes 125 (M4 Pro).
    private static let variants: [SpeechModel.ID: String] = [
        "\(engineID)/large-v3-turbo": "openai_whisper-large-v3-v20240930_turbo",
    ]

    func isInstalled(_ model: SpeechModel) async -> Bool {
        Self.installedFolder(of: model) != nil
    }

    /// The folder with the model's files, if it holds the variant this
    /// version of the app uses. A download made by an older version, of
    /// another variant, does not count: it is downloaded again.
    private static func installedFolder(of model: SpeechModel) -> URL? {
        guard let folder = SpeechModelStorage.installedFolder(of: model),
              folder.lastPathComponent == variants[model.id] else { return nil }
        return folder
    }

    @concurrent
    func download(_ model: SpeechModel, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        guard let variant = Self.variants[model.id] else {
            throw TranscriptionError.unknownModel(id: model.id)
        }
        let directory = SpeechModelStorage.directory(for: model)
        if SpeechModelStorage.installedFolder(of: model) != nil, Self.installedFolder(of: model) == nil {
            // Another variant, left by an older version of the app.
            try? SpeechModelStorage.remove(model)
        }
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

    /// Loads the model onto the Neural Engine, where it transcribes fastest.
    ///
    /// Core ML has to specialize the audio encoder for the Neural Engine once
    /// after a download, and again after a macOS update: 75 seconds on an
    /// M4 Pro, and a second from the system's cache after that. Starting on
    /// the GPU meanwhile was tried (ready in 13 seconds, at 13 to 19 times
    /// real time instead of 25) and taken out again: the model is used on
    /// the Neural Engine or not at all.
    @concurrent
    func loadTranscriber(for model: SpeechModel) async throws -> any Transcriber {
        guard let folder = Self.installedFolder(of: model) else {
            throw TranscriptionError.modelNotInstalled(name: model.name)
        }
        let directory = SpeechModelStorage.directory(for: model)
        // The tokenizer is a small separate download on first load. Keep it
        // next to the model instead of WhisperKit's default in ~/Documents.
        // No prewarming, which loads every part twice to keep memory low
        // while Core ML specializes them: that is for phones.
        let kit = try await WhisperKit(WhisperKitConfig(
            downloadBase: directory,
            modelFolder: folder.path(percentEncoded: false),
            tokenizerFolder: directory.appending(path: "tokenizer", directoryHint: .isDirectory),
            computeOptions: ModelComputeOptions(
                audioEncoderCompute: .cpuAndNeuralEngine, textDecoderCompute: .cpuAndNeuralEngine
            ),
            verbose: false,
            logLevel: .error,
            prewarm: false,
            load: true,
            download: false
        ))
        return WhisperKitTranscriber(model: model, kit: kit)
    }
}

private actor WhisperKitTranscriber: Transcriber {
    nonisolated let model: SpeechModel
    private var kit: WhisperKit?

    init(model: SpeechModel, kit: WhisperKit) {
        self.model = model
        self.kit = kit
    }

    func transcribe(
        _ audio: AudioSource,
        options: TranscriptionOptions,
        onProgress: @escaping @Sendable (TranscriptionUpdate) -> Void
    ) async throws -> Transcript {
        guard let kit else { throw TranscriptionError.modelNotInstalled(name: model.name) }
        guard let tokenizer = kit.tokenizer else { throw WhisperError.tokenizerUnavailable() }
        let samples = try audio.modelSamples()
        onProgress(TranscriptionUpdate(fraction: 0, text: ""))
        if CohereAudio.isSilent(samples[...]) {
            onProgress(TranscriptionUpdate(fraction: 1, text: ""))
            return Transcript(text: "", language: options.language)
        }

        // Left at WhisperKit's defaults for speed, on purpose. Measured on
        // an M4 Pro with ten minutes of speech (WhisperKit 1.1.1, 2026-12):
        // about 24 times real time as it is, with the Neural Engine running
        // both the encoder and the decoder. Splitting the audio at pauses
        // and decoding the pieces at once (`chunkingStrategy = .vad`, 4 or
        // 16 workers) came to the same, because the Neural Engine takes
        // them one at a time. The GPU for either part was slower (8 to 14
        // times), and the 4-bit compressed model the app used before was
        // no faster.
        var decoding = DecodingOptions()
        decoding.language = options.language
        decoding.detectLanguage = options.language == nil
        decoding.skipSpecialTokens = true
        // WhisperKit can reject an entire window on its first token. In
        // Japanese, a mid-sentence cut can start at -2.46 even when the
        // window averages -0.07. Keep the whole-window quality checks.
        if options.language == nil || options.language == "ja" {
            decoding.firstTokenLogProbThreshold = -3.5
        }
        // The vocabulary is left out. Whisper has no word list, and a prompt
        // of the words did harm (2026-12): 14 of 29 words right instead of
        // 13, at less than half the speed, and whole sentences went missing.

        let live = LiveTranscript(
            audioSeconds: Double(samples.count) / AudioSource.modelSampleRate,
            tokenizer: tokenizer, decoding: decoding, onProgress: onProgress
        )
        defer { live.finish() }
        let results = try await kit.transcribe(
            audioArray: samples,
            decodeOptions: decoding,
            callback: { progress in
                live.setPending(progress)
                return nil
            },
            segmentCallback: { live.add($0) }
        )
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

nonisolated extension SpeechModel {
    /// BCP-47 codes of the languages the user can name for this model. For a
    /// multilingual model, whose `languages` is empty, those are Whisper's.
    var selectableLanguages: Set<String> {
        languages.isEmpty ? Constants.languageCodes : languages
    }
}

/// Collects what WhisperKit reports while it works into one growing text.
private nonisolated final class LiveTranscript: @unchecked Sendable {
    private let audioSeconds: Double
    private let tokenizer: any WhisperTokenizer
    private let decoding: DecodingOptions
    private let onProgress: @Sendable (TranscriptionUpdate) -> Void
    private let lock = NSLock()
    /// Finished segments by start time. A window can be decoded again, which
    /// reports its segments again, so later ones replace earlier ones.
    private var segments: [Double: (end: Double, text: String)] = [:]
    /// A token only changes the pending text. Reuse the ordered segments
    /// and their text until the decoder finishes another window.
    private var completed = TranscriptionUpdate(fraction: 0, text: "")
    // WhisperKit dispatches token callbacks in detached tasks. A callback can
    // arrive after its window was committed, or after decoding restarted.
    private var committedAt: CFAbsoluteTime = 0
    private var attempt: CFAbsoluteTime?
    private var tokenCount = 0
    private var lastEmit: ContinuousClock.Instant?
    private var awaitingSegments = false

    init(
        audioSeconds: Double, tokenizer: any WhisperTokenizer, decoding: DecodingOptions,
        onProgress: @escaping @Sendable (TranscriptionUpdate) -> Void
    ) {
        self.audioSeconds = audioSeconds
        self.tokenizer = tokenizer
        self.decoding = decoding
        self.onProgress = onProgress
    }

    func setPending(_ progress: TranscriptionProgress) {
        lock.withLock {
            let start = progress.timings.firstTokenTime
            guard !awaitingSegments, start > committedAt, start < .greatestFiniteMagnitude else { return }
            if let attempt, start != attempt {
                // A new first-token time within a window means a fallback.
                // Wait for the winning decode rather than flashing each guess.
                if start > attempt { withdrawDraft() }
                return
            }
            guard progress.tokens.count > tokenCount else { return }
            let now = ContinuousClock.now
            if let lastEmit, now - lastEmit < .milliseconds(100) { return }

            // progress.text includes the vocabulary prompt, even with
            // skipSpecialTokens. Match WhisperKit's final token boundary.
            let special = tokenizer.specialTokens
            guard let sot = progress.tokens.firstIndex(of: special.startOfTranscriptToken) else { return }
            let words = progress.tokens[(sot + 1)...].filter { $0 < special.specialTokenBegin }
            guard !words.isEmpty else { return }
            attempt = start
            tokenCount = progress.tokens.count
            if let threshold = decoding.logProbThreshold, let score = progress.avgLogprob, score < threshold {
                withdrawDraft()
                return
            }
            if let threshold = decoding.compressionRatioThreshold,
               TextUtilities.compressionRatio(of: words) > threshold || Self.isLooping(words) {
                withdrawDraft()
                return
            }

            // A UTF-8 character can span several Whisper tokens.
            let pending = tokenizer.decode(tokens: words)
            guard !pending.isEmpty, !pending.contains("\u{FFFD}") else { return }
            var update = completed
            update.text += pending
            lastEmit = now
            onProgress(update)
        }
    }

    /// Catch short phrases repeated three times before the whole window
    /// reaches the compression threshold. Confirmed repetitions are kept.
    private static func isLooping(_ words: [Int]) -> Bool {
        guard words.count >= 6 else { return false }
        for period in 1...min(16, words.count / 3) {
            var matched = 0
            for i in period..<words.count {
                matched = words[i] == words[i - period] ? matched + 1 : 0
                if matched + period >= max(6, period * 3) { return true }
            }
        }
        return false
    }

    private func withdrawDraft() {
        awaitingSegments = true
        if lastEmit != nil { onProgress(completed) }
    }

    func add(_ newSegments: [TranscriptionSegment]) {
        lock.withLock {
            committedAt = CFAbsoluteTimeGetCurrent()
            attempt = nil
            tokenCount = 0
            lastEmit = nil
            awaitingSegments = false
            for segment in newSegments {
                segments[Double(segment.start)] = (Double(segment.end), segment.text)
            }
            let ordered = segments.sorted { $0.key < $1.key }
            // Tokens carry their own spaces. Inserting one per segment
            // breaks words in languages such as Japanese.
            let text = ordered.map(\.value.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
            let reached = ordered.last?.value.end ?? 0
            completed = TranscriptionUpdate(
                fraction: audioSeconds > 0 ? min(1, reached / audioSeconds) : 0,
                text: text,
                segments: ordered.compactMap { start, segment in
                    let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return nil }
                    return Transcript.Segment(text: text, start: start, end: segment.end)
                }
            )
            onProgress(completed)
        }
    }

    func finish() {
        lock.withLock { awaitingSegments = true }
    }
}
