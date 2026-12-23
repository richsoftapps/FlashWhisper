//
//  TranscriptDiff.swift
//  FlashWhisper
//

import Foundation

/// Two transcripts of one recording side by side, in passages of about a
/// sentence, with the words that differ marked.
nonisolated struct TranscriptDiff: Sendable, Equatable {
    enum Mark: Sendable { case same, punctuation, wording }

    struct Piece: Sendable, Equatable {
        var text: String
        var mark: Mark
    }

    struct Side: Sendable, Equatable {
        var pieces: [Piece] = []
        var speaker: Int?
    }

    struct Passage: Sendable, Equatable, Identifiable {
        let id: Int
        var original = Side()
        var new = Side()
        /// Where it is in the audio, or `nil` where the text has no times.
        var start: TimeInterval?
        var end: TimeInterval?
        /// The most that differs in it.
        var mark = Mark.same
        /// Whether it is the first of a speaker's turn.
        var startsTurn = false
    }

    private(set) var passages: [Passage] = []
    /// What to step through: passages worded differently, or without any,
    /// those that differ in punctuation.
    private(set) var changed: [Int] = []
    private(set) var differs = Mark.same

    @concurrent
    static func make(original: Transcript, new: Transcript) async -> TranscriptDiff {
        TranscriptDiff(original: original, new: new)
    }

    init(original: Transcript, new: Transcript) {
        let old = Self.words(of: original), new = Self.words(of: new)
        var builder = Builder(old: old, new: new)
        var i = 0, j = 0
        for (nextOld, nextNew) in Self.matches(old.map(\.key), new.map(\.key)) + [(old.count, new.count)] {
            // What only one of them has, in the order it was said.
            while i < nextOld || j < nextNew {
                let takesOld = j >= nextNew || (i < nextOld && old[i].time <= new[j].time)
                if takesOld { builder.add(old: i); i += 1 } else { builder.add(new: j); j += 1 }
            }
            if i < old.count, j < new.count { builder.add(old: i, new: j) }
            i += 1
            j += 1
        }
        passages = builder.finished()
        differs = passages.contains { $0.mark == .wording } ? .wording
            : passages.contains { $0.mark == .punctuation } ? .punctuation : .same
        if differs != .same { changed = passages.filter { $0.mark == differs }.map(\.id) }
    }

    // MARK: Words

    struct Word {
        var text: String
        /// What it is compared by: without capitals and punctuation.
        var key: String
        let followsSpace: Bool
        let speaker: Int?
        let start: TimeInterval?
        let end: TimeInterval?
        /// Seconds, or a guess for text without times.
        let time: TimeInterval

        var isPunctuation: Bool { !text.contains { $0.isLetter || $0.isNumber } }
        var endsSentence: Bool { text.last { !"\"'”’»)」』".contains($0) }.map { ".?!…。？！".contains($0) } ?? false }
    }

    static func words(of transcript: Transcript) -> [Word] {
        let document = TranscriptDocument(text: transcript.text, segments: transcript.segments)
        var words: [Word] = []
        var end: String.Index?
        var latest = 0.0
        for part in document.parts {
            let segment = part.segment.map { document.segments[$0] }
            let line = document.text[part.range]
            let length = Double(max(line.utf8.count, 1))
            // A cue can end in the middle of a word.
            var continues = end == part.range.lowerBound
            var spaced = true
            var current = ""
            var offset = 0

            func flush() {
                guard !current.isEmpty else { return }
                if continues, let last = words.last,
                   !Self.standsAlone(last.text.last), !Self.standsAlone(current.first) {
                    words[words.count - 1].text += current
                    words[words.count - 1].key = Self.key(of: words[words.count - 1].text)
                } else {
                    if let segment {
                        latest = segment.start + (segment.end - segment.start) * Double(offset - current.utf8.count) / length
                    }
                    words.append(Word(
                        text: current, key: Self.key(of: current), followsSpace: spaced && !continues,
                        speaker: segment?.speaker, start: segment?.start, end: segment?.end, time: latest
                    ))
                }
                continues = false
                spaced = false
                current = ""
            }
            for character in line {
                if character.isWhitespace {
                    flush()
                    spaced = true
                    continues = false
                } else {
                    // Chinese and Japanese have no spaces: compare by character.
                    let isWordLike = character.isLetter || character.isNumber
                    if isWordLike, Self.standsAlone(character) || Self.standsAlone(current.last { $0.isLetter }) { flush() }
                    current.append(character)
                }
                offset += character.utf8.count
            }
            flush()
            end = part.range.upperBound
        }
        return words
    }

    private static func key(of text: String) -> String {
        let key = text.lowercased().filter { $0.isLetter || $0.isNumber }
        return key.isEmpty ? text : key
    }

    private static func standsAlone(_ character: Character?) -> Bool {
        guard let value = character?.unicodeScalars.first?.value else { return false }
        return (0x3040...0x30FF).contains(value) || (0x3400...0x9FFF).contains(value)
    }

    // MARK: Matching

    /// The largest stretch that is compared word by word. The time that takes
    /// grows with the square of what differs.
    private static let longestGap = 3_000

    /// Pairs of positions with the same word, both ascending. Words that each
    /// side has once are paired first, which cuts hours of speech into short
    /// stretches to compare. Where every word comes back, runs of three do that.
    static func matches(_ old: [String], _ new: [String], run: Int = 1) -> [(Int, Int)] {
        var result: [(Int, Int)] = []
        var i = 0, j = 0
        for (nextOld, nextNew) in anchors(runs(of: run, in: old), runs(of: run, in: new)) + [(old.count, new.count)] {
            if nextOld - i + nextNew - j > longestGap, run == 1 {
                result += matches(Array(old[i..<nextOld]), Array(new[j..<nextNew]), run: 3).map { ($0 + i, $1 + j) }
            } else {
                result += compare(old[i..<nextOld], new[j..<nextNew])
            }
            if nextOld < old.count, nextNew < new.count { result.append((nextOld, nextNew)) }
            i = min(nextOld + 1, old.count)
            j = min(nextNew + 1, new.count)
        }
        return result
    }

    /// Each word with the ones after it, up to `length` in all.
    private static func runs(of length: Int, in words: [String]) -> [String] {
        guard length > 1 else { return words }
        return words.indices.map { words[$0..<min($0 + length, words.count)].joined(separator: " ") }
    }

    private static func compare(_ old: ArraySlice<String>, _ new: ArraySlice<String>) -> [(Int, Int)] {
        guard !old.isEmpty, !new.isEmpty, old.count + new.count <= longestGap else { return [] }
        let difference = Array(new).difference(from: Array(old))
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removed.insert(old.startIndex + offset)
            case .insert(let offset, _, _): inserted.insert(new.startIndex + offset)
            }
        }
        return Array(zip(old.indices.filter { !removed.contains($0) }, new.indices.filter { !inserted.contains($0) }))
    }

    /// Words found once on each side, the longest run of them in one order.
    private static func anchors(_ old: [String], _ new: [String]) -> [(Int, Int)] {
        func single(_ words: [String]) -> [String: Int] {
            var places: [String: Int] = [:]
            for (index, word) in words.enumerated() { places[word] = places[word] == nil ? index : -1 }
            return places
        }
        let places = single(new), own = single(old)
        let pairs = old.enumerated().compactMap { index, word -> (Int, Int)? in
            guard own[word] == index, let place = places[word], place >= 0 else { return nil }
            return (index, place)
        }
        // Longest increasing subsequence of the places.
        var tails: [Int] = []
        var before = [Int?](repeating: nil, count: pairs.count)
        for index in pairs.indices {
            var low = 0, high = tails.count
            while low < high {
                let middle = (low + high) / 2
                if pairs[tails[middle]].1 < pairs[index].1 { low = middle + 1 } else { high = middle }
            }
            if low > 0 { before[index] = tails[low - 1] }
            if low == tails.count { tails.append(index) } else { tails[low] = index }
        }
        var result: [(Int, Int)] = []
        var next = tails.last
        while let index = next {
            result.append(pairs[index])
            next = before[index]
        }
        return result.reversed()
    }

    // MARK: Passages

    private struct Builder {
        let old: [Word]
        let new: [Word]
        private var passages: [Passage] = []
        private var current = Passage(id: 0)
        private var count = 0
        /// Whether both sides have come to the end of a sentence.
        private var isComplete = false

        /// Past this many words any sentence end will do, and past the second any word.
        private static let long = 50
        private static let longest = 110

        init(old: [Word], new: [Word]) {
            self.old = old
            self.new = new
        }

        mutating func add(old i: Int? = nil, new j: Int? = nil) {
            let left = i.map { old[$0] }, right = j.map { new[$0] }
            func changes(_ word: Word?, _ side: Side) -> Bool {
                guard let word, !side.pieces.isEmpty else { return false }
                return word.speaker != side.speaker
            }
            if isComplete || changes(left, current.original) || changes(right, current.new) { flush() }

            let mark: Mark
            if let left, let right {
                mark = left.text == right.text ? .same : .punctuation
            } else {
                mark = (left ?? right)?.isPunctuation == true ? .punctuation : .wording
            }
            if let left { Self.append(left, mark, to: &current.original) }
            if let right { Self.append(right, mark, to: &current.new) }
            if mark == .wording || current.mark == .same { current.mark = mark }
            for word in [left, right].compactMap(\.self) {
                if let start = word.start { current.start = min(current.start ?? start, start) }
                if let end = word.end { current.end = max(current.end ?? end, end) }
            }
            count += 1
            let ends = [left, right].compactMap(\.self).map(\.endsSentence)
            isComplete = (ends.count == 2 && ends.allSatisfy(\.self))
                || (count >= Self.long && ends.contains(true)) || count >= Self.longest
        }

        private static func append(_ word: Word, _ mark: Mark, to side: inout Side) {
            let space = word.followsSpace && !side.pieces.isEmpty ? " " : ""
            if side.pieces.isEmpty { side.speaker = word.speaker }
            if let last = side.pieces.last, last.mark == mark {
                side.pieces[side.pieces.count - 1].text += space + word.text
            } else {
                // The space between a marked word and a plain one is plain.
                if !space.isEmpty {
                    if side.pieces[side.pieces.count - 1].mark == .same {
                        side.pieces[side.pieces.count - 1].text += space
                    } else {
                        side.pieces.append(Piece(text: space, mark: .same))
                    }
                }
                if let last = side.pieces.last, last.mark == mark {
                    side.pieces[side.pieces.count - 1].text += word.text
                } else {
                    side.pieces.append(Piece(text: word.text, mark: mark))
                }
            }
        }

        private mutating func flush() {
            guard count > 0 else { return }
            let last = passages.last
            func isNew(_ side: Side, _ before: Side?) -> Bool {
                side.speaker != nil && side.speaker != before?.speaker
            }
            current.startsTurn = isNew(current.original, last?.original) || isNew(current.new, last?.new)
            passages.append(current)
            current = Passage(id: passages.count)
            count = 0
            isComplete = false
        }

        mutating func finished() -> [Passage] {
            flush()
            return passages
        }
    }
}
