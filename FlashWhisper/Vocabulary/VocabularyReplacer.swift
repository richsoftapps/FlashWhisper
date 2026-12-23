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
        var matchesInsideWords = false
    }

    /// Rules in matching priority, one capture group each in `regex`.
    private let rules: [Rule]
    private let regex: NSRegularExpression?

    var isEmpty: Bool { rules.isEmpty }

    init(rules: [Rule]) {
        let usable = Self.orderedRules(rules)
        let pattern = usable.map { "(" + Self.pattern(for: $0) + ")" }.joined(separator: "|")
        let regex = usable.isEmpty ? nil : try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
        self.regex = regex
        self.rules = regex == nil ? [] : usable
    }

    private func forEachMatch(in text: String, _ visit: @escaping (Range<String.Index>, String) -> Void) {
        guard let regex else { return }
        regex.enumerateMatches(in: text, range: NSRange(text.startIndex..., in: text)) { match, _, _ in
            guard let match, let range = Range(match.range, in: text),
                  let index = rules.indices.first(where: { match.range(at: $0 + 1).location != NSNotFound })
            else { return }
            visit(range, rules[index].replacement)
        }
    }

    func apply(to text: String) -> String {
        guard !isEmpty else { return text }
        let text = text.precomposedStringWithCanonicalMapping
        var result = ""
        var position = text.startIndex
        forEachMatch(in: text) { range, replacement in
            result += text[position..<range.lowerBound]
            result += replacement
            position = range.upperBound
        }
        result += text[position...]
        return result
    }

    /// Map timing cuts onto the actual words. A model can cut inside a name,
    /// where joining the cues with a space would create a false word boundary.
    func apply(to source: Transcript, offset: TimeInterval = 0) -> Transcript {
        let segments: [Transcript.Segment] = source.segments.compactMap {
            let text = $0.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return .init(text: text.precomposedStringWithCanonicalMapping, start: $0.start + offset,
                         end: $0.end + offset, speaker: $0.speaker)
        }
        let body = source.text.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        guard !isEmpty, !segments.isEmpty else {
            return Transcript(text: apply(to: body), segments: segments, language: source.language)
        }
        // If timings cover only part of the transcript, preserve the complete body separately.
        let joined = segments.map(\.text).joined(separator: " ")
        let complete = joined.filter { !$0.isWhitespace } == body.filter { !$0.isWhitespace }
        let original = complete ? body : joined
        var cursor = original.startIndex
        let ends = segments.map { segment in
            for character in segment.text where !character.isWhitespace {
                while cursor != original.endIndex, original[cursor].isWhitespace {
                    original.formIndex(after: &cursor)
                }
                if cursor != original.endIndex { original.formIndex(after: &cursor) }
            }
            return cursor
        }

        var cues: [Transcript.Segment] = []
        var corrected = "", line = ""
        var first = 0, last = 0
        cursor = original.startIndex
        func finishLine() {
            line += original[cursor..<ends[last]]
            corrected += line
            let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                cues.append(.init(text: text, start: segments[first].start,
                                  end: segments[first...last].reduce(segments[last].end) { max($0, $1.end) },
                                  speaker: segments[first].speaker))
            }
            cursor = ends[last]
            line = ""
            last += 1
            first = last
        }

        // Consume each accepted replacement exactly once for both text and subtitles.
        forEachMatch(in: original) { range, replacement in
            while last < ends.count, ends[last] <= range.lowerBound { finishLine() }
            guard last < ends.count else { return }
            var target = last
            while ends[target] < range.upperBound {
                guard target + 1 < segments.count else { return }
                let left = segments[target], right = segments[target + 1]
                guard left.speaker == right.speaker, right.start - left.end <= 1 else { return }
                target += 1
            }
            last = target
            line += original[cursor..<range.lowerBound]
            line += replacement
            cursor = range.upperBound
        }
        while last < ends.count { finishLine() }
        return Transcript(text: complete ? corrected : apply(to: body), segments: cues, language: source.language)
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
            byLength[length, default: []].append(Rule(term: term, replacement: rule.replacement, matchesInsideWords: rule.matchesInsideWords))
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
    private static func pattern(for rule: Rule) -> String {
        let term = rule.term
        var pattern = term.split(separator: " ")
            .map { NSRegularExpression.escapedPattern(for: String($0)) }
            .joined(separator: #"\s+"#)
        if rule.matchesInsideWords { return pattern }
        if term.prefix(1).range(of: #"\p{Hangul}"#, options: .regularExpression) != nil {
            pattern = #"(?<![\p{Hangul}\p{Latin}\p{N}])"# + pattern
        }
        if term.suffix(1).range(of: #"\p{Hangul}"#, options: .regularExpression) != nil {
            // A trailing particle is part of the surrounding sentence, never the replacement.
            let particle = "에서|에게|으로|까지|부터|처럼|보다|한테|하고|이라|라고|입니다|이다|인데|이고|이며|이랑|랑|은|는|이|가|을|를|에|의|와|과|도|로|만|께|이나|나"
            pattern += "(?=(?:(?:\(particle)){1,3})?(?![\\p{Hangul}\\p{Latin}\\p{N}]))"
        }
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
