//
//  UnheardDictation.swift
//  FlashWhisper
//

import Foundation

/// A dictation that ended without any text, and what the user needs to know
/// about it.
struct UnheardDictation: Equatable {
    enum Reason {
        /// There was sound, but no words in it.
        case noSpeech
        /// The microphone sent nothing: it is muted, or the wrong one.
        case noSound
    }

    let reason: Reason
    /// The microphone it was recorded from.
    let microphone: String

    /// How long it stays on screen. Longer when there is something to do.
    var visibleTime: Duration {
        reason == .noSpeech ? .seconds(2.5) : .seconds(6)
    }

    /// - Parameters:
    ///   - samples: What was recorded.
    ///   - heldTime: How long the dictation lasted, with the time the
    ///     microphone took to start.
    /// - Returns: `nil` for a shortcut pressed by accident, which needs no message.
    init?(samples: [Float], heldTime: Duration, microphone: String) {
        // A microphone takes a moment to send its first sound.
        guard heldTime >= (samples.isEmpty ? .seconds(1) : .milliseconds(500)) else { return nil }
        reason = CohereAudio.isSilent(samples[...]) ? .noSound : .noSpeech
        self.microphone = microphone
    }
}
