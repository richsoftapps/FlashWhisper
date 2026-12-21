//
//  MicrophoneRecorder.swift
//  FlashWhisper
//

import AVFoundation
import CoreAudio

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

    // A new engine per recording: a reused one keeps the format of the device
    // it first saw, and a tap in that stale format raises an exception once
    // the microphone (or its sample rate, as with AirPods) has changed.
    private var engine: AVAudioEngine?
    // Guards `samples` and `sampleRate`: the tap runs on an audio thread.
    private let lock = NSLock()
    private var samples: [Float] = []
    private var sampleRate: Double = 0

    /// Starts recording.
    /// - Parameters:
    ///   - onLevel: Called for each audio buffer with its RMS level (0 is
    ///     silence, speech is roughly 0.02–0.3), on an audio thread.
    ///   - device: The microphone to record from, or `nil` for the one the
    ///     engine already has.
    func start(device: AudioDeviceID? = nil, onLevel: @escaping @Sendable (Float) -> Void) throws {
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        // Setting the device can reconfigure the engine. Leave the current
        // input alone when it already matches the selected microphone.
        if let device, input.auAudioUnit.deviceID != device {
            try? input.auAudioUnit.setDeviceID(device)
        }
        // The hardware side of the node, which is what a tap has to match;
        // the output side can lag behind a device change.
        let format = input.inputFormat(forBus: 0)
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
            self.lock.withLock {
                self.samples.append(contentsOf: frames)
                // What was actually delivered, whatever was asked for.
                self.sampleRate = buffer.format.sampleRate
            }
            onLevel((sumOfSquares / Float(frames.count)).squareRoot())
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        self.engine = engine
    }

    /// Stops recording and returns everything captured since `start`.
    func stop() -> Recording {
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        return lock.withLock { Recording(samples: samples, sampleRate: sampleRate) }
    }
}
