//
//  SpeechModel.swift
//  FlashWhisper
//

import Foundation

/// A speech-to-text model that an engine can download and run.
///
/// This only describes the model. Whether it is on disk is tracked by
/// `SpeechModelManager`, and running it goes through a `Transcriber`.
nonisolated struct SpeechModel: Identifiable, Hashable, Codable, Sendable {
    /// Unique across all engines, for example `"whisperkit/large-v3-turbo"`.
    /// Stored in user defaults as the selected model, so keep it stable.
    let id: String
    /// `TranscriptionEngine.id` of the engine that runs this model.
    let engineID: String
    let name: String
    /// One line for the model list, such as "Fastest, English only".
    let summary: String
    /// Approximate download size in bytes.
    let downloadSize: Int64
    /// BCP-47 language codes the model understands. Empty means it is
    /// multilingual and can detect the language itself.
    let languages: Set<String>
    /// Whether the model keeps its memory when another one is chosen, so
    /// that going back to it is instant. For the models people switch
    /// between; a model of several gigabytes gives its memory back instead.
    var staysLoaded = false
    /// Whether giving the model the user's vocabulary helps it recognize the
    /// words. Only for models where that was measured, and where text without
    /// the words stays as it was.
    var usesVocabulary = false

    func supports(language: String) -> Bool {
        languages.isEmpty || languages.contains(language)
    }
}
