//
//  MicrophoneRecorder.swift
//  FlashWhisper
//

import Accelerate
import AVFoundation
import CoreAudio

/// Records the selected microphone into memory.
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

    private struct Input {
        let engine: AVAudioEngine
        let device: AudioDeviceID
        let format: AVAudioFormat
    }

    private var active: Input?
    private var fallback: MicrophoneInputQueue?
    @MainActor private var stopped: (input: Input, id: UUID)?
    // The tap writes on an audio thread. A late callback from an old tap
    // must never append to a new recording.
    private let lock = NSLock()
    private var tapID: UUID?
    private var samples: [Float] = []
    private var sampleRate: Double = 0
    private var metered = 0

    @MainActor func start(device: AudioDeviceID? = nil) throws {
        stopInput()
        lock.withLock {
            samples = []
            metered = 0
            sampleRate = 0
        }
        // Reuse only a stopped graph. A device or format change (e.g. AirPods)
        // requires a fresh engine, since a tap in a stale format can crash.
        let cached = stopped?.input
        stopped = nil
        if let cached, cached.device == device,
           cached.engine.inputNode.auAudioUnit.deviceID == device,
           cached.engine.inputNode.inputFormat(forBus: 0) == cached.format,
           AudioDevices.sampleRate(of: cached.device) == cached.format.sampleRate {
            do {
                try startEngine(cached.engine, device: device)
                return
            } catch {
                // The device may have reconfigured while the engine was stopped.
            }
        }
        try startEngine(AVAudioEngine(), device: device)
    }

    private func startEngine(_ engine: AVAudioEngine, device: AudioDeviceID?) throws {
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
            self.append(frames, rate: buffer.format.sampleRate, id: id)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            lock.withLock { tapID = nil }
            engine.stop()
            input.removeTap(onBus: 0)
            throw error
        }
        active = Input(engine: engine, device: device ?? input.auAudioUnit.deviceID, format: format)
    }

    @discardableResult
    private func append(_ frames: UnsafeBufferPointer<Float>, rate: Double, id: UUID) -> Bool {
        lock.withLock {
            guard tapID == id, samples.isEmpty || sampleRate == rate else { return false }
            samples.append(contentsOf: frames)
            sampleRate = rate
            return true
        }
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
    @MainActor func restartIfStalled() throws -> Bool {
        guard let device = active?.device, device != kAudioObjectUnknown,
              AudioDevices.isMuted(device, .input) != true else { return false }
        let rate = lock.withLock { () -> Double? in
            // A new buffer may have arrived since the last meter reading.
            guard metered == samples.count else { return nil }
            tapID = nil
            return sampleRate > 0 ? sampleRate : active?.format.sampleRate
        }
        guard let rate else { return false }
        stopInput()
        // Rebuilding the same engine can repeat the same startup failure.
        // Bypass its graph and bind the queue to the original microphone.
        if let uid = AudioDevices.uid(of: device) {
            let id = UUID()
            lock.withLock { tapID = id }
            do {
                fallback = try MicrophoneInputQueue(uid: uid, sampleRate: rate) { [weak self] frames in
                    self?.append(frames, rate: rate, id: id) ?? false
                }
                return true
            } catch {
                lock.withLock { tapID = nil }
                ErrorLog.record(error, in: "Dictation input queue")
            }
        }
        try startEngine(AVAudioEngine(), device: device)
        return true
    }

    /// Stops recording and returns everything captured since `start`.
    @MainActor func stop() -> Recording {
        let input = active
        stopInput()
        if let input {
            // Release the hardware and remove the tap immediately. Keep only
            // the stopped engine briefly for back-to-back presses.
            let id = UUID()
            stopped = (input, id)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                if self?.stopped?.id == id { self?.stopped = nil }
            }
        }
        return lock.withLock {
            defer { samples = []; metered = 0 }
            return Recording(samples: samples, sampleRate: sampleRate)
        }
    }

    private func stopInput() {
        lock.withLock { tapID = nil }
        fallback = nil
        if let engine = active?.engine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        active = nil
    }
}
