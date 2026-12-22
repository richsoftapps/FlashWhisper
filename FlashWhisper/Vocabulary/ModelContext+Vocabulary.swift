//
//  ModelContext+Vocabulary.swift
//  FlashWhisper
//

import SwiftData

extension ModelContext {
    /// The user's vocabulary, ready to use for one transcription.
    /// - Returns: `hints` for `TranscriptionOptions.vocabulary`, and the
    ///   `replacer` to run over the transcript afterwards.
    func vocabulary() -> (hints: [String], replacer: VocabularyReplacer) {
        let words = (try? fetch(FetchDescriptor<VocabularyWord>())) ?? []
        // A rule's replacement is the spelling the user wants, so it is a hint too.
        let hints = words.map { $0.replacement.isEmpty ? $0.term : $0.replacement }.filter { !$0.isEmpty }
        let rules = words.filter { !$0.replacement.isEmpty }
            .map { VocabularyReplacer.Rule(term: $0.term, replacement: $0.replacement) }
        let spellings = Array(Set(hints)).sorted()
        return (spellings, VocabularyReplacer(rules: rules, spellings: spellings))
    }
}
