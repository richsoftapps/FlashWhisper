//
//  AppSettings.swift
//  FlashWhisper
//

import AppKit
import CohereNanoKit
import SwiftUI

/// `UserDefaults` keys for user-facing settings.
enum SettingsKey {
    static let startGoal = "startGoal"
    /// Whether it is decided if this Mac keeps ⌥Space for recording.
    static let recordShortcutSettled = "recordShortcutSettled"
    static let appDictationRules = "appDictationRules"
    nonisolated static let dictationStorage = "dictationStorage"
    static let discardMeetingAudio = "discardMeetingAudio"
    static let watchFolder = "watchFolder"
    static let theme = "appTheme"
    /// Set once Accessibility access has been asked for. The system cannot say.
    static let accessibilityRequested = "accessibilityRequested"
    static let recordingWindowStyle = "recordingWindowStyle"
    static let selectedSpeechModel = "selectedSpeechModel"
    /// A `ModelIdleTime`: when a model that is not used leaves memory.
    static let modelIdleTime = "modelIdleTime"
    nonisolated static func cohereTranscriptMode(for modelID: SpeechModel.ID) -> String {
        "cohereTranscriptMode.\(modelID)"
    }
    /// `Favorites` of model ids and of BCP-47 language codes.
    static let favoriteModels = "favoriteModels"
    static let favoriteLanguages = "favoriteLanguages"
    /// The version whose release notes were last opened.
    static let seenRelease = "seenRelease"
    static let lastDestination = "lastDestination"
    static let isSidebarVisible = "isSidebarVisible"
    /// Whether Home also lists recordings in which no speech was found.
    static let showsSilentRecordings = "showsSilentRecordings"
    /// The `FnKeyUse` whose notice the user closed.
    static let dismissedFnKeyUse = "dismissedFnKeyUse"
    static let lastSettingsPane = "lastSettingsPane"
    static let importTranscriptLayout = "importTranscriptLayout"
    /// Whether the notes and bookmarks are open beside a meeting.
    static let showsMeetingPanel = "showsMeetingPanel"
    /// The same beside dictations and imported files.
    static let showsTranscriptPanel = "showsTranscriptPanel"
    static let transcriptPanelPage = "transcriptPanelPage"
    static let playbackRate = "playbackRate"
    static let playerShowsRemainingTime = "playerShowsRemainingTime"
    /// Shared by dictation and file imports. Keep the original key for existing users.
    nonisolated static let identifySpeakersOnImport = "identifySpeakersOnImport"
    /// Language last chosen for transcribing a file again; empty for auto-detect.
    static let retranscribeLanguage = "retranscribeLanguage"
    static let soundEffectStyle = "soundEffectStyle"
    /// From 0 to 1.
    static let soundEffectVolume = "soundEffectVolume"
    /// `AudioDevices.Microphone.uid` of the microphone to record from; empty
    /// for whichever the system uses.
    static let microphoneUID = "microphoneUID"
    static let soundWhileRecording = "soundWhileRecording"
    static let boostMicrophoneVolume = "boostMicrophoneVolume"
    /// Language spoken in dictations, meetings and imported files; empty for
    /// auto-detect. Keep the original key for existing users.
    static let dictationLanguage = "dictationLanguage"
    static let autocapitalizeInsert = "autocapitalizeInsert"
    /// A `MeetingDetectionMode`: what to do when a call starts.
    static let meetingDetection = "meetingDetection"
    /// Whether a meeting is transcribed while it is recorded.
    static let meetingLiveTranscript = "meetingLiveTranscript"
    /// Whether a meeting being recorded has a small window over other apps.
    static let meetingControls = "meetingControls"
    /// Whether a meeting in the calendar is announced when it is about to start.
    static let meetingReminders = "meetingReminders"
    /// Names of the apps whose calls are left alone, separated by newlines.
    static let meetingIgnoredApps = "meetingIgnoredApps"
    /// Whether the user has put away the offer to connect the calendar.
    static let hidesCalendarOffer = "hidesCalendarOffer"
    /// JSON of the shortcut for each `ShortcutAction`. See `ShortcutStore`.
    static let shortcuts = "shortcuts"
    /// Whether tapping push-to-talk starts a dictation that goes on by itself.
    static let tapsToDictate = "tapsToDictate"
    /// A `RecordingRetention`: how long the audio of recordings is kept.
    static let recordingRetention = "recordingRetention"
    /// Whether errors are written to `ErrorLog.fileURL`.
    nonisolated static let errorLogging = "errorLogging"
    static let showInDock = "showInDock"
    /// Whether the menu bar icon is there next to a Dock icon. Without one it always is.
    static let showInMenuBar = "showInMenuBar"
}

