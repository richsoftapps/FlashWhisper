//
//  SpeechModelManager.swift
//  FlashWhisper
//

import Foundation
import Observation

/// The app's single entry point for speech models: lists what every engine
/// offers, tracks downloads, remembers the selected model, and transcribes
/// with it.
@Observable
final class SpeechModelManager {
    enum InstallState: Equatable {
        case notInstalled
        case downloading(progress: Double)
        /// Downloaded, and being loaded once so that the first real load is quick.
        case preparing
        case installed
        case failed(message: String)
    }

    /// Every model from every engine, in the order the engines were given.
    let models: [SpeechModel]
    private(set) var installStates: [SpeechModel.ID: InstallState] = [:]

    /// Whether the selected model is in memory.
    enum LoadState: Equatable {
        case unloaded
        case loading
        case loaded
        case failed(message: String)
    }

    /// The model used by `transcribe`. Persisted across launches. Choosing a
    /// model starts loading it straight away.
    var selectedModelID: SpeechModel.ID? {
        didSet {
            defaults.set(selectedModelID, forKey: SettingsKey.selectedSpeechModel)
            if selectedModelID != oldValue {
                loadState = .unloaded
                preloadSelectedModel()
            }
        }
    }

    /// State of the selected model in memory.
    private(set) var loadState: LoadState = .unloaded

    @ObservationIgnored private let engines: [String: any TranscriptionEngine]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var downloads: [SpeechModel.ID: Task<Void, Never>] = [:]
    /// The newest request for a model. Kept as a task so that overlapping
    /// `transcribe` calls share one load.
    @ObservationIgnored private var loaded: (modelID: SpeechModel.ID, task: Task<any Transcriber, any Error>)?
    /// The model that holds memory right now. While another model is being
    /// chosen this can differ from `loaded`: a load cannot be stopped once it
    /// has started, so a model the user has moved on from may still arrive.
    @ObservationIgnored private var inMemory: (modelID: SpeechModel.ID, transcriber: any Transcriber)?
    /// The end of the line of loads and unloads, which run one at a time.
    @ObservationIgnored private var lastOperation: Task<Void, Never>?
    /// Counts requests, so that one which was overtaken while it waited in
    /// line can tell and step aside without loading anything.
    @ObservationIgnored private var requestCount = 0
    /// Transcriptions running on the model in memory, and whoever waits for
    /// them to end.
    @ObservationIgnored private var transcriptionCount = 0
    @ObservationIgnored private var idleWaiters: [CheckedContinuation<Void, Never>] = []

