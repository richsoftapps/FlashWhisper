//
//  VocabularyEntry.swift
//  FlashWhisper
//

import Foundation
import SwiftData

/// A spelling in the dictionary with everything it is heard as. Each of those
/// is a `VocabularyWord` of its own in the store.
struct VocabularyEntry: Identifiable {
    let spelling: String
    let words: [VocabularyWord]

    var id: PersistentIdentifier { words[0].persistentModelID }

    /// Without the spelling itself, which only corrects capitalization.
    var heardAs: [String] { words.map(\.term).filter { $0 != spelling } }

    var matchesInsideWords: Bool { words.allSatisfy(\.matchesInsideWords) }

    /// By spelling. A search keeps an entry whole if any part of it matches.
    static func entries(in words: [VocabularyWord], matching search: String = "") -> [VocabularyEntry] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return Dictionary(grouping: words, by: \.replacement)
            .map { spelling, words in
                VocabularyEntry(spelling: spelling, words: words.sorted {
                    $0.term.localizedStandardCompare($1.term) == .orderedAscending
                })
            }
            .filter { entry in
                query.isEmpty || entry.spelling.localizedStandardContains(query)
                    || entry.words.contains { $0.term.localizedStandardContains(query) }
            }
            .sorted {
                let order = $0.spelling.localizedStandardCompare($1.spelling)
                return order == .orderedSame ? $0.spelling < $1.spelling : order == .orderedAscending
            }
    }
}

/// An entry while it is written or changed.
struct VocabularyDraft: Identifiable {
    let id = UUID()
    let entry: VocabularyEntry?
    var spelling: String
    /// Separated by commas.
    var heardAs: String
    var matchesInsideWords: Bool

    init(_ entry: VocabularyEntry? = nil) {
        self.entry = entry
        spelling = entry?.spelling ?? ""
        heardAs = entry?.heardAs.joined(separator: ", ") ?? ""
        matchesInsideWords = entry?.matchesInsideWords ?? false
    }

    private var trimmedSpelling: String { spelling.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// What is replaced by the spelling. Empty without one.
    var terms: [String] {
        guard !trimmedSpelling.isEmpty else { return [] }
        var terms: [String]
        if let entry, heardAs == entry.heardAs.joined(separator: ", ") {
            // Not touched: one that has a comma in it stays in one piece.
            terms = entry.heardAs
        } else {
            terms = heardAs.split(whereSeparator: { $0 == "," || $0.isNewline })
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        // Alone, or from before, the spelling corrects its own capitalization.
        if terms.isEmpty || entry?.words.contains(where: { $0.term == entry?.spelling }) == true {
            terms.append(trimmedSpelling)
        }
        var seen = Set<String>()
        return terms.filter { seen.insert(VocabularyReplacer.key(for: $0)).inserted }
    }

    /// The word of another entry that is heard as one of the terms.
    func conflict(in words: [VocabularyWord]) -> VocabularyWord? {
        let keys = Set(terms.map(VocabularyReplacer.key(for:)))
        return words.first { word in
            entry?.words.contains { $0 === word } != true && keys.contains(VocabularyReplacer.key(for: word.term))
        }
    }

    func save(in context: ModelContext) {
        let terms = terms
        guard !terms.isEmpty else { return }
        var left = entry?.words ?? []
        let setsInsideWords = entry.map { $0.matchesInsideWords != matchesInsideWords } ?? true
        for term in terms {
            let key = VocabularyReplacer.key(for: term)
            if let index = left.firstIndex(where: { VocabularyReplacer.key(for: $0.term) == key }) {
                let word = left.remove(at: index)
                word.term = term
                word.replacement = trimmedSpelling
                if setsInsideWords { word.matchesInsideWords = matchesInsideWords }
            } else {
                let word = VocabularyWord(term: term, replacement: trimmedSpelling)
                word.matchesInsideWords = matchesInsideWords
                context.insert(word)
            }
        }
        left.forEach(context.delete)
    }
}

extension ModelContext {
    /// Puts the entries of a file in the dictionary.
    func add(_ file: VocabularyImport, replacesConflicts: Bool, to words: [VocabularyWord]) throws {
        for rule in file.added {
            let word = VocabularyWord(term: rule.term, replacement: rule.replacement)
            word.matchesInsideWords = rule.matchesInsideWords
            insert(word)
        }
        if replacesConflicts {
            let new = Dictionary(file.conflicts.map { ($0.id, $0.new) }, uniquingKeysWith: { first, _ in first })
            for word in words {
                guard let rule = new[VocabularyReplacer.key(for: word.term)] else { continue }
                word.replacement = rule.replacement
                word.matchesInsideWords = rule.matchesInsideWords
            }
        }
        try save()
    }
}
