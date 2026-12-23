//
//  SavedTranscript.swift
//  FlashWhisper
//

import Foundation
import SwiftData

/// A transcript that can be read, corrected, exported or transcribed again
/// in place. Each kind of recording keeps its own audio and history entry.
protocol SavedTranscript: SpeakerRecording {
    var title: String { get set }
    var recordedAt: Date { get }
    var bookmarksData: Data? { get set }
    var duration: TimeInterval { get }
    var audioFileName: String { get }
    var transcript: String { get set }
    var transcriptionModelNames: [String]? { get set }
    var transcriptionSeconds: TimeInterval { get set }
    var pausedAt: TimeInterval? { get set }
    var pausedLanguage: String? { get set }
    func delete()
}

extension SavedTranscript {
    var existingAudioURL: URL? {
        // Observe completion of an opt-in deletion even though the meeting keeps its file name.
        _ = (self as? ImportedFile)?.discardAudioAfterProcessing
        guard let url = speakerAudioURL, FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            return nil
        }
        return url
    }

    var textWithSpeakers: String {
        let segments = segments
        guard segments.contains(where: { $0.speaker != nil }) else { return transcript }
        return document.render { SpeakerStyle.labeledTranscript(of: $0, names: speakerNames) }
    }
}

extension ImportedFile: SavedTranscript {
    var recordedAt: Date { importedAt }

    func delete() {
        ImportedAudioStore.delete(fileNamed: audioFileName)
        modelContext?.delete(self)
    }
}

extension Dictation: SavedTranscript {
    var title: String {
        get { customTitle ?? String(localized: "Dictation") }
        set { customTitle = newValue }
    }

    var recordedAt: Date { createdAt }

    var transcript: String {
        get { text }
        set { text = newValue }
    }

    var transcriptionModelNames: [String]? {
        get {
            guard let transcriptionModelName, transcriptionModelName != Self.noModel else { return nil }
            return [transcriptionModelName] + (additionalModelNames ?? [])
        }
        set {
            transcriptionModelName = newValue?.first
            additionalModelNames = newValue.flatMap { $0.count > 1 ? Array($0.dropFirst()) : nil }
        }
    }

    /// Stands in for the model of a dictation that none could transcribe. A
    /// dictation without words has the one that found none.
    static let noModel = ""

    /// Whether transcribing it ended in an error, and has not been done since.
    var transcriptionFailed: Bool {
        text.isEmpty && pausedAt == nil && transcriptionModelName == Self.noModel
    }
}
