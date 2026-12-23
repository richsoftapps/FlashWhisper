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

    /// When a load began and how long it is expected to take, for a progress
    /// bar: Core ML reports nothing while it loads a model.
    struct LoadEstimate: Equatable {
        var startedAt: Date
        /// Whether this Mac has not loaded the model before. The system then
        /// compiles it for the Mac's hardware, which takes many times longer
        /// than a later load, when the compiled model comes from its cache.
        var isFirstLoad: Bool
        /// How long a load that compiles is expected to take.
        var firstLoadSeconds: TimeInterval
        /// How long a load from the cache is expected to take.
        var cachedLoadSeconds: TimeInterval
    }

    /// The estimate for the load under way. Only meaningful while
    /// `loadState` is `loading`.
    private(set) var loadEstimate: LoadEstimate?

    /// Left in a model's folder once it has been loaded on this version of
    /// macOS, after which loads come from the system's cache.
    private static let loadedMarker = ".loaded"
    /// A load this long was not from the cache, whatever was expected: the
    /// system sometimes compiles a model again.
    nonisolated static let compilingAfterSeconds: TimeInterval = 5
    /// Expected times of loads nobody has timed yet.
    private static let defaultFirstLoadSeconds: TimeInterval = 30
    private static let defaultCachedLoadSeconds: TimeInterval = 1.5

    private static func loadSecondsKey(for id: SpeechModel.ID, firstLoad: Bool) -> String {
        (firstLoad ? "modelLoadSeconds.first." : "modelLoadSeconds.cached.") + id
    }

    /// Remembers how long a load took, as the estimate for the next one of
    /// its kind, and that the model has now been loaded here.
    private func recordLoad(of model: SpeechModel, seconds: TimeInterval) {
        let compiled = seconds > Self.compilingAfterSeconds
        defaults.set(seconds, forKey: Self.loadSecondsKey(for: model.id, firstLoad: compiled))
        SpeechModelStorage.setMarker(Self.loadedMarker, for: model)
    }

    @ObservationIgnored private let engines: [String: any TranscriptionEngine]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var downloads: [SpeechModel.ID: Task<Void, Never>] = [:]
    /// The newest request for a model. Kept as a task so that overlapping
    /// `transcribe` calls share one load.
    @ObservationIgnored private var loaded: (modelID: SpeechModel.ID, task: Task<any Transcriber, any Error>)?
    /// The model that holds memory right now. While another model is being
    /// chosen this can differ from `loaded`: a load cannot be stopped once it
    /// has started, so a model the user has moved on from may still arrive.
    @ObservationIgnored private var inMemory: LoadedModel?
    /// Models the user has moved on from that keep their memory
    /// (`SpeechModel.staysLoaded`), ready to be chosen again without loading.
    @ObservationIgnored private var resident: [SpeechModel.ID: any Transcriber] = [:]
    /// Models the user has moved on from that are still transcribing. Each
    /// is let go of when its last transcription ends.
    @ObservationIgnored private var retiring: [LoadedModel] = []
    /// How many transcriptions are running on each model.
    @ObservationIgnored private var running: [SpeechModel.ID: Int] = [:]

    private typealias LoadedModel = (modelID: SpeechModel.ID, transcriber: any Transcriber)
    /// The end of the line of loads and unloads, which run one at a time.
    @ObservationIgnored private var lastOperation: Task<Void, Never>?
    /// Counts requests, so that one which was overtaken while it waited in
    /// line can tell and step aside without loading anything.
    @ObservationIgnored private var requestCount = 0
    /// Transcriptions running on the model in memory, and whoever waits for
    /// them to end.
    @ObservationIgnored private var transcriptionCount = 0
    @ObservationIgnored private var idleWaiters: [CheckedContinuation<Void, Never>] = []

    /// How long a model may go unused before it leaves memory, or `nil` for
    /// as long as it likes.
    @ObservationIgnored var idleDuration: Duration? {
        didSet { if idleDuration != oldValue { scheduleIdleRelease() } }
    }
    @ObservationIgnored private var idleTask: Task<Void, Never>?

    init(engines: [any TranscriptionEngine], defaults: UserDefaults = .standard) {
        self.engines = Dictionary(engines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.models = engines.flatMap(\.models)
        self.defaults = defaults
        self.selectedModelID = defaults.string(forKey: SettingsKey.selectedSpeechModel)
        idleDuration = ModelIdleTime(rawValue: defaults.integer(forKey: SettingsKey.modelIdleTime))?.duration
    }

    var selectedModel: SpeechModel? {
        models.first { $0.id == selectedModelID }
    }

    /// The models on disk, ready to be chosen.
    var installedModels: [SpeechModel] {
        models.filter { installState(of: $0) == .installed }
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
            // Why a download failed stays until it is tried again, or nobody
            // who had left the list by then would ever know.
            if !isInstalled, case .failed = installState(of: model) { continue }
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
                let prepareStart = Date.now
                if (try? await engine.prepare(model)) != nil {
                    // That was the load that compiles; the next one is quick.
                    self?.recordLoad(of: model, seconds: Date.now.timeIntervalSince(prepareStart))
                }
                try Task.checkCancellation()
                result = .installed
            } catch {
                // Clear the partial download either way, so a retry starts clean.
                try? await engine.delete(model)
                if !Task.isCancelled { ErrorLog.record(error, in: "Model download") }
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
    /// - Parameter onModel: Receives the model that actually starts transcribing,
    ///   even if the selection changed during loading.
    /// - Parameter onProgress: Called on any thread as the transcript grows;
    ///   see `Transcriber.transcribe`.
    func transcribe(
        _ audio: AudioSource,
        options: TranscriptionOptions = TranscriptionOptions(),
        using pinnedModelID: SpeechModel.ID? = nil,
        onModel: (SpeechModel) -> Void = { _ in },
        onProgress: @escaping @Sendable (TranscriptionUpdate) -> Void = { _ in }
    ) async throws -> Transcript {
        while true {
            try Task.checkCancellation()
            guard let id = pinnedModelID ?? selectedModelID else { throw TranscriptionError.noModelSelected }
            guard let model = models.first(where: { $0.id == id }) else { throw TranscriptionError.unknownModel(id: id) }
            // Goes by the model that runs: the selection can change while one loads.
            var options = options
            if options.detectsUnsupportedLanguage, let language = options.language,
               !model.selectableLanguages.contains(language) {
                options.language = nil
            }
            if let language = options.language, !model.supports(language: language) {
                throw TranscriptionError.unsupportedLanguage(language: language, modelName: model.name)
            }
            let transcriber: any Transcriber
            do {
                transcriber = try await self.transcriber(for: model)
            } catch is CancellationError where !Task.isCancelled && loaded != nil && loaded?.modelID != model.id {
                // A newer load took the slot. Let it start before retrying the pinned request.
                await lastOperation?.value
                continue
            }
            try Task.checkCancellation()
            guard (pinnedModelID ?? selectedModelID) == model.id, inMemory?.modelID == model.id else { continue }

            // From here to the end the model must stay in memory.
            transcriptionCount += 1
            idleTask?.cancel()
            running[model.id, default: 0] += 1
            defer { transcriptionEnded(on: model.id) }
            onModel(transcriber.model)
            return try await transcriber.transcribe(audio, options: options, onProgress: onProgress)
        }
    }

    private func transcriptionEnded(on id: SpeechModel.ID) {
        running[id, default: 1] -= 1
        if running[id] == 0 {
            running[id] = nil
            // Its last transcription: a model the user has moved on from can go.
            if let index = retiring.firstIndex(where: { $0.modelID == id }) {
                let model = retiring.remove(at: index)
                Task { await model.transcriber.unload() }
            }
        }
        transcriptionCount -= 1
        if transcriptionCount == 0 {
            idleWaiters.forEach { $0.resume() }
            idleWaiters = []
            scheduleIdleRelease()
        }
    }

    /// Returns once no transcription is running. Deleting a model waits for
    /// this, so its files never go from under a transcription.
    private func waitUntilIdle() async {
        while transcriptionCount > 0 {
            await withCheckedContinuation { idleWaiters.append($0) }
        }
    }

    /// Loads the selected model in the background, so the first transcription
    /// does not wait for it. Call at launch; choosing a model calls it too.
    ///
    /// A loaded model stays in memory until another one is chosen or it is
    /// deleted, so every transcription after the load starts at once. One
    /// marked `staysLoaded` stays even then, until it is deleted. With an
    /// `idleDuration`, models go once unused for that long; call this when a
    /// recording starts, to have the model back by the time it ends.
    func preloadSelectedModel() {
        guard let model = selectedModel else { return }
        scheduleIdleRelease()
        Task {
            // A failure is kept in `loadState`, and `transcribe` tries again.
            _ = try? await transcriber(for: model)
        }
    }

    /// Starts counting anew the time in which no model is used.
    private func scheduleIdleRelease() {
        idleTask?.cancel()
        guard let idleDuration, transcriptionCount == 0 else { return }
        idleTask = Task { [weak self] in
            guard (try? await Task.sleep(for: idleDuration)) != nil else { return }
            await self?.releaseIdleModels()
        }
    }

    /// Takes every model out of memory, also those kept for going back to.
    private func releaseIdleModels() async {
        // A load is under way for someone; its end starts the count again.
        guard transcriptionCount == 0, loadState != .loading else { return }
        for id in Array(resident.keys) { await evict(id) }
        // Put to use while the others were leaving.
        guard !Task.isCancelled, transcriptionCount == 0, loadState == .loaded else { return }
        await unloadModel()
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
            if let transcriber = resident.removeValue(forKey: id) {
                await transcriber.unload()
            }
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
                self.inMemory = nil
                if models.first(where: { $0.id == inMemory.modelID })?.staysLoaded == true {
                    // Keeps its memory, so that going back to it is instant.
                    resident[inMemory.modelID] = inMemory.transcriber
                } else if running[inMemory.modelID, default: 0] > 0 {
                    // Still transcribing: it finishes what it started, and
                    // goes then. The new model loads beside it meanwhile, so
                    // the next transcription does not wait for this one.
                    retiring.append(inMemory)
                } else {
                    // Any other model gives its memory back at once.
                    await inMemory.transcriber.unload()
                }
            }
            // Still in memory from when it was in use before.
            if let transcriber = resident.removeValue(forKey: model.id) {
                inMemory = (model.id, transcriber)
                return transcriber
            }
            // Chosen again while it was finishing a transcription: keep it.
            if let index = retiring.firstIndex(where: { $0.modelID == model.id }) {
                let model = retiring.remove(at: index)
                inMemory = model
                return model.transcriber
            }
            guard await engine.isInstalled(model) else {
                throw TranscriptionError.modelNotInstalled(name: model.name)
            }
            let loadStart = Date.now
            // The wait in line is over: the bar counts the load itself.
            if request == requestCount {
                loadEstimate?.startedAt = loadStart
            }
            let transcriber = try await engine.loadTranscriber(for: model)
            recordLoad(of: model, seconds: Date.now.timeIntervalSince(loadStart))
            inMemory = (model.id, transcriber)
            return transcriber
        }
        loaded = (model.id, task)
        lastOperation = Task { _ = await task.result }
        loadState = .loading
        let first = defaults.double(forKey: Self.loadSecondsKey(for: model.id, firstLoad: true))
        let cached = defaults.double(forKey: Self.loadSecondsKey(for: model.id, firstLoad: false))
        loadEstimate = LoadEstimate(
            startedAt: .now,
            isFirstLoad: !SpeechModelStorage.hasMarker(Self.loadedMarker, for: model),
            firstLoadSeconds: first > 0 ? first : Self.defaultFirstLoadSeconds,
            cachedLoadSeconds: cached > 0 ? cached : Self.defaultCachedLoadSeconds
        )

        do {
            let transcriber = try await task.value
            // Another model may have been chosen while this one was loading.
            if loaded?.task == task {
                loadState = .loaded
                scheduleIdleRelease()
            }
            return transcriber
        } catch {
            if loaded?.task == task {
                ErrorLog.record(error, in: "Model load")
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
        SpeechModelManager(engines: [WhisperKitEngine(), CohereEngine(), ParakeetEngine(), HaasEngine(), GigaAMEngine()])
    }
}
