//
//  MicrophoneRecorder.swift
//  FlashWhisper
//

import Accelerate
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
    // The tap writes on an audio thread. A late callback from an old tap
    // must never append to a new recording.
    private let lock = NSLock()
    private var tapID: UUID?
    private var samples: [Float] = []
    private var sampleRate: Double = 0
    private var metered = 0

    func start(device: AudioDeviceID? = nil) throws {
        stopEngine()
        lock.withLock {
            samples.removeAll(keepingCapacity: true)
            metered = 0
            sampleRate = 0
        }
        try startEngine(device: device)
    }

    private func startEngine(device: AudioDeviceID?) throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        // Setting the device can reconfigure the engine. Leave the current
        // input alone when it already matches the selected microphone.
        if let device, input.auAudioUnit.deviceID != device {
            try input.auAudioUnit.setDeviceID(device)
        }
        // The hardware side of the node, which is what a tap has to match;
        // the output side can lag behind a device change.
        let format = input.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw RecorderError.noInputDevice
        }
        let id = UUID()
        lock.withLock { tapID = id }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            // The first channel is enough for speech.
            guard let self, let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            let frames = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
            self.lock.withLock {
                guard self.tapID == id else { return }
                // A restart must not mix two sample rates in the same file.
                let rate = buffer.format.sampleRate
                guard self.samples.isEmpty || self.sampleRate == rate else { return }
                self.samples.append(contentsOf: frames)
                self.sampleRate = rate
            }
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            lock.withLock { tapID = nil }
            input.removeTap(onBus: 0)
            throw error
        }
        self.engine = engine
    }

    /// Read the same samples that will be transcribed. One tap callback can
    /// contain 100 ms or more, so split it into several visible bars.
    func takeLevels(limit: Int) -> [Float] {
        lock.withLock {
            guard samples.count > metered else { return [] }
            let step = max(1, Int(sampleRate * 0.025))
            let first = max(metered, samples.count - limit * step)
            metered = samples.count
            return samples.withUnsafeBufferPointer { buffer in
                guard let base = buffer.baseAddress else { return [] }
                return stride(from: first, to: buffer.count, by: step).map { offset in
                    var rms: Float = 0
                    vDSP_rmsqv(base + offset, 1, &rms, vDSP_Length(min(step, buffer.count - offset)))
                    return rms
                }
            }
        }
    }

    /// Retry the same input without throwing away the audio already captured.
    /// Return false to read a newly arrived buffer before deciding to retry.
    func restartIfStalled() throws -> Bool {
        guard let device = engine?.inputNode.auAudioUnit.deviceID, device != kAudioObjectUnknown,
              AudioDevices.isMuted(device, .input) != true else { return true }
        let stalled = lock.withLock {
            // A new buffer may have arrived since the last meter reading.
            guard metered == samples.count else { return false }
            tapID = nil
            return true
        }
        guard stalled else { return false }
        stopEngine()
        try startEngine(device: device)
        return true
    }

    /// Stops recording and returns everything captured since `start`.
    func stop() -> Recording {
        stopEngine()
        return lock.withLock { Recording(samples: samples, sampleRate: sampleRate) }
    }

    private func stopEngine() {
        lock.withLock { tapID = nil }
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
    }
}
