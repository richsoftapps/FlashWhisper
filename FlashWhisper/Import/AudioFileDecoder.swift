//
//  AudioFileDecoder.swift
//  FlashWhisper
//

import AVFoundation

/// Reads the sound of an audio or video file as samples for transcription.
nonisolated enum AudioFileDecoder {
    enum DecoderError: LocalizedError {
        case fileNotFound
        case noAudioTrack
        case unreadable

        var errorDescription: String? {
            switch self {
            case .fileNotFound: String(localized: "This file could not be found.")
            case .noAudioTrack: String(localized: "This file has no audio track.")
            case .unreadable: String(localized: "This file could not be read.")
            }
        }
    }

    /// Decodes the first audio track of `url` to mono samples at
    /// `AudioSource.modelSampleRate`. Works for any audio or video container
    /// AVFoundation can open, without writing a temporary file.
    @concurrent
    static func samples(from url: URL) async throws -> [Float] {
        guard (try? url.checkResourceIsReachable()) == true else { throw DecoderError.fileNotFound }
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw DecoderError.noAudioTrack
        }
        let duration = (try? await asset.load(.duration).seconds) ?? 0

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: AudioSource.modelSampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw DecoderError.unreadable }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? DecoderError.unreadable }

        var samples: [Float] = []
        if duration.isFinite, duration > 0 {
            samples.reserveCapacity(Int(duration * AudioSource.modelSampleRate) + 4096)
        }
        while let buffer = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                throw CancellationError()
            }
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let byteCount = CMBlockBufferGetDataLength(block)
            let start = samples.count
            samples.append(contentsOf: repeatElement(0, count: byteCount / MemoryLayout<Float>.size))
            let status = samples.withUnsafeMutableBytes { bytes in
                CMBlockBufferCopyDataBytes(
                    block, atOffset: 0, dataLength: byteCount,
                    destination: bytes.baseAddress! + start * MemoryLayout<Float>.size
                )
            }
            guard status == kCMBlockBufferNoErr else { throw DecoderError.unreadable }
        }
        guard reader.status == .completed else { throw reader.error ?? DecoderError.unreadable }
        return samples
    }
}
