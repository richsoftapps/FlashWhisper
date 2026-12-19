//
//  MicrophoneLevelMonitor.swift
//  FlashWhisper
//

import AVFoundation
import CoreAudio
import Observation

/// Listens to a microphone only to show how loud it is. Nothing is kept.
@Observable
final class MicrophoneLevelMonitor {
    /// From 0 (silence) to 1 (as loud as the microphone goes).
    private(set) var level: Float = 0

    @ObservationIgnored private var engine: AVAudioEngine?

    /// Quietest level drawn, in decibels below full scale.
    private nonisolated static let floor: Float = -50

    /// Starts listening to `device`, or to the system's microphone if `nil`.
    /// Does nothing without microphone access: asking for it is onboarding's job.
    func start(device: AudioDeviceID?) {
        stop()
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        if let device {
            try? input.auAudioUnit.setDeviceID(device)
        }
        let format = input.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            let frames = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
            let rms = (frames.reduce(Float(0)) { $0 + $1 * $1 } / Float(frames.count)).squareRoot()
            let decibels = 20 * log10(max(rms, 1e-6))
            let value = min(max((decibels - Self.floor) / -Self.floor, 0), 1)
            Task { @MainActor [weak self] in
                guard let self, self.engine != nil else { return }
                // Rises at once and falls slowly, like a level meter.
                self.level = max(value, self.level * 0.85)
            }
        }
        engine.prepare()
        do {
            try engine.start()
            self.engine = engine
        } catch {
            input.removeTap(onBus: 0)
        }
    }

    func stop() {
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        level = 0
    }
}
