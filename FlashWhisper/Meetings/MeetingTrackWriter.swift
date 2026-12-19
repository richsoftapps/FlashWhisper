//
//  MeetingTrackWriter.swift
//  FlashWhisper
//

import AVFoundation

/// Writes one side of a meeting, the microphone or the Mac's sound, to disk
/// as it arrives, so that an hour of it never sits in memory and what was
/// recorded survives the app quitting.
///
/// Whatever format comes in is brought to `MeetingAudio.format` first. Call
/// `append` from one thread at a time.
nonisolated final class MeetingTrackWriter {
    let url: URL
    /// Host time of the first audio written, or `nil` before any. The two
    /// tracks of a meeting are lined up by it.
    private(set) var startHostTime: UInt64?

    /// Receives what is written, as it is written, in `MeetingAudio.format`.
    /// The samples are only valid during the call.
    var onSamples: ((UnsafeBufferPointer<Float>) -> Void)?

    private let file: AVAudioFile
    private var converter: AVAudioConverter?
    /// Host time at which the next audio is due, if none is missing.
    private var expectedHostTime: UInt64?

    init(url: URL) throws {
        self.url = url
        file = try AVAudioFile(
            forWriting: url, settings: MeetingAudio.trackSettings, commonFormat: .pcmFormatFloat32, interleaved: false
        )
    }

    /// - Returns: The RMS level of what was given, from 0, for a meter.
    @discardableResult
    func append(_ buffer: AVAudioPCMBuffer, hostTime: UInt64) -> Float {
        guard buffer.frameLength > 0 else { return 0 }
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: MeetingAudio.format)
        }
        guard let converter else { return 0 }
        let ratio = MeetingAudio.format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
        guard let converted = AVAudioPCMBuffer(pcmFormat: MeetingAudio.format, frameCapacity: capacity) else { return 0 }
        // One buffer in per call: the converter keeps what it needs of it for
        // the next one.
        var isGiven = false
        var error: NSError?
        converter.convert(to: converted, error: &error) { _, status in
            if isGiven {
                status.pointee = .noDataNow
                return nil
            }
            isGiven = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, converted.frameLength > 0, let samples = converted.floatChannelData?[0] else { return 0 }
        if startHostTime == nil {
            startHostTime = hostTime
        }
        // A device that was swapped or stalled leaves a hole. It is filled
        // with silence, or everything after it would be early against the
        // other track.
        if let expectedHostTime, hostTime > expectedHostTime {
            let missing = HostClock.seconds(hostTime - expectedHostTime)
            if missing > 0.15, missing < 3600 {
                writeSilence(missing)
            }
        }
        expectedHostTime = hostTime + HostClock.ticks(Double(buffer.frameLength) / buffer.format.sampleRate)
        try? file.write(from: converted)
        let frames = UnsafeBufferPointer(start: samples, count: Int(converted.frameLength))
        onSamples?(frames)
        return (frames.reduce(Float(0)) { $0 + $1 * $1 } / Float(frames.count)).squareRoot()
    }

    /// Forgets when the next audio was due: the time until then was a pause,
    /// not a hole.
    func resumeTimeline() {
        expectedHostTime = nil
    }

    private func writeSilence(_ seconds: TimeInterval) {
        var remaining = Int(seconds * MeetingAudio.sampleRate)
        let chunk = AVAudioFrameCount(MeetingAudio.sampleRate)
        guard let silence = AVAudioPCMBuffer(pcmFormat: MeetingAudio.format, frameCapacity: chunk) else { return }
        // A new buffer's samples are zero.
        while remaining > 0 {
            silence.frameLength = min(chunk, AVAudioFrameCount(remaining))
            try? file.write(from: silence)
            remaining -= Int(silence.frameLength)
        }
    }
}

/// The clock audio is stamped with.
nonisolated enum HostClock {
    private static let timebase: mach_timebase_info_data_t = {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return timebase
    }()

    static func seconds(_ ticks: UInt64) -> TimeInterval {
        Double(ticks) * Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
    }

    static func ticks(_ seconds: TimeInterval) -> UInt64 {
        UInt64(max(seconds, 0) * 1_000_000_000 * Double(timebase.denom) / Double(timebase.numer))
    }
}

/// The format a meeting is kept in while it is recorded, and at the end.
nonisolated enum MeetingAudio {
    /// Plenty for speech, and a third of the size of 48 kHz stereo.
    static let sampleRate: Double = 24_000
    /// What the tracks are worked on in: mono 32-bit float.
    static let format = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false
    )!

    /// A track on disk while recording: uncompressed, which can be read back
    /// however the recording ended.
    static let trackSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: sampleRate,
        AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false,
    ]

    /// The finished meeting: AAC, about 22 MB an hour.
    static let finishedSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: sampleRate,
        AVNumberOfChannelsKey: 1,
        AVEncoderBitRateKey: 48_000,
    ]
}
