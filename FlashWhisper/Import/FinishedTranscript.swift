//
//  FinishedTranscript.swift
//  FlashWhisper
//

import Foundation

/// A transcription that has come to its end, for the user to hear of who has
/// gone to another app meanwhile.
struct FinishedTranscript {
    enum Outcome: Equatable {
        case ready
        /// There is nothing in it to read.
        case empty
        /// Transcribed again, and waiting to be compared with what was there.
        case toCompare
        case failed(String)
    }

    /// The id of its import job, which its saved file keeps as `importID`.
    let id: UUID
    let title: String
    var isMeeting = false
    /// The dictation that was transcribed again, if it was one.
    var dictation: Dictation?
    let outcome: Outcome

    var hasFailed: Bool {
        if case .failed = outcome { true } else { false }
    }

    /// What to say about all that finished since the queue was last empty.
    static func notice(for finished: [FinishedTranscript]) -> (title: String, detail: String)? {
        guard let first = finished.first else { return nil }
        guard finished.count > 1 else {
            let title = switch first.outcome {
            case .ready: String(localized: "Transcript ready")
            case .empty: String(localized: "No voice found in recording")
            case .toCompare: String(localized: "Ready to compare")
            case .failed: String(localized: "Could not transcribe")
            }
            return (title, first.title)
        }
        let failures = finished.count { $0.hasFailed }
        let done = finished.count - failures
        if done == 0 { return (String(localized: "Could not transcribe"), String(localized: "\(failures) recordings")) }
        return (
            done == 1 ? String(localized: "1 transcript ready") : String(localized: "\(done) transcripts ready"),
            failures == 0 ? first.title + "…" : String(localized: "\(failures) could not be transcribed.")
        )
    }
}
