//
//  DictationFailure.swift
//  FlashWhisper
//

import AppKit

/// Why a dictation came to nothing, and what can be done about it from the
/// recording window, which is where the user is looking.
struct DictationFailure: Equatable {
    enum Remedy: Equatable {
        case chooseModel
        /// The recording is still there to be transcribed again.
        /// - Parameter isKept: Whether it is in the history as well.
        case retry(isKept: Bool)
    }

    let title: String
    let detail: String
    var remedy: Remedy?

    /// How long it stays on screen. Longest when what was said goes with it.
    var visibleTime: Duration {
        remedy == .retry(isKept: false) ? .seconds(30) : .seconds(10)
    }

    static var noModel: Self {
        Self(
            title: String(localized: "No transcription model"),
            detail: String(localized: "Choose one to start dictating."),
            remedy: .chooseModel
        )
    }

    static func notRecorded(_ error: any Error) -> Self {
        Self(title: String(localized: "Could not start recording"), detail: error.localizedDescription)
    }

    static func notTranscribed(_ error: any Error, isKept: Bool) -> Self {
        Self(
            title: String(localized: "Could not transcribe"), detail: error.localizedDescription,
            remedy: .retry(isKept: isKept)
        )
    }

    static var nothingToPaste: Self {
        Self(
            title: String(localized: "Nothing to paste"),
            detail: DictationStorage.current.keepsText
                ? String(localized: "There is no dictation in the history yet.")
                : String(localized: "Dictations are not kept in the history. You can change that in Storage settings.")
        )
    }

    static func notSaved(_ error: any Error) -> Self {
        Self(title: String(localized: "Not saved in the history"), detail: error.localizedDescription)
    }
}

/// Text that was not inserted, mostly because another app had come to the
/// front by the time it was ready.
enum WaitingText: Equatable {
    /// It can be pasted from the history.
    case inHistory
    /// There is no history to find it in, so it was copied.
    case onClipboard
    /// Nothing that takes text had the keyboard, so it probably went nowhere.
    /// - Parameter isKept: Whether the history has it.
    case noTextField(String, isKept: Bool)

    /// How long it stays on screen. Longest when what was said goes with it.
    var visibleTime: Duration {
        switch self {
        case .inHistory, .onClipboard: .seconds(6)
        case .noTextField(_, let isKept): isKept ? .seconds(10) : .seconds(30)
        }
    }
}

/// What was said in one dictation, and what to do with it.
struct DictationAttempt {
    let recording: MicrophoneRecorder.Recording
    let heldTime: Duration
    let microphone: String
    let storage: DictationStorage
    /// The app the text is for.
    var targetApp: NSRunningApplication?
    /// Press Return after the text, to send it as a message.
    var send = false
    /// Its entry in the history from when it could not be transcribed.
    var failed: Dictation?
}

/// A dictation that was cancelled, for as long as that can be undone. It is
/// kept in memory and nowhere else: what the user cancels does not go into the history.
struct CancelledDictation {
    /// Anything shorter is a slip of the finger, with nothing said in it.
    static let shortestDuration: TimeInterval = 1

    let attempt: DictationAttempt

    init?(_ attempt: DictationAttempt) {
        guard attempt.recording.duration >= Self.shortestDuration else { return nil }
        self.attempt = attempt
    }

    /// The more was said, the longer there is to notice.
    var visibleTime: Duration {
        attempt.recording.duration >= 30 ? .seconds(30) : .seconds(10)
    }
}

/// Where the text of a dictation goes. The checks put in their own, to stay
/// away from the clipboard and the app in front.
struct DictationOutput {
    var frontApp: () -> NSRunningApplication?
    /// Whether what has the keyboard takes text. `nil` if that is not certain.
    var takesText: () -> Bool? = { nil }
    var insert: (String) -> Bool
    var copy: (String) -> Void

    static var live: Self {
        Self(
            frontApp: { NSWorkspace.shared.frontmostApplication },
            takesText: { FocusedElement.takesText },
            insert: { TextInserter.insert($0) },
            copy: { text in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        )
    }
}
