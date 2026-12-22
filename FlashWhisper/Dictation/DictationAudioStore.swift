//
//  DictationAudioStore.swift
//  FlashWhisper
//

import Accelerate
import AVFoundation
import SwiftData

/// The folder that keeps the recording of every dictation, and the small
/// picture of each recording's loudness that is drawn as its waveform.
nonisolated enum DictationAudioStore {
    /// How many bars a stored waveform has.
    static let waveformBarCount = 160

    static var directory: URL {
        URL.applicationSupportDirectory
            .appending(path: Bundle.main.bundleIdentifier ?? "FlashWhisper", directoryHint: .isDirectory)
            .appending(path: "Dictations", directoryHint: .isDirectory)
    }

    /// Location of a stored recording, or `nil` if the name is empty.
    static func url(forFileNamed name: String) -> URL? {
        name.isEmpty ? nil : directory.appending(path: name)
    }

    /// Writes mono samples as an AAC file, which takes 10 to 20 KB a second.
    /// - Returns: The stored file's name inside `directory`.
    @concurrent
    static func store(_ samples: [Float], sampleRate: Double) async throws -> String {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = UUID().uuidString + ".m4a"
        let url = directory.appending(path: name)
        do {
            try write(samples, sampleRate: sampleRate, to: url)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        return name
    }

    static func delete(fileNamed name: String) {
        guard let url = url(forFileNamed: name) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// The loudest moment of each of `waveformBarCount` equal stretches of
    /// the recording, one byte each, scaled so that the loudest is full height.
    static func waveform(of samples: [Float]) -> Data {
        guard !samples.isEmpty else { return Data() }
        let count = min(waveformBarCount, samples.count)
        let peaks = samples.withUnsafeBufferPointer { buffer in
            (0..<count).map { bar -> Float in
                let start = bar * buffer.count / count
                let end = max(start + 1, (bar + 1) * buffer.count / count)
                var peak: Float = 0
                vDSP_maxmgv(buffer.baseAddress! + start, 1, &peak, vDSP_Length(end - start))
                return peak
            }
        }
        // A recording of near silence stays low instead of being blown up.
        let loudest = max(peaks.max() ?? 0, 0.05)
        // Speech is mostly quiet; the square root keeps it visible.
        return Data(peaks.map { UInt8((($0 / loudest).squareRoot() * 255).rounded()) })
    }

    private static func write(_ samples: [Float], sampleRate: Double, to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            // No bit rate: the encoder picks one that suits the sample rate,
            // and refuses one that does not, as 64 kbps at 16 kHz.
        ]
        // The file is finished when `file` goes out of scope, at the end of
        // this function.
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(samples.count)
        ), let channel = buffer.floatChannelData?[0] else {
            throw CocoaError(.fileWriteUnknown)
        }
        samples.withUnsafeBufferPointer { source in
            channel.update(from: source.baseAddress!, count: samples.count)
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        try file.write(from: buffer)
    }
}

extension Dictation {
    /// Deletes the dictation and its recording.
    func delete() {
        DictationAudioStore.delete(fileNamed: audioFileName)
        modelContext?.delete(self)
    }
}
