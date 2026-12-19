//
//  MeetingMixer.swift
//  FlashWhisper
//

import AVFoundation

/// Puts the two tracks of a recorded meeting together into the one file that
/// is kept and transcribed, and notes when it was the microphone talking.
nonisolated enum MeetingMixer {
    struct Mix: Sendable {
        /// Length of the finished audio, in seconds.
        let duration: TimeInterval
        /// One byte per `MeetingSpeaking.frameSeconds` of audio: 1 where the
        /// voice came from the microphone and not from the Mac.
        let speaking: Data
    }

    /// - Parameters:
    ///   - microphone: The microphone's track, if there is one.
    ///   - system: The track of the Mac's sound, if there is one.
    ///   - microphoneDelay: Seconds by which the microphone's track starts
    ///     after the Mac's. Negative if it starts first.
    @concurrent
    static func mix(microphone: URL?, system: URL?, microphoneDelay: TimeInterval, to output: URL) async throws -> Mix {
        // A track that was never written to, or cannot be read, is left out.
        let microphoneFile = microphone.flatMap { try? AVAudioFile(forReading: $0) }.flatMap { $0.length > 0 ? $0 : nil }
        let systemFile = system.flatMap { try? AVAudioFile(forReading: $0) }.flatMap { $0.length > 0 ? $0 : nil }
        guard microphoneFile != nil || systemFile != nil else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let delay = Int((microphoneDelay * MeetingAudio.sampleRate).rounded())
        // Frames of silence before each track, so that both start together.
        let microphoneLead = max(delay, 0)
        let systemLead = max(-delay, 0)
        let total = max(
            microphoneFile.map { Int($0.length) + microphoneLead } ?? 0,
            systemFile.map { Int($0.length) + systemLead } ?? 0
        )

        let outputFile = try AVAudioFile(
            forWriting: output, settings: MeetingAudio.finishedSettings, commonFormat: .pcmFormatFloat32, interleaved: false
        )
        let chunk = Int(MeetingAudio.sampleRate)
        let frame = Int(MeetingAudio.sampleRate * MeetingSpeaking.frameSeconds)
        guard let mixed = AVAudioPCMBuffer(pcmFormat: MeetingAudio.format, frameCapacity: AVAudioFrameCount(chunk)),
              let scratch = AVAudioPCMBuffer(pcmFormat: MeetingAudio.format, frameCapacity: AVAudioFrameCount(chunk)) else {
            throw CocoaError(.fileWriteUnknown)
        }
        var microphoneSamples = [Float](repeating: 0, count: chunk)
        var systemSamples = [Float](repeating: 0, count: chunk)
        var speaking = Data(capacity: total / frame + 1)

        var position = 0
        while position < total {
            try Task.checkCancellation()
            let count = min(chunk, total - position)
            try read(microphoneFile, lead: microphoneLead, at: position, count: count, into: &microphoneSamples, scratch: scratch)
            try read(systemFile, lead: systemLead, at: position, count: count, into: &systemSamples, scratch: scratch)

            var start = 0
            while start < count {
                let end = min(start + frame, count)
                let mine = rms(microphoneSamples[start..<end])
                let theirs = rms(systemSamples[start..<end])
                speaking.append(MeetingSpeaking.isMicrophone(microphone: mine, system: theirs) ? 1 : 0)
                start = end
            }

            mixed.frameLength = AVAudioFrameCount(count)
            let out = mixed.floatChannelData![0]
            for index in 0..<count {
                out[index] = min(max(microphoneSamples[index] + systemSamples[index], -1), 1)
            }
            try outputFile.write(from: mixed)
            position += count
        }
        return Mix(duration: Double(total) / MeetingAudio.sampleRate, speaking: speaking)
    }

    /// Fills `samples` with `count` frames of `file` from `position` in the
    /// finished audio, with silence where the track has nothing.
    private static func read(
        _ file: AVAudioFile?, lead: Int, at position: Int, count: Int, into samples: inout [Float], scratch: AVAudioPCMBuffer
    ) throws {
        for index in 0..<count { samples[index] = 0 }
        guard let file else { return }
        let first = max(position - lead, 0)
        let skipped = max(lead - position, 0)
        let wanted = min(count - skipped, Int(file.length) - first)
        guard wanted > 0 else { return }
        file.framePosition = AVAudioFramePosition(first)
        scratch.frameLength = 0
        try file.read(into: scratch, frameCount: AVAudioFrameCount(wanted))
        guard let source = scratch.floatChannelData?[0] else { return }
        for index in 0..<Int(scratch.frameLength) {
            samples[skipped + index] = source[index]
        }
    }

    private static func rms(_ samples: ArraySlice<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        return (samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
    }
}

/// When, in a meeting, the voice was the user's own: heard by the microphone
/// while the Mac was not playing anyone else's.
nonisolated enum MeetingSpeaking {
    /// Length of audio each byte stands for.
    static let frameSeconds = 0.1

    /// Quieter than this is the room, not a voice.
    static let voiceLevel: Float = 0.008

    /// Through speakers the others reach the microphone too, but then the
    /// Mac's own sound is the louder of the two by far.
    static func isMicrophone(microphone: Float, system: Float) -> Bool {
        microphone > voiceLevel && microphone > system * 1.5
    }

    /// The speaker who is the user: the one most of whose talk came from the
    /// microphone. `nil` if that is true of nobody.
    static func user(in segments: [Transcript.Segment], speaking: Data) -> Int? {
        var mine: [Int: Int] = [:]
        var all: [Int: Int] = [:]
        for segment in segments {
            guard let speaker = segment.speaker else { continue }
            let first = max(Int(segment.start / frameSeconds), 0)
            let last = min(Int((segment.end / frameSeconds).rounded(.up)), speaking.count)
            guard first < last else { continue }
            all[speaker, default: 0] += last - first
            mine[speaker, default: 0] += speaking[first..<last].reduce(0) { $0 + Int($1) }
        }
        let best = all.keys.max { share(mine[$0], of: all[$0]) < share(mine[$1], of: all[$1]) }
        guard let best, share(mine[best], of: all[best]) > 0.5 else { return nil }
        return best
    }

    private static func share(_ part: Int?, of whole: Int?) -> Double {
        guard let whole, whole > 0 else { return 0 }
        return Double(part ?? 0) / Double(whole)
    }
}
