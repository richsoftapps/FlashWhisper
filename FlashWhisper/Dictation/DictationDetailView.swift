//
//  DictationDetailView.swift
//  FlashWhisper
//

import SwiftUI

/// Keep the same entry open as a dictation goes through the import queue.
struct DictationDetailView: View {
    let dictation: Dictation
    var onBack: () -> Void

    @Environment(FileImportController.self) private var importer

    var body: some View {
        TranscriptDetailView(job: importer.job(for: dictation), recording: dictation, onBack: onBack)
    }
}
