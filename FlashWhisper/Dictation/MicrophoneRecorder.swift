//
//  MicrophoneRecorder.swift
//  FlashWhisper
//

import AVFoundation

/// Records the default microphone into memory.
nonisolated final class MicrophoneRecorder: @unchecked Sendable {
    struct Recording: Sendable {
        var samples: [Float]
        var sampleRate: Double

        var duration: TimeInterval {
            sampleRate > 0 ? Double(samples.count) / sampleRate : 0
        }
    }

    enum RecorderError: LocalizedError {
        case noInputDevice

        var errorDescription: String? {
            String(localized: "No microphone is available.")
        }
    }

    private let engine = AVAudioEngine()
    // Guards `samples` and `sampleRate`: the tap runs on an audio thread.
    private let lock = NSLock()
    private var samples: [Float] = []
    private var sampleRate: Double = 0

    /// Starts recording.
    /// - Parameter onLevel: Called for each audio buffer with its RMS level
    ///   (0 is silence, speech is roughly 0.02–0.3), on an audio thread.
    func start(onLevel: @escaping @Sendable (Float) -> Void) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw RecorderError.noInputDevice
        }
        lock.withLock {
            samples.removeAll(keepingCapacity: true)
            sampleRate = format.sampleRate
        }

        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            // The first channel is enough for speech.
            guard let self, let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            let frames = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
            let sumOfSquares = frames.reduce(Float(0)) { $0 + $1 * $1 }
            self.lock.withLock { self.samples.append(contentsOf: frames) }
            onLevel((sumOfSquares / Float(frames.count)).squareRoot())
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
    }

    /// Stops recording and returns everything captured since `start`.
    func stop() -> Recording {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        return lock.withLock { Recording(samples: samples, sampleRate: sampleRate) }
    }
}
