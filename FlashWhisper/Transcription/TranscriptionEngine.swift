//
//  TranscriptionEngine.swift
//  FlashWhisper
//

import Foundation

/// A speech-to-text backend, such as WhisperKit or Apple's speech framework.
///
/// An engine knows which models it offers, how to fetch and remove them, and
/// how to load one into memory. To support a new backend, add one conforming
/// type and pass it to `SpeechModelManager`; nothing else in the app changes.
///
/// Conforming types should be actors, or mark their heavy methods
/// `@concurrent`: in this project a plain `nonisolated async` method runs on
/// its caller's actor, which here is the main actor.
nonisolated protocol TranscriptionEngine: Sendable {
    /// Stable identifier, matched against `SpeechModel.engineID`.
    var id: String { get }
    /// Engine name shown in the model list.
    var displayName: String { get }
    /// Every model this engine can run, installed or not.
    var models: [SpeechModel] { get }

    /// Whether the model's files are complete on disk.
    func isInstalled(_ model: SpeechModel) async -> Bool

    /// Downloads the model's files. Returns once they are complete on disk.
    ///
    /// Must stop and throw when the calling task is cancelled. The caller then
    /// calls `delete(_:)` to clear whatever was already written.
    /// - Parameter onProgress: Called with a fraction from 0 to 1, on any thread.
    func download(_ model: SpeechModel, onProgress: @escaping @Sendable (Double) -> Void) async throws

    /// Removes the model's files, including a partial download. Does nothing
    /// if there are none.
    func delete(_ model: SpeechModel) async throws

    /// Loads an installed model into memory, ready to transcribe.
    func loadTranscriber(for model: SpeechModel) async throws -> any Transcriber

    /// Called once, right after a download. Does whatever would otherwise make
    /// the first load slow, so that the wait is part of installing the model.
    func prepare(_ model: SpeechModel) async throws
}

nonisolated extension TranscriptionEngine {
    /// Loads the model and lets go of it again. The first load of a Core ML
    /// model on a Mac takes many times longer than later ones, because the
    /// system compiles it for the Mac's hardware and keeps the result.
    func prepare(_ model: SpeechModel) async throws {
        try await loadTranscriber(for: model).unload()
    }
}

/// A model loaded in memory.
nonisolated protocol Transcriber: Sendable {
    var model: SpeechModel { get }

    /// - Parameter onProgress: Called on any thread as the transcript grows.
    ///   The first call, with a fraction of 0, marks the moment the audio is
    ///   decoded and the model starts working on it.
    func transcribe(
        _ audio: AudioSource,
        options: TranscriptionOptions,
        onProgress: @escaping @Sendable (TranscriptionUpdate) -> Void
    ) async throws -> Transcript

    /// Frees the model's memory. The transcriber is not used again afterwards.
    func unload() async
}

nonisolated enum SpeechModelStorage {
    /// Name of the file that marks a finished download. It holds the path of
    /// the folder with the model files, relative to the model's directory.
    private static let markerName = ".installed"

    /// Folder for one model's files:
    /// `~/Library/Application Support/<bundle id>/Models/<model id>/`.
    static func directory(for model: SpeechModel) -> URL {
        URL.applicationSupportDirectory
            .appending(path: Bundle.main.bundleIdentifier ?? "FlashWhisper", directoryHint: .isDirectory)
            .appending(path: "Models", directoryHint: .isDirectory)
            .appending(path: model.id, directoryHint: .isDirectory)
    }

    /// Records that `folder`, somewhere inside the model's directory, holds a
    /// complete download. Engines call this last, so an interrupted download
    /// never counts as installed.
    static func markInstalled(_ model: SpeechModel, folder: URL) throws {
        let root = directory(for: model).standardizedFileURL.path(percentEncoded: false)
        let path = folder.standardizedFileURL.path(percentEncoded: false)
        let relative = path.hasPrefix(root) ? String(path.dropFirst(root.count)) : ""
        try Data(relative.utf8).write(to: directory(for: model).appending(path: markerName))
    }

    /// The folder with the model's files, or `nil` if it is not fully downloaded.
    static func installedFolder(of model: SpeechModel) -> URL? {
        let directory = directory(for: model)
        guard let data = try? Data(contentsOf: directory.appending(path: markerName)) else { return nil }
        let folder = directory.appending(path: String(decoding: data, as: UTF8.self), directoryHint: .isDirectory)
        return FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) ? folder : nil
    }

    /// Whether `marker` was left in the model's directory by this version of
    /// macOS. Engines use it for work that is needed once per install and
    /// again after a system update, such as letting Core ML specialize a
    /// model for the Mac's hardware.
    static func hasMarker(_ marker: String, for model: SpeechModel) -> Bool {
        let data = try? Data(contentsOf: directory(for: model).appending(path: marker))
        return data.map { String(decoding: $0, as: UTF8.self) } == ProcessInfo.processInfo.operatingSystemVersionString
    }

    static func setMarker(_ marker: String, for model: SpeechModel) {
        try? Data(ProcessInfo.processInfo.operatingSystemVersionString.utf8)
            .write(to: directory(for: model).appending(path: marker))
    }

    /// Deletes everything downloaded for the model. Does nothing if there is nothing.
    static func remove(_ model: SpeechModel) throws {
        let directory = directory(for: model)
        guard FileManager.default.fileExists(atPath: directory.path(percentEncoded: false)) else { return }
        try FileManager.default.removeItem(at: directory)
    }
}
