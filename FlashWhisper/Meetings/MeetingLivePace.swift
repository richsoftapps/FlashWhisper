//
//  MeetingLivePace.swift
//  FlashWhisper
//

import Foundation

/// How often the phrase being said is transcribed again while a meeting is
/// recorded: as often as the model can without keeping the Mac busy, so that
/// a fast one shows words sooner and a slow one does no more than before.
nonisolated struct MeetingLivePace {
    /// Seconds of audio between two previews. The words of a preview replace
    /// the last one's, and more often than this is unpleasant to read.
    private static let shortest = 0.7
    private static let longest = 1.5
    /// Previews may take up about a quarter of the time.
    private static let restPerWork = 4.0

    /// How long the model took of late. The first piece can include loading it.
    private var recent: [TimeInterval] = []

    mutating func note(_ duration: Duration) {
        recent.append(duration / .seconds(1))
        if recent.count > 5 { recent.removeFirst() }
    }

    var previewInterval: TimeInterval {
        let process = ProcessInfo.processInfo
        let isHot = process.thermalState == .serious || process.thermalState == .critical
        return Self.interval(recent: recent, savesPower: isHot || process.isLowPowerModeEnabled)
    }

    static func interval(recent: [TimeInterval], savesPower: Bool) -> TimeInterval {
        // One slow piece says little: go by the middle one.
        guard !savesPower, !recent.isEmpty else { return longest }
        let typical = recent.sorted()[recent.count / 2]
        return min(max(typical * restPerWork, shortest), longest)
    }
}
