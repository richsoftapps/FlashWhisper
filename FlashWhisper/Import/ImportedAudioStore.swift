//
//  ImportedAudioStore.swift
//  FlashWhisper
//

import Foundation

/// The folder that keeps the audio of every imported file.
nonisolated enum ImportedAudioStore {
    static var directory: URL {
        URL.applicationSupportDirectory
            .appending(path: Bundle.main.bundleIdentifier ?? "FlashWhisper", directoryHint: .isDirectory)
            .appending(path: "Imports", directoryHint: .isDirectory)
    }

    /// Location of a stored file, or `nil` if the name is empty.
    static func url(forFileNamed name: String) -> URL? {
        name.isEmpty ? nil : directory.appending(path: name)
    }

    /// Keeps the audio of `source`: a video's audio track is extracted to M4A,
    /// an audio file is copied unchanged.
    /// - Returns: The stored file's name inside `directory`.
    @concurrent
    static func store(_ source: URL) async throws -> String {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let id = UUID().uuidString
        if VideoAudioExtractor.isVideo(source) {
            let name = id + ".m4a"
            try await VideoAudioExtractor.extractAudio(from: source, to: directory.appending(path: name))
            return name
        }
        let name = source.pathExtension.isEmpty ? id : id + "." + source.pathExtension
        try FileManager.default.copyItem(at: source, to: directory.appending(path: name))
        return name
    }

    static func delete(fileNamed name: String) {
        guard let url = url(forFileNamed: name) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
