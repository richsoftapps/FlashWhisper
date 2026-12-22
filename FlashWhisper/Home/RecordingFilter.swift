//
//  RecordingFilter.swift
//  FlashWhisper
//

import SwiftUI

/// Which kind of recording Home lists.
enum RecordingFilter: CaseIterable, Identifiable {
    case all
    case dictations
    case meetings
    case files

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .all: "All"
        case .dictations: "Dictations"
        case .meetings: "Meetings"
        case .files: "Recordings & Files"
        }
    }

    func includes(_ entry: RecordingEntry) -> Bool {
        switch (self, entry) {
        case (.all, _), (.dictations, .dictation): true
        case (.meetings, .file(let file)): file.isMeeting
        case (.files, .file(let file)): !file.isMeeting
        default: false
        }
    }
}