extension UserDefaults {
    /// BCP-47 code of the language chosen for what is transcribed next, or
    /// `nil` to detect it. The model may not know it: see
    /// `TranscriptionOptions.detectsUnsupportedLanguage`.
    var spokenLanguage: String? {
        string(forKey: SettingsKey.dictationLanguage).flatMap { $0.isEmpty ? nil : $0 }
    }
}

nonisolated extension SpeechModel {
    /// Read once per transcription so changing the setting won't affect later windows.
    var cohereTranscriptMode: CohereTranscriptMode {
        UserDefaults.standard.string(forKey: SettingsKey.cohereTranscriptMode(for: id))
            .flatMap(CohereTranscriptMode.init(rawValue:)) ?? .verbatim
    }
}

/// Values of settings that have not been changed yet, where the code that
/// reads them is not the view that shows them.
enum SettingsDefault {
    static let soundEffectVolume = 0.7
    static let autocapitalizeInsert = true
    static let tapsToDictate = true
    static let meetingLiveTranscript = true
    static let meetingControls = true
    static let meetingReminders = true
    static let showInDock = true
    static let showInMenuBar = true
}

/// How long a model may sit unused before its memory is given back.
enum ModelIdleTime: Int, CaseIterable, Identifiable {
    case never = 0
    case fiveMinutes = 5
    case twentyMinutes = 20
    case oneHour = 60

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .never: "Always"
        case .fiveMinutes: "5 Minutes"
        case .twentyMinutes: "20 Minutes"
        case .oneHour: "1 Hour"
        }
    }

    /// `nil` to keep it for good.
    var duration: Duration? { self == .never ? nil : .seconds(rawValue * 60) }
}

/// What happens when an app starts a call.
enum MeetingDetectionMode: String, CaseIterable, Identifiable {
    case off
    case ask
    case automatic

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .off: "Off"
        case .ask: "Ask"
        case .automatic: "Auto"
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .off: "Calls are not noticed."
        case .ask: "Offers to record it."
        case .automatic: "Records it without asking."
        }
    }

    static var current: MeetingDetectionMode {
        UserDefaults.standard.string(forKey: SettingsKey.meetingDetection).flatMap(Self.init(rawValue:)) ?? .ask
    }
}

enum AppTheme: String, CaseIterable, Identifiable {
    case auto
    case light
    case dark

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .auto: "Auto"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// `nil` follows the system appearance.
    var appearance: NSAppearance? {
        switch self {
        case .auto: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// How the floating window shown while recording looks.
enum RecordingWindowStyle: String, CaseIterable, Identifiable {
    case classic
    case mini
    case none

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .classic: "Classic"
        case .mini: "Mini"
        case .none: "None"
        }
    }
}

extension Color {
    /// A color that follows the window's light or dark appearance.
    init(light: NSColor, dark: NSColor) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }

    static let sidebarBackground = Color(light: NSColor(white: 0.93, alpha: 1), dark: NSColor(white: 0.12, alpha: 1))
    static let contentBackground = Color(light: NSColor(white: 0.98, alpha: 1), dark: NSColor(white: 0.15, alpha: 1))
}