    init(engines: [any TranscriptionEngine], defaults: UserDefaults = .standard) {
        self.engines = Dictionary(engines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.models = engines.flatMap(\.models)
        self.defaults = defaults
        self.selectedModelID = defaults.string(forKey: SettingsKey.selectedSpeechModel)
    }

    var selectedModel: SpeechModel? {
        models.first { $0.id == selectedModelID }
    }

    func installState(of model: SpeechModel) -> InstallState {
        installStates[model.id] ?? .notInstalled
    }

    /// Re-reads from disk which models are installed. Call when the model list
    /// appears.
    func refresh() async {
        for model in models where downloads[model.id] == nil {
            guard let engine = engines[model.engineID] else { continue }
            let isInstalled = await engine.isInstalled(model)
            // A download may have started while we were checking.
            guard downloads[model.id] == nil else { continue }
            installStates[model.id] = isInstalled ? .installed : .notInstalled
        }
    }

    // MARK: Downloading

    func download(_ model: SpeechModel) {
        guard downloads[model.id] == nil, installState(of: model) != .installed else { return }
        guard let engine = engines[model.engineID] else {
            installStates[model.id] = .failed(
                message: TranscriptionError.unknownEngine(id: model.engineID).localizedDescription
            )
            return
        }

        installStates[model.id] = .downloading(progress: 0)
        downloads[model.id] = Task { [weak self] in
            let result: InstallState
            do {
                try await engine.download(model) { fraction in
                    Task { @MainActor in self?.updateProgress(fraction, for: model.id) }
                }
                // The files are complete from here on. If preparing fails,
                // the model is still installed and its first load does the work.
                self?.installStates[model.id] = .preparing
                try? await engine.prepare(model)
                try Task.checkCancellation()
                result = .installed
            } catch {
                // Clear the partial download either way, so a retry starts clean.
                try? await engine.delete(model)
                result = Task.isCancelled ? .notInstalled : .failed(message: error.localizedDescription)
            }
            guard let self else { return }
            downloads[model.id] = nil
            installStates[model.id] = result
            // Someone who downloads a model wants to use it: put it in use
            // without a second click.
            if result == .installed {
                if selectedModelID == model.id {
                    // Downloaded again while selected, so nothing loads it.
                    preloadSelectedModel()
                } else {
                    selectedModelID = model.id
                }
            }
        }
    }

    func cancelDownload(of model: SpeechModel) {
        downloads[model.id]?.cancel()
    }

    private func updateProgress(_ fraction: Double, for id: SpeechModel.ID) {
        // Progress can arrive after the download has already finished.
        guard downloads[id] != nil, case .downloading = installStates[id] else { return }
        installStates[id] = .downloading(progress: min(max(fraction, 0), 1))
    }

    /// Removes an installed model from disk.
    func delete(_ model: SpeechModel) async throws {
        guard downloads[model.id] == nil else {
            cancelDownload(of: model)
            return
        }
        guard let engine = engines[model.engineID] else {
            throw TranscriptionError.unknownEngine(id: model.engineID)
        }
        // The model may be selected, or one the user has moved on from that
        // is still loading: either way it must be out of memory first.
        if loaded?.modelID == model.id {
            await unloadModel()
        } else {
            await evict(model.id)
        }
        try await engine.delete(model)
        installStates[model.id] = .notInstalled
        if selectedModelID == model.id {
            selectedModelID = nil
        }
    }

    // MARK: Transcribing

    /// Transcribes with the selected model, loading it first if needed.
    /// - Parameter onProgress: Called on any thread as the transcript grows;
    ///   see `Transcriber.transcribe`.
    func transcribe(
        _ audio: AudioSource,
        options: TranscriptionOptions = TranscriptionOptions(),
        onProgress: @escaping @Sendable (TranscriptionUpdate) -> Void = { _ in }
    ) async throws -> Transcript {
        while true {
            guard let selectedModelID else { throw TranscriptionError.noModelSelected }
            guard let model = selectedModel else { throw TranscriptionError.unknownModel(id: selectedModelID) }
            if let language = options.language, !model.supports(language: language) {
                throw TranscriptionError.unsupportedLanguage(language: language, modelName: model.name)
            }
            let transcriber: any Transcriber
            do {
                transcriber = try await self.transcriber(for: model)
            } catch is CancellationError where !Task.isCancelled && self.selectedModelID != model.id {
                // Its load was dropped for a model chosen meanwhile: use that one.
                continue
            }
            // Another model was chosen while this one loaded: the choice is
            // for what comes next, and this has not started yet.
            guard self.selectedModelID == model.id, inMemory?.modelID == model.id else { continue }

            // From here to the end the model must stay in memory.
            transcriptionCount += 1
            defer {
                transcriptionCount -= 1
                if transcriptionCount == 0 {
                    idleWaiters.forEach { $0.resume() }
                    idleWaiters = []
                }
            }
            return try await transcriber.transcribe(audio, options: options, onProgress: onProgress)
        }
    }

    /// Returns once no transcription is running. A model is only taken out of
    /// memory then, so choosing another one never cuts a transcription short:
    /// it finishes with the model it started with.
    private func waitUntilIdle() async {
        while transcriptionCount > 0 {
            await withCheckedContinuation { idleWaiters.append($0) }
        }
    }

    /// Loads the selected model in the background, so the first transcription
    /// does not wait for it. Call at launch; choosing a model calls it too.
    ///
    /// A loaded model stays in memory until another one is chosen or it is
    /// deleted, so every transcription after the load starts at once.
    func preloadSelectedModel() {
        guard let model = selectedModel else { return }
        Task {
            // A failure is kept in `loadState`, and `transcribe` tries again.
            _ = try? await transcriber(for: model)
        }
    }

    /// Frees the memory of the loaded model. The next `transcribe` loads it again.
    func unloadModel() async {
        requestCount += 1
        loaded = nil
        loadState = .unloaded
        let previous = lastOperation
        let operation = Task {
            await previous?.value
            await waitUntilIdle()
            guard let model = inMemory else { return }
            inMemory = nil
            await model.transcriber.unload()
        }
        lastOperation = operation
        await operation.value
    }

    /// Takes a model out of memory if it is there once everything before
    /// this in the line is done, without touching the selected model.
    private func evict(_ id: SpeechModel.ID) async {
        let previous = lastOperation
        let operation = Task {
            await previous?.value
            await waitUntilIdle()
            guard let model = inMemory, model.modelID == id else { return }
            inMemory = nil
            await model.transcriber.unload()
        }
        lastOperation = operation
        await operation.value
    }

    private func transcriber(for model: SpeechModel) async throws -> any Transcriber {
        if let loaded, loaded.modelID == model.id {
            return try await loaded.task.value
        }
        guard let engine = engines[model.engineID] else {
            throw TranscriptionError.unknownEngine(id: model.engineID)
        }

        // Set `loaded` before the first suspension so a second caller joins
        // this load instead of starting its own.
        requestCount += 1
        let request = requestCount
        let previous = lastOperation
        let task = Task { [weak self] () async throws -> any Transcriber in
            // A load already under way cannot be stopped, so wait for it.
            await previous?.value
            guard let self else { throw CancellationError() }
            // Another model was chosen while this one waited: leave memory
            // as it is for the request that follows.
            guard request == requestCount else { throw CancellationError() }
            if let inMemory {
                // Chosen again before its load had finished: it is here already.
                if inMemory.modelID == model.id { return inMemory.transcriber }
                // Only one model stays in memory at a time.
                await waitUntilIdle()
                guard request == requestCount else { throw CancellationError() }
                self.inMemory = nil
                await inMemory.transcriber.unload()
            }
            guard await engine.isInstalled(model) else {
                throw TranscriptionError.modelNotInstalled(name: model.name)
            }
            let transcriber = try await engine.loadTranscriber(for: model)
            inMemory = (model.id, transcriber)
            return transcriber
        }
        loaded = (model.id, task)
        lastOperation = Task { _ = await task.result }
        loadState = .loading

        do {
            let transcriber = try await task.value
            // Another model may have been chosen while this one was loading.
            if loaded?.task == task {
                loadState = .loaded
            }
            return transcriber
        } catch {
            if loaded?.task == task {
                loaded = nil
                loadState = .failed(message: error.localizedDescription)
            }
            throw error
        }
    }
}

extension SpeechModelManager {
    /// The manager with every engine the app ships.
    static func live() -> SpeechModelManager {
        SpeechModelManager(engines: [WhisperKitEngine(), CohereEngine()])
    }
}
