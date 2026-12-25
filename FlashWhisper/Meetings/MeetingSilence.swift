//
//  MeetingSilence.swift
//  FlashWhisper
//

import Foundation

/// Notices when nobody has said anything for so long that the meeting must be
/// over, and the recording was forgotten.
nonisolated struct MeetingSilence {
    /// Seconds without talk.
    static let limit: TimeInterval = 600
    /// About -45 dB: under quiet speech, over a room with nobody talking.
    private static let talkLevel: Float = 0.1

    private var lastTalk: TimeInterval = 0
    /// Whether each of the last moments was loud. A door is loud for a moment,
    /// speech for several.
    private var loud: [Bool] = []

    /// - Parameters:
    ///   - level: The louder side over a tenth of a second, from 0 to 1.
    ///   - time: Seconds into the recording, pauses left out.
    /// - Returns: Whether somebody is talking.
    @discardableResult
    mutating func note(_ level: Float, at time: TimeInterval) -> Bool {
        loud.append(level >= Self.talkLevel)
        if loud.count > 10 { loud.removeFirst() }
        guard loud.count(where: { $0 }) >= 3 else { return false }
        lastTalk = time
        return true
    }

    func isOver(at time: TimeInterval) -> Bool { time - lastTalk >= Self.limit }

    /// Starts counting anew, as the user wants to go on.
    mutating func restart(at time: TimeInterval) { lastTalk = time }
}
