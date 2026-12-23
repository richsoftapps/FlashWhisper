//
//  ModelContext+Vocabulary.swift
//  FlashWhisper
//

import SwiftData

extension ModelContext {
    /// The user's replacements, ready to run over a transcript.
    func vocabularyReplacer() -> VocabularyReplacer {
        let words = (try? fetch(FetchDescriptor<VocabularyWord>())) ?? []
        return VocabularyReplacer(rules: words.filter { !$0.replacement.isEmpty }
            .map { VocabularyReplacer.Rule(term: $0.term, replacement: $0.replacement, matchesInsideWords: $0.matchesInsideWords) })
    }
}
