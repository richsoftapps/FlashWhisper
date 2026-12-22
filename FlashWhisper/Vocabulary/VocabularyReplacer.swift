//
//  VocabularyReplacer.swift
//  FlashWhisper
//

import Foundation

/// Applies the user's vocabulary replacements to transcribed text.
///
/// All rules are compiled into one pattern and applied in a single pass, so
/// the output of one rule is never rewritten by another (`a → b` and `b → c`
/// turn "a" into "b", not "c"), and the result does not depend on rule order.
/// Build it once per set of rules and reuse it.
nonisolated struct VocabularyReplacer: Sendable {
    struct Rule: Sendable, Equatable {
        var term: String
        var replacement: String
    }

    /// Rules in matching priority, one capture group each in `regex`.
    private let rules: [Rule]
    private let regex: NSRegularExpression?

    var isEmpty: Bool { rules.isEmpty }

    init(rules: [Rule]) {
        let usable = Self.orderedRules(rules)
        let pattern = usable.map { "(" + Self.pattern(for: $0.term) + ")" }.joined(separator: "|")
        let regex = usable.isEmpty ? nil : try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
        self.regex = regex
        self.rules = regex == nil ? [] : usable
    }

    /// Returns `text` with every rule applied.
    func apply(to text: String) -> String {
        guard let regex else { return text }
        // Hangul and accented letters can arrive decomposed; the terms are composed.
        let text = text.precomposedStringWithCanonicalMapping
        var result = ""
        var position = text.startIndex
        regex.enumerateMatches(in: text, range: NSRange(text.startIndex..., in: text)) { match, _, _ in
            guard let match, let range = Range(match.range, in: text),
                  let index = rules.indices.first(where: { match.range(at: $0 + 1).location != NSNotFound })
            else { return }
            result += text[position..<range.lowerBound]
            result += rules[index].replacement
            position = range.upperBound
        }
        result += text[position...]
        return result
    }

    /// Returns `transcript` with every rule applied to its text and segments.
    func apply(to transcript: Transcript) -> Transcript {
        guard !isEmpty else { return transcript }
        var transcript = transcript
        transcript.text = apply(to: transcript.text)
        for index in transcript.segments.indices {
            transcript.segments[index].text = apply(to: transcript.segments[index].text)
        }
        return transcript
    }

    /// Timed text for speaker identification, relative to the start of the recording.
    func timedSegments(of transcript: Transcript, offset: TimeInterval = 0) -> [Transcript.Segment] {
        transcript.segments.compactMap { segment in
            let text = apply(to: segment.text).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return Transcript.Segment(text: text, start: segment.start + offset, end: segment.end + offset)
        }
    }

    /// Identifies a term for duplicate checks: two terms with the same key
    /// match the same text.
    static func key(for term: String) -> String {
        collapsingWhitespace(term).lowercased()
    }

    /// Reads one replacement per line: `from -> to` (also `→`, a comma or a tab).
    /// Skips lines without both sides.
    static func parse(_ contents: String) -> [Rule] {
        contents.split(whereSeparator: \.isNewline).compactMap { line in
            var parts = [String(line)]
            for separator in ["->", "→", "\t", ","] where line.contains(separator) {
                parts = line.components(separatedBy: separator)
                break
            }
            let term = collapsingWhitespace(parts[0])
            let replacement = parts.dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespaces)
            return term.isEmpty || replacement.isEmpty ? nil : Rule(term: term, replacement: replacement)
        }
    }

    // MARK: Pattern

    /// Longer terms win. Count each term once and keep input order within a length.
    private static func orderedRules(_ rules: [Rule]) -> [Rule] {
        var seen = Set<String>()
        var byLength: [Int: [Rule]] = [:]
        var longest = 0
        for rule in rules {
            let term = collapsingWhitespace(rule.term)
            guard !term.isEmpty, seen.insert(term.lowercased()).inserted else { continue }
            let length = term.count
            longest = max(longest, length)
            byLength[length, default: []].append(Rule(term: term, replacement: rule.replacement))
        }
        var ordered: [Rule] = []
        ordered.reserveCapacity(seen.count)
        for length in stride(from: longest, through: 1, by: -1) {
            if let group = byLength[length] { ordered.append(contentsOf: group) }
        }
        return ordered
    }

    /// Letters and digits of scripts that separate words with spaces. Chinese,
    /// Japanese, Thai and similar scripts do not, and Korean attaches particles
    /// to the word, so those never count as a word edge.
    private static let wordCharacter =
        #"[[\p{L}\p{N}]&&[^\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}\p{Thai}\p{Lao}\p{Khmer}\p{Myanmar}]]"#

    /// A pattern that matches `term` with any amount of whitespace between its
    /// words, and only at a word edge on each side that starts or ends with a
    /// word character, so "cat" leaves "category" alone.
    private static func pattern(for term: String) -> String {
        var pattern = term.split(separator: " ")
            .map { NSRegularExpression.escapedPattern(for: String($0)) }
            .joined(separator: #"\s+"#)
        if let first = term.first, isWordCharacter(first) {
            pattern = "(?<!\(wordCharacter))" + pattern
        }
        if let last = term.last, isWordCharacter(last) {
            pattern += "(?!\(wordCharacter))"
        }
        return pattern
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        String(character).range(of: wordCharacter, options: .regularExpression) != nil
    }

    /// Composed form, trimmed, with each run of whitespace as one space.
    private static func collapsingWhitespace(_ string: String) -> String {
        string.precomposedStringWithCanonicalMapping
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}
