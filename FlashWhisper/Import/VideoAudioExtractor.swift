//
//  VideoAudioExtractor.swift
//  FlashWhisper
//

@preconcurrency import AVFoundation
import UniformTypeIdentifiers

/// Saves the sound of a video as an M4A file.
nonisolated enum VideoAudioExtractor {
    static func isVideo(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) == true
    }

    /// Writes the first audio track of `source` to `destination` as M4A.
    ///
    /// AAC audio is copied as it is, which is fast and lossless. Anything else,
    /// and AAC that cannot be copied, is re-encoded to AAC.
    @concurrent
    static func extractAudio(from source: URL, to destination: URL) async throws {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw AudioFileDecoder.DecoderError.noAudioTrack
        }
        let formats = try await track.load(.formatDescriptions)

        // Only plain AAC-LC in a single format: other AAC variants can end up
        // in a file that will not open, and a track that changes format
        // part-way cannot be appended against one format hint.
        if formats.count == 1, CMFormatDescriptionGetMediaSubType(formats[0]) == kAudioFormatMPEG4AAC {
            do {
                try await write(asset: asset, track: track, to: destination, copying: formats[0])
                return
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try? FileManager.default.removeItem(at: destination)
            }
        }
        try await write(asset: asset, track: track, to: destination, copying: nil, sourceFormat: formats.first)
    }

    /// - Parameter copying: The track's format to copy samples untouched, or
    ///   `nil` to decode and re-encode them.
    private static func write(
        asset: AVURLAsset,
        track: AVAssetTrack,
        to destination: URL,
        copying passthroughFormat: CMFormatDescription?,
        sourceFormat: CMFormatDescription? = nil
    ) async throws {
        var readerSettings: [String: Any]?
        var writerSettings: [String: Any]?
        if passthroughFormat == nil {
            let source = sourceFormat.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
            // The AAC encoder takes mono or stereo at up to 48 kHz.
            let sampleRate = min(max(source?.mSampleRate ?? 44_100, 8_000), 48_000)
            let channels = min(max(Int(source?.mChannelsPerFrame ?? 2), 1), 2)
            readerSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: channels,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ]
            writerSettings = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: channels,
            ]
        }

        let reader = try AVAssetReader(asset: asset)
        // `nonisolated(unsafe)`: AVFoundation drives these two from its own
        // queue, one callback at a time.
        nonisolated(unsafe) let output = AVAssetReaderTrackOutput(track: track, outputSettings: readerSettings)
        output.alwaysCopiesSampleData = false
        let writer = try AVAssetWriter(outputURL: destination, fileType: .m4a)
        nonisolated(unsafe) let input = AVAssetWriterInput(
            mediaType: .audio, outputSettings: writerSettings, sourceFormatHint: passthroughFormat
        )
        input.expectsMediaDataInRealTime = false
        guard reader.canAdd(output), writer.canAdd(input) else { throw AudioFileDecoder.DecoderError.unreadable }
        reader.add(output)
        writer.add(input)

        // Appending after a failed start raises an Objective-C exception.
        guard writer.startWriting() else { throw writer.error ?? AudioFileDecoder.DecoderError.unreadable }
        guard reader.startReading() else {
            writer.cancelWriting()
            throw reader.error ?? AudioFileDecoder.DecoderError.unreadable
        }
        writer.startSession(atSourceTime: .zero)

        let cancelled = Flag()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let finished = Flag()
                // A queue without a QoS can land on efficiency cores, which
                // makes re-encoding slow.
                let queue = DispatchQueue(label: "FlashWhisper.audio-extraction", qos: .userInitiated)
                input.requestMediaDataWhenReady(on: queue) {
                    while input.isReadyForMoreMediaData {
                        if !cancelled.isSet, let buffer = output.copyNextSampleBuffer(), input.append(buffer) {
                            continue
                        }
                        input.markAsFinished()
                        // The callback can fire again; resume only once.
                        if finished.set() { continuation.resume() }
                        return
                    }
                }
            }
        } onCancel: {
            _ = cancelled.set()
        }

        if cancelled.isSet {
            reader.cancelReading()
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: destination)
            throw CancellationError()
        }
        if writer.status == .writing {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let finished = Flag()
                writer.finishWriting {
                    if finished.set() { continuation.resume() }
                }
            }
        }
        guard reader.status == .completed, writer.status == .completed else {
            try? FileManager.default.removeItem(at: destination)
            throw writer.error ?? reader.error ?? AudioFileDecoder.DecoderError.unreadable
        }
    }

    /// A flag that can be raised once, from any thread.
    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false

        var isSet: Bool { lock.withLock { value } }

        /// - Returns: `true` if this call raised the flag.
        func set() -> Bool {
            lock.withLock {
                defer { value = true }
                return !value
            }
        }
    }
}
