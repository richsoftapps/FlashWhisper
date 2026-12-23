//
//  MeetingLiveSegmenter.swift
//  FlashWhisper
//

import Foundation

/// Cuts a meeting, while it is recorded, into pieces to transcribe one at a
/// time: at a pause, or where the talk passes between the user and the others.
///
/// Give it both sides as they arrive, in `MeetingAudio.format`, and ask for
/// the next piece now and then. Not safe to use from two threads at once.
nonisolated struct MeetingLiveSegmenter {
    struct Chunk: Sendable {
        /// Both sides together, in `MeetingAudio.format`.
        let samples: [Float]
        /// Seconds into the recording, pauses left out.
        let start: TimeInterval
        /// Whether most of the talk in it came in through the microphone.
        let isUser: Bool
        /// The next chunk will cover this audio again with more context.
        let isPreview: Bool
    }

    /// Whether the Mac's sound is recorded too. Without it everything is the user.
    let hasSystemAudio: Bool

    private var microphone: [Float] = []
    private var system: [Float] = []
    /// First unread sample in both buffers.
    private var head = 0
    /// Samples already given out or dropped.
    private var consumed = 0
    /// Whole frames classified but not yet consumed.
    private var kinds: [Kind] = []
    private var previewed = 0

    private static let frame = Int(MeetingAudio.sampleRate * MeetingSpeaking.frameSeconds)
    /// How far one side may fall behind the other. In frames, which are
    /// tenths of a second, like everything below.
    private static let longestLag = 15
    private static let shortest = 10
    /// The model needs the rest of a sentence to get its words right: cut
    /// after 4.5 seconds, Cohere Nano got 6.7% of Korean letters wrong, and
    /// 1.1% after 10. Previews show the words long before the cut.
    private static let longest = 100
    /// The end of a piece that is too long, searched for a quiet place to cut.
    private static let cutSearch = 30
    private static let pause = 4
    private static let turn = 8
    /// Less talk than this is a cough, not a sentence.
    private static let leastSpeech = 4

    init(hasSystemAudio: Bool) {
        self.hasSystemAudio = hasSystemAudio
    }

    mutating func append(_ samples: UnsafeBufferPointer<Float>, isMicrophone: Bool) {
        if isMicrophone {
            microphone.append(contentsOf: samples)
        } else {
            system.append(contentsOf: samples)
        }
    }

    /// The next preview or completed piece, if enough new audio has arrived.
    /// - Parameters:
    ///   - previewInterval: Seconds of new audio that are worth another preview.
    ///   - flush: Finish the current phrase when recording is paused.
    mutating func next(previewInterval: TimeInterval, flush: Bool = false) -> Chunk? {
        let previewFrames = max(Int((previewInterval / MeetingSpeaking.frameSeconds).rounded()), 1)
        while true {
            align(flush: flush)
            classifyNewFrames()
            // Silence before the talk is not part of it.
            let lead = kinds.prefix { $0 == .silence }.count
            if lead > 2 {
                drop(lead - 2)
                continue
            }
            let boundary = cut(in: kinds, flush: flush)
            // Show speech as it arrives, but keep the samples for a better
            // reading at the next pause or speaker change.
            if boundary == nil {
                guard kinds.count >= previewed + previewFrames,
                      // The last preview has it all if nothing was said since.
                      kinds[previewed...].contains(where: { $0 != .silence }) else { return nil }
            }
            let cut = boundary ?? kinds.count
            let mine = kinds[..<cut].count { $0 == .user }
            let theirs = kinds[..<cut].count { $0 == .others }
            guard mine + theirs >= Self.leastSpeech else {
                guard boundary != nil else { return nil }
                drop(cut)
                continue
            }
            let count = min(cut * Self.frame, usable)
            let start = Double(consumed) / MeetingAudio.sampleRate
            var samples = Array(microphone[head..<(head + count)])
            if hasSystemAudio {
                for index in 0..<count {
                    samples[index] = min(max(samples[index] + system[head + index], -1), 1)
                }
            }
            if boundary == nil {
                previewed = cut
            } else {
                drop(cut)
            }
            return Chunk(samples: samples, start: start, isUser: mine >= theirs, isPreview: boundary == nil)
        }
    }

    // MARK: Cutting

    private enum Kind { case silence, user, others }

    /// Where the piece at the front ends, in frames, or `nil` if it goes on.
    private func cut(in kinds: [Kind], flush: Bool) -> Int? {
        var silent = 0
        // The speaker of the last few frames, and for how many of them.
        var run: (kind: Kind, count: Int) = (.silence, 0)
        var counts: [Kind: Int] = [:]
        for (index, kind) in kinds.enumerated() {
            let length = index + 1
            silent = kind == .silence ? silent + 1 : 0
            if kind != .silence {
                run = run.kind == kind ? (kind, run.count + 1) : (kind, 1)
                counts[kind, default: 0] += 1
            }
            // A pause, once there is enough to make sense of.
            if silent >= Self.pause, length >= Self.shortest {
                return length
            }
            // Someone else has taken over: what came before is one piece.
            if run.count == Self.turn, silent == 0 {
                let before = length - Self.turn
                let other: Kind = run.kind == .user ? .others : .user
                if before >= 10, counts[other, default: 0] >= Self.leastSpeech,
                   counts[other, default: 0] > counts[run.kind, default: 0] - Self.turn {
                    return before
                }
            }
            if length >= Self.longest {
                // Nobody stopped for breath: cut where it was quietest.
                return quietest(from: Self.longest - Self.cutSearch, to: Self.longest)
            }
        }
        if flush, !kinds.isEmpty { return kinds.count }
        return nil
    }

    private func frameRange(_ index: Int) -> Range<Int> {
        let start = head + index * Self.frame
        return start..<(start + Self.frame)
    }

    private mutating func classifyNewFrames() {
        // Polling for a preview should only measure the newly arrived audio.
        let count = min(usable / Self.frame, Self.longest)
        for index in kinds.count..<count {
            let range = frameRange(index)
            let mine = Self.rms(microphone[range])
            let theirs = hasSystemAudio ? Self.rms(system[range]) : 0
            if MeetingSpeaking.isMicrophone(microphone: mine, system: theirs) {
                kinds.append(.user)
            } else {
                kinds.append(theirs > MeetingSpeaking.voiceLevel ? .others : .silence)
            }
        }
    }

    private func quietest(from first: Int, to last: Int) -> Int {
        var best = last
        var lowest = Float.infinity
        for index in first..<last {
            let range = frameRange(index)
            let level = Self.rms(microphone[range]) + (hasSystemAudio ? Self.rms(system[range]) : 0)
            if level < lowest {
                lowest = level
                best = index + 1
            }
        }
        return best
    }

    /// Keeps the two sides the same length. The Mac's sound can stop coming
    /// for a while, as when its output device changes.
    private mutating func align(flush: Bool) {
        guard hasSystemAudio else { return }
        // A stalled track should not hold up the other side's first preview.
        let gap = flush ? 1 : Self.longestLag * Self.frame
        if microphone.count - system.count >= gap {
            system.append(contentsOf: repeatElement(0, count: microphone.count - system.count))
        } else if system.count - microphone.count >= gap {
            microphone.append(contentsOf: repeatElement(0, count: system.count - microphone.count))
        }
    }

    /// How much there is of both sides: only that is looked at.
    private var usable: Int {
        (hasSystemAudio ? min(microphone.count, system.count) : microphone.count) - head
    }

    private mutating func drop(_ frames: Int) {
        let count = min(frames * Self.frame, usable)
        consumed += count
        head += count
        kinds.removeFirst(frames)
        previewed = 0
        // Move the unread tail only once at least half of each buffer is spent.
        if head >= max(microphone.count, system.count) - head {
            microphone.removeFirst(head)
            if hasSystemAudio { system.removeFirst(head) }
            head = 0
        }
    }

    private static func rms(_ samples: ArraySlice<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        return (samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
    }
}
