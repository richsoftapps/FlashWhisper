//
//  ImportedAudioStore.swift
//  FlashWhisper
//

import AVFoundation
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

    /// Location of a stored file that is still on disk. The audio of an old
    /// meeting can be gone while its name stays: see `RecordingCleaner`.
    static func existingURL(forFileNamed name: String) -> URL? {
        guard let url = url(forFileNamed: name),
              FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
        return url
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
        try? FileManager.default.removeItem(at: speakingURL(for: url))
        try? FileManager.default.removeItem(at: waveformURL(for: url))
    }

    // MARK: Waveform

    /// How many bars a stored waveform has.
    static let waveformBarCount = 600

    /// The loudness of the audio stored under `name`, for drawing it: the
    /// loudest moment of each of `waveformBarCount` equal stretches, one byte
    /// each, scaled so that the loudest is full height. Worked out from the
    /// audio the first time and kept beside it. Empty if it cannot be read.
    @concurrent
    static func waveform(forFileNamed name: String) async -> Data {
        guard let url = url(forFileNamed: name) else { return Data() }
        let kept = waveformURL(for: url)
        if let data = try? Data(contentsOf: kept), data.count == waveformBarCount {
            return data
        }
        guard let file = try? AVAudioFile(forReading: url), file.length > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 65536) else {
            return Data()
        }
        let length = Int(file.length)
        var peaks = [Float](repeating: 0, count: waveformBarCount)
        var position = 0
        while position < length, !Task.isCancelled {
            guard (try? file.read(into: buffer)) != nil, buffer.frameLength > 0,
                  let channel = buffer.floatChannelData?[0] else { break }
            // The first channel is enough for speech.
            for frame in 0..<Int(buffer.frameLength) {
                let bar = min((position + frame) * waveformBarCount / length, waveformBarCount - 1)
                peaks[bar] = max(peaks[bar], abs(channel[frame]))
            }
            position += Int(buffer.frameLength)
        }
        guard !Task.isCancelled else { return Data() }
        // Near silence stays low instead of being blown up.
        let loudest = max(peaks.max() ?? 0, 0.05)
        // Speech is mostly quiet; the square root keeps it visible.
        let data = Data(peaks.map { UInt8((min($0 / loudest, 1).squareRoot() * 255).rounded()) })
        try? data.write(to: kept, options: .atomic)
        return data
    }

    private static func waveformURL(for audio: URL) -> URL {
        audio.appendingPathExtension("waveform")
    }

    // MARK: Meetings

    /// What the name of a recorded meeting's audio starts with. It is how a
    /// meeting is told from a file that was imported.
    static let meetingPrefix = "meeting-"

    /// Keeps the audio of a recorded meeting, and beside it the note of when
    /// the microphone was the one talking.
    /// - Returns: The stored file's name inside `directory`.
    @concurrent
    static func storeMeeting(_ source: URL, speaking: Data) async throws -> String {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = meetingPrefix + UUID().uuidString + "." + source.pathExtension
        let stored = directory.appending(path: name)
        try FileManager.default.copyItem(at: source, to: stored)
        try? speaking.write(to: speakingURL(for: stored), options: .atomic)
        return name
    }

    /// When the microphone was talking in the meeting stored under `name`:
    /// see `MeetingMixer.Mix.speaking`. `nil` for anything but a meeting.
    static func speaking(forFileNamed name: String) -> Data? {
        guard name.hasPrefix(meetingPrefix), let url = url(forFileNamed: name) else { return nil }
        return try? Data(contentsOf: speakingURL(for: url))
    }

    private static func speakingURL(for audio: URL) -> URL {
        audio.appendingPathExtension("speaking")
    }
}
