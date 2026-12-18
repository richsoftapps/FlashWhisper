//
//  Transcript.swift
//  FlashWhisper
//

import Foundation

/// Audio handed to a `Transcriber`.
nonisolated enum AudioSource: Sendable {
    /// An audio file in any format AVFoundation can read.
    case file(URL)
    /// Mono PCM samples in the range -1...1.
    case samples([Float], sampleRate: Double)
}

nonisolated struct TranscriptionOptions: Sendable {
    /// BCP-47 code of the spoken language, or `nil` to let the model detect it.
    var language: String?
    /// Words and names the model should prefer, from the user's vocabulary.
    var vocabulary: [String] = []
}

nonisolated struct Transcript: Sendable, Equatable {
    struct Segment: Sendable, Equatable {
        var text: String
        /// Seconds from the start of the audio.
        var start: TimeInterval
        var end: TimeInterval
    }

    var text: String
    var segments: [Segment] = []
    /// BCP-47 code of the language the model heard, when it reports one.
    var language: String?
}

nonisolated enum TranscriptionError: LocalizedError {
    case noModelSelected
    case unknownModel(id: String)
    case unknownEngine(id: String)
    case modelNotInstalled(name: String)
    case unsupportedLanguage(language: String, modelName: String)
    case languageRequired(modelName: String)

    var errorDescription: String? {
        switch self {
        case .noModelSelected:
            String(localized: "No transcription model is selected.")
        case .unknownModel(let id):
            String(localized: "The model “\(id)” is no longer available.")
        case .unknownEngine(let id):
            String(localized: "The transcription engine “\(id)” is not available.")
        case .modelNotInstalled(let name):
            String(localized: "The model “\(name)” has not been downloaded.")
        case .unsupportedLanguage(let language, let modelName):
            String(localized: "The model “\(modelName)” does not support the language “\(language)”.")
        case .languageRequired(let modelName):
            String(localized: "The model “\(modelName)” cannot detect the language. Choose a language first.")
        }
    }
}
