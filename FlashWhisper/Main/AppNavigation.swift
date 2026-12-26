//
//  AppNavigation.swift
//  FlashWhisper
//

import Foundation
import Observation

/// Where the main window is. The sidebar, the menu bar commands and the
/// screens themselves all navigate through this one object, so they cannot
/// disagree about what is showing.
@Observable
final class AppNavigation {
    /// The destination showing in the main window. Remembered between launches.
    var selection: SidebarItem {
        didSet { UserDefaults.standard.set(selection.rawValue, forKey: SettingsKey.lastDestination) }
    }

    var isSidebarVisible: Bool {
        didSet { UserDefaults.standard.set(isSidebarVisible, forKey: SettingsKey.isSidebarVisible) }
    }

    var sidebarToggleTitle: String {
        isSidebarVisible ? String(localized: "Hide Sidebar") : String(localized: "Show Sidebar")
    }

    /// What Home and Meetings show, kept while another page is open.
    var home = HomePage()
    /// What the Dictionary is searched for, kept in the same way.
    var vocabularySearch = ""
    var meetings = MeetingsPage()

    struct HomePage {
        /// The recording whose detail screen takes the place of the list.
        var opened: OpenedRecording?
        var search = ""
        var filter = RecordingFilter.all
        var selectedDay: Date?
        let scroll = PageScroll()
        /// Counts the times something at the top of the list had to be seen.
        fileprivate(set) var topRequests = 0
    }

    struct MeetingsPage {
        /// The open meeting: the id of its import job, which its saved file keeps.
        var openID: UUID?
        /// Whether the user went back to the list while a meeting is recorded.
        var leftLiveMeeting = false
        var search = ""
        let scroll = PageScroll()
    }

    /// The settings pane showing in the sheet, or `nil` while it is closed.
    var settingsPane: SettingsPane?
    /// Whether the file picker for imports is open.
    var isImportPickerPresented = false
    /// Why the files picked last could not be opened.
    var importPickerError: String?

    init() {
        selection = UserDefaults.standard.string(forKey: SettingsKey.lastDestination)
            .flatMap(SidebarItem.init(rawValue:)) ?? .home
        isSidebarVisible = UserDefaults.standard.object(forKey: SettingsKey.isSidebarVisible) as? Bool ?? true
    }

    /// Shows a dictation, whichever page the window is on.
    func open(_ dictation: Dictation) {
        settingsPane = nil
        home.search = ""
        home.opened = .dictation(dictation)
        selection = .home
    }

    /// Shows what was transcribed while the user was elsewhere: the one there
    /// is, or the list with all of them.
    func open(_ finished: [FinishedTranscript]) {
        guard finished.count == 1, let only = finished.first else { return showImports() }
        if let dictation = only.dictation { return open(dictation) }
        settingsPane = nil
        if only.isMeeting {
            meetings.search = ""
            meetings.openID = only.id
            selection = .meetings
        } else {
            home.search = ""
            home.opened = .file(only.id)
            selection = .home
        }
    }

    /// Goes back to the meeting being recorded, whatever is open.
    func showLiveMeeting() {
        settingsPane = nil
        meetings.openID = nil
        meetings.leftLiveMeeting = false
        selection = .meetings
    }

    /// Goes on from the page of a meeting being recorded to what was recorded,
    /// wherever it was ended from. Not if the user is reading something else.
    func meetingEnded(_ id: UUID) {
        if meetings.openID == nil, !meetings.leftLiveMeeting { meetings.openID = id }
    }

    /// Goes to a page as it was left. Choosing the one that is showing goes
    /// back from a detail screen to its list.
    func show(_ item: SidebarItem) {
        if selection == item {
            switch item {
            case .home: home.opened = nil
            case .meetings: meetings.openID = nil
            case .vocabulary, .help, .whatsNew: break
            }
        }
        selection = item
    }

    /// Shows the running imports, which are at the top of Home.
    func showImports() {
        settingsPane = nil
        home.opened = nil
        home.scroll.reset()
        home.topRequests += 1
        selection = .home
    }

    /// Opens the page of a meeting that starts, in place of an older one.
    /// Not if nobody asked for it: the user may be in the middle of something.
    func meetingPhaseChanged(to phase: MeetingController.Phase, startedAutomatically: Bool) {
        switch phase {
        case .idle:
            // The next meeting opens by itself again.
            meetings.leftLiveMeeting = false
        case .recording where !startedAutomatically:
            meetings.openID = nil
        case .starting, .recording, .saving:
            break
        }
    }

    /// Opens Settings at `pane`, or where the user last was.
    func openSettings(_ pane: SettingsPane? = nil) {
        settingsPane = pane ?? UserDefaults.standard.string(forKey: SettingsKey.lastSettingsPane)
            .flatMap(SettingsPane.init(rawValue:)) ?? .models
    }

    /// Opens the file picker, over whichever page is showing.
    func importFiles() {
        settingsPane = nil
        isImportPickerPresented = true
    }
}
