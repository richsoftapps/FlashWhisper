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

    /// Left in the model's folder once the Neural Engine has it ready on
    /// this version of macOS.
    private static let specializedMarker = ".specialized"

    /// Loads the model so that it can be used within seconds, also the
    /// first time.
    ///
    /// Core ML has to specialize the audio encoder for the Neural Engine once
    /// after a download, and again after a macOS update. That takes over a
    /// minute (75 seconds on an M4 Pro), during which nothing could be
    /// transcribed. The same encoder is ready on the GPU in 13 seconds,
    /// where it runs at 13 to 19 times real time instead of 25. So the first
    /// load starts the model on the GPU, and it moves over by itself when
    /// the Neural Engine is ready.
    ///
    /// The order matters. While the Neural Engine is specializing a model,
    /// every other load waits behind it, the GPU's too: started together,
    /// or the GPU second, the GPU was ready after the Neural Engine (86
    /// seconds, measured). That is also why a load that turns out slow
    /// because the system dropped its cache cannot be rescued half-way.
    @concurrent
    func loadTranscriber(for model: SpeechModel) async throws -> any Transcriber {
        guard let folder = Self.installedFolder(of: model) else {
            throw TranscriptionError.modelNotInstalled(name: model.name)
        }
        let directory = SpeechModelStorage.directory(for: model)
        if SpeechModelStorage.hasMarker(Self.specializedMarker, for: model) {
            let kit = try await Self.kit(in: folder, of: directory, encoder: .cpuAndNeuralEngine)
            return WhisperKitTranscriber(model: model, kit: kit)
        }

        guard let interim = try? await Self.kit(in: folder, of: directory, encoder: .cpuAndGPU) else {
            // The GPU is no way in: wait for the Neural Engine after all.
            let kit = try await Self.kit(in: folder, of: directory, encoder: .cpuAndNeuralEngine)
            SpeechModelStorage.setMarker(Self.specializedMarker, for: model)
            return WhisperKitTranscriber(model: model, kit: kit)
        }
        let transcriber = WhisperKitTranscriber(model: model, kit: interim)
        await transcriber.moveOver(to: Task {
            let kit = try await Self.kit(in: folder, of: directory, encoder: .cpuAndNeuralEngine)
            SpeechModelStorage.setMarker(Self.specializedMarker, for: model)
            return kit
        })
        return transcriber
    }

    private static func kit(in folder: URL, of directory: URL, encoder: MLComputeUnits) async throws -> WhisperKit {
        // The tokenizer is a small separate download on first load. Keep it
        // next to the model instead of WhisperKit's default in ~/Documents.
        // No prewarming, which loads every part twice to keep memory low
        // while Core ML specializes them: that is for phones.
        try await WhisperKit(WhisperKitConfig(
            downloadBase: directory,
            modelFolder: folder.path(percentEncoded: false),
            tokenizerFolder: directory.appending(path: "tokenizer", directoryHint: .isDirectory),
            computeOptions: ModelComputeOptions(audioEncoderCompute: encoder),
            verbose: false,
            logLevel: .error,
            prewarm: false,
            load: true,
            download: false
        ))
    }
}

private actor WhisperKitTranscriber: Transcriber {
    nonisolated let model: SpeechModel
    private var kit: WhisperKit?
    /// Transcriptions under way, which keep the kit they started with.
    private var running = 0
    /// Kits that were replaced while they were transcribing.
    private var retired: [WhisperKit] = []

    init(model: SpeechModel, kit: WhisperKit) {
        self.model = model
        self.kit = kit
    }

    /// Uses `better` in place of the current kit once it has loaded: the
    /// same model on faster hardware. See `WhisperKitEngine.loadTranscriber`.
    func moveOver(to better: Task<WhisperKit, any Error>) {
        Task { [weak self] in
            do {
                let kit = try await better.value
                await self?.replaceKit(with: kit)
            } catch {
                // The model goes on working where it is, only slower.
                ErrorLog.record(error, in: "Model load")
            }
        }
    }

    private func replaceKit(with new: WhisperKit) async {
        guard let old = kit else {
            // Unloaded while the better one was on its way.
            await new.unloadModels()
            return
        }
        kit = new
        if running > 0 {
            retired.append(old)
        } else {
            await old.unloadModels()
        }
    }

    private func transcriptionEnded() async {
        running -= 1
        guard running == 0 else { return }
        let done = retired
        retired = []
        for kit in done { await kit.unloadModels() }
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
        // times), and the 4-bit compressed model the app used before was
        // no faster.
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

        running += 1
        let results: [TranscriptionResult]
        do {
            results = try await kit.transcribe(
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
        } catch {
            await transcriptionEnded()
            throw error
        }
        await transcriptionEnded()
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
        let done = retired
        retired = []
        for kit in done { await kit.unloadModels() }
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
