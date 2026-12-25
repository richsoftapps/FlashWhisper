//
//  WhatsNewView.swift
//  FlashWhisper
//

import SwiftUI

/// What one version changed, as plain notes.
nonisolated struct Release: Identifiable {
    struct Change: Identifiable {
        let title: LocalizedStringKey
        let detail: LocalizedStringKey
        let id = UUID()
    }

    let version: String
    /// When it came out, like "December 2026". `nil` before it has.
    let date: LocalizedStringKey?
    /// One or two sentences on what this version is about. Optional.
    var note: LocalizedStringKey?
    let changes: [Change]
    var id: String { version }
}

extension Release {
    /// Whether an update has notes that were not opened yet. The first version
    /// has nothing before it to be new against.
    static func hasNews(seen: String, in releases: [Release] = all) -> Bool {
        releases.count > 1 && releases[0].version != seen
    }

    /// Every version, newest first. A new one goes at the top.
    static let all: [Release] = [
        Release(
            version: "0.9",
            date: "December 2026",
            note: "First release.",
            changes: [
                Change(
                    title: "Dictation",
                    detail: "Hold the shortcut and talk. The text appears where your cursor is."
                ),
                Change(
                    title: "Meetings",
                    detail: "Record a call with your voice and theirs, and read along as it happens."
                ),
                Change(
                    title: "Calendar",
                    detail: "See your next meetings and get a reminder to record them."
                ),
                Change(
                    title: "Meeting notes",
                    detail: "Find decisions and action items next to the transcript, and add bookmarks of your own."
                ),
                Change(
                    title: "File transcription",
                    detail: "Drop in audio or video files to get a transcript."
                ),
                Change(
                    title: "Pause and resume",
                    detail: "Pause a long transcription and pick it up later."
                ),
                Change(
                    title: "Speakers",
                    detail: "See who said what, and give each speaker a name."
                ),
                Change(
                    title: "Models",
                    detail: "Choose a model for your language, from Cohere, Whisper, Parakeet and others. Your audio stays on your Mac."
                ),
                Change(
                    title: "Transcribe again",
                    detail: "Try another model or language and compare the result before you replace the transcript."
                ),
                Change(
                    title: "Find and replace",
                    detail: "Correct a word everywhere in a transcript."
                ),
                Change(
                    title: "Dictionary",
                    detail: "Save the spelling of names and phrases and correct words that are often misheard."
                ),
                Change(
                    title: "Search",
                    detail: "Find a recording by what was said or by the day it was made."
                ),
                Change(
                    title: "Export",
                    detail: "Save a transcript as text, Markdown or subtitles."
                ),
            ]
        ),
    ]
}

/// The What's New page: release notes, newest first.
struct WhatsNewView: View {
    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "What's New") {
                Text("Release notes")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Release.all) { release in
                        if release.id != Release.all.first?.id {
                            Divider()
                        }
                        ReleaseView(release: release)
                            .padding(.vertical, 20)
                    }
                }
                .frame(maxWidth: 620, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Version and date on the left, the notes beside them.
private struct ReleaseView: View {
    let release: Release

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 24) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: release.version)
                    .font(.headline)
                    .monospacedDigit()
                if let date = release.date {
                    Text(date)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 110, alignment: .leading)

            VStack(alignment: .leading, spacing: 14) {
                if let note = release.note {
                    Text(note)
                        .font(.headline)
                }
                ForEach(release.changes) { change in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(change.title)
                            .font(.callout.weight(.medium))
                        Text(change.detail)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .textSelection(.enabled)
        }
    }
}

#Preview {
    WhatsNewView()
        .frame(width: 760, height: 700)
}
