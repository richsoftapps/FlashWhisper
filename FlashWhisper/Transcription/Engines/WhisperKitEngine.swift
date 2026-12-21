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
            languages: [],
            staysLoaded: true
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

    private static let prewarmedMarker = ".prewarmed"

    @concurrent
    func loadTranscriber(for model: SpeechModel) async throws -> any Transcriber {
        guard let folder = SpeechModelStorage.installedFolder(of: model) else {
            throw TranscriptionError.modelNotInstalled(name: model.name)
        }
        let directory = SpeechModelStorage.directory(for: model)
        // The tokenizer is a small separate download on first load. Keep it
        // next to the model instead of WhisperKit's default in ~/Documents.
        // Prewarming loads each part of the model once only to make Core ML
        // specialize it for this Mac, then loads everything again. Core ML
        // caches the result, so that is needed on the first load after a
        // download or a macOS update; on every other load it would only
        // add to the time.
        let needsPrewarm = !SpeechModelStorage.hasMarker(Self.prewarmedMarker, for: model)
        let config = WhisperKitConfig(
            downloadBase: directory,
            modelFolder: folder.path(percentEncoded: false),
            tokenizerFolder: directory.appending(path: "tokenizer", directoryHint: .isDirectory),
            verbose: false,
            logLevel: .error,
            prewarm: needsPrewarm,
            load: true,
            download: false
        )
        let kit = try await WhisperKit(config)
        if needsPrewarm {
            SpeechModelStorage.setMarker(Self.prewarmedMarker, for: model)
        }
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
        let samples = try audio.modelSamples()
        let live = LiveTranscript(
            audioSeconds: Double(samples.count) / AudioSource.modelSampleRate, onProgress: onProgress
        )
        onProgress(TranscriptionUpdate(fraction: 0, text: ""))

        // Left at WhisperKit's defaults for speed, on purpose. Measured on
        // an M4 Pro with ten minutes of speech (WhisperKit 1.1.1, 2026-12):
        // about 24 times real time as it is, with the Neural Engine running
        // both the encoder and the decoder. Splitting the audio at pauses
        // and decoding the pieces at once (`chunkingStrategy = .vad`, 4 or
        // 16 workers) came to the same, because the Neural Engine takes
        // them one at a time. The GPU for either part was slower (8 to 14
        // times), and the uncompressed model was no faster.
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

        let results = try await kit.transcribe(
            audioArray: samples,
            decodeOptions: decoding,
            callback: { progress in
                live.setPending(progress.text)
                return nil
            },
            segmentCallback: { segments in
                live.add(segments.map { (start: Double($0.start), end: Double($0.end), text: $0.text) })
            }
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
    private let onProgress: @Sendable (TranscriptionUpdate) -> Void
    private let lock = NSLock()
    /// Finished segments by start time. A window can be decoded again, which
    /// reports its segments again, so later ones replace earlier ones.
    private var segments: [Double: (end: Double, text: String)] = [:]
    /// Text of the window being decoded, which changes with every token.
    private var pending = ""
    private var lastEmit = Date.distantPast

    init(audioSeconds: Double, onProgress: @escaping @Sendable (TranscriptionUpdate) -> Void) {
        self.audioSeconds = audioSeconds
        self.onProgress = onProgress
    }

    func setPending(_ text: String) {
        emit(force: false) { pending = Self.withoutSpecialTokens(text) }
    }

    func add(_ newSegments: [(start: Double, end: Double, text: String)]) {
        emit(force: true) {
            for segment in newSegments {
                segments[segment.start] = (segment.end, Self.withoutSpecialTokens(segment.text))
            }
            pending = ""
        }
    }

    /// Applies `change`, then reports. Token-level changes are reported at
    /// most 15 times a second.
    private func emit(force: Bool, after change: () -> Void) {
        let update: TranscriptionUpdate? = lock.withLock {
            change()
            guard force || Date.now.timeIntervalSince(lastEmit) > 1.0 / 15 else { return nil }
            lastEmit = .now
            let ordered = segments.sorted { $0.key < $1.key }
            let text = (ordered.map(\.value.text) + [pending]).filter { !$0.isEmpty }.joined(separator: " ")
            let reached = ordered.last?.value.end ?? 0
            return TranscriptionUpdate(
                fraction: audioSeconds > 0 ? min(1, reached / audioSeconds) : 0,
                text: text,
                segments: ordered.compactMap { start, segment in
                    let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    return text.isEmpty ? nil : Transcript.Segment(text: text, start: start, end: segment.end)
                }
            )
        }
        if let update {
            onProgress(update)
        }
    }

    /// Drops markers such as `<|0.00|>` and `<|en|>` from partial text.
    private static func withoutSpecialTokens(_ text: String) -> String {
        text.replacing(/<\|[^|]*\|>/, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
