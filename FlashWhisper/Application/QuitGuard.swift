//
//  QuitGuard.swift
//  FlashWhisper
//

import AppKit

/// What quitting now would end or throw away, and the question to ask first.
struct QuitGuard: Equatable {
    var isRecording = false
    var isDictating = false
    /// Files that are not transcribed yet. Recordings made in the app are not
    /// among them: they are carried on with at the next launch.
    var files = 0
    /// New transcripts of saved recordings, being made or not compared yet.
    var transcripts = 0

    init(isRecording: Bool = false, isDictating: Bool = false, files: Int = 0, transcripts: Int = 0) {
        self.isRecording = isRecording
        self.isDictating = isDictating
        self.files = files
        self.transcripts = transcripts
    }

    init(dictation: DictationController, voiceRecording: VoiceRecordingController, meetings: MeetingController,
         importer: FileImportController) {
        let lost = importer.jobs.filter(\.isLostOnQuit)
        transcripts = lost.count { $0.replacement != nil }
        files = lost.count - transcripts
        isRecording = voiceRecording.isRecording || meetings.phase == .recording
        isDictating = dictation.phase != .idle
    }

    var needsConfirmation: Bool { self != QuitGuard() }

    var title: String {
        isRecording ? String(localized: "End the recording and quit?") : String(localized: "Quit FlashWhisper?")
    }

    var detail: String {
        var parts: [String] = []
        if isRecording {
            parts.append(String(localized: "The recording is saved. It is transcribed the next time you open FlashWhisper."))
        }
        if isDictating {
            parts.append(String(localized: "The dictation in progress is lost."))
        }
        if files > 0 {
            parts.append(files == 1
                ? String(localized: "1 file is not transcribed yet and has to be added again.")
                : String(localized: "\(files) files are not transcribed yet and have to be added again."))
        }
        if transcripts > 0 {
            parts.append(transcripts == 1
                ? String(localized: "1 new transcript is discarded. The recording keeps the text it has.")
                : String(localized: "\(transcripts) new transcripts are discarded. The recordings keep the text they have."))
        }
        return parts.joined(separator: "\n")
    }

    /// Asks, if there is anything to ask about.
    /// - Returns: Whether to quit.
    func confirm() -> Bool {
        guard needsConfirmation else { return true }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: isRecording ? String(localized: "End and Quit") : String(localized: "Quit"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        // It can come from the menu bar, with another app in front.
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Whether macOS is quitting every app, to log out, restart or shut down.
    /// A question would hold that up, so what can be saved just is.
    static var isLoggingOut: Bool {
        NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil
    }
}
