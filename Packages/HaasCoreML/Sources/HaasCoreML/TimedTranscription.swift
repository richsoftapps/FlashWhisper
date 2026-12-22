import Foundation

// FlashWhisper: this file is not in the original.

extension HaasTranscriber {
    /// A sentence with its position in the audio, in seconds.
    public struct TimedSentence: Sendable {
        public let text: String
        public let start: TimeInterval
        public let end: TimeInterval
    }

    /// The model finds a label only once it has heard some of it. This is how much later
    /// than the sound sentences began: the median over 60 Japanese FLEURS recordings.
    private static let labelDelay: TimeInterval = 0.28

    /// The sentences of mono float32 audio at `config.sampleRate`, in the default mode.
    ///
    /// The audio has to fit the longest window (30 seconds), and `prepare()` must have
    /// loaded the windows. Never suspends, so that an actor holding the transcriber runs
    /// one clip at a time.
    ///
    /// - Parameter vocabulary: words to boost, as in `transcribe`.
    public func timedSentences(in audio: [Float], vocabulary: Vocabulary? = nil) throws -> [TimedSentence] {
        let mel = try frontend.features(audio)
        guard mel.frames > 0 else { return [] }
        let encoded = try encoder.encodePrepared(mel: mel.values, frames: mel.frames)
        guard encoded.frames > 0 else { return [] }
        let sentences = timedSentences(encoded, seconds: Double(audio.count) / Double(config.sampleRate))
        guard let vocabulary, !vocabulary.isEmpty else { return sentences }
        let boosted = decoder.decode(
            projected: encoded.projected, frames: encoded.frames, mode: 0, boost: try boostingTree(vocabulary))
        let plain = sentences.map(\.text).joined()
        let text = BoostingGuard.choose(
            plain: plain, boosted: tokenizer.text(boosted),
            speech: BoostingGuard.hasSpeech(audio[...], sampleRate: config.sampleRate), vocabulary: vocabulary)
        return text == plain ? sentences : Self.rewrite(sentences, as: text)
    }

    /// `text`, which differs from the sentences' own in a few words, cut where they are cut.
    static func rewrite(_ sentences: [TimedSentence], as text: String) -> [TimedSentence] {
        let old = Array(sentences.map(\.text).joined().unicodeScalars), new = Array(text.unicodeScalars)
        let opcodes = SequenceMatcher(old, new).opcodes()
        /// The place in `new` of a place in `old`; the end of a changed part, inside one.
        func place(_ position: Int) -> Int {
            guard let opcode = opcodes.first(where: { position < $0.i2 }) else { return new.count }
            if position <= opcode.i1 { return opcode.j1 }
            return opcode.tag == .equal ? opcode.j1 + position - opcode.i1 : opcode.j2
        }
        var rewritten: [TimedSentence] = []
        var end = 0, from = 0
        for (index, sentence) in sentences.enumerated() {
            end += sentence.text.unicodeScalars.count
            let to = index == sentences.count - 1 ? new.count : max(place(end), from)
            let part = String(String.UnicodeScalarView(new[from..<to])).trimmingCharacters(in: .whitespacesAndNewlines)
            from = to
            if !part.isEmpty { rewritten.append(TimedSentence(text: part, start: sentence.start, end: sentence.end)) }
        }
        return rewritten
    }

    private func timedSentences(_ encoded: (projected: [Float], frames: Int), seconds length: Double) -> [TimedSentence] {
        let session = decoder.makeSession(mode: 0)
        var labels: [Int] = []
        session.decodeChunk(projected: encoded.projected, frameOffset: 0, frames: encoded.frames, labels: &labels)

        let secondsPerFrame = Double(config.subsampling * config.mel.hop) / Double(config.sampleRate)
        var sentences: [TimedSentence] = []
        var first = 0
        for index in labels.indices where index == labels.count - 1 || endsSentence(labels, at: index) {
            let range = first...index
            first = index + 1
            let text = tokenizer.text(Array(labels[range]))
            guard !text.isEmpty else { continue }
            // Punctuation takes up the pause around it, so it does not count.
            let spoken = range.filter { tokenizer.isSpoken(labels[$0]) }
            let start = session.labelFrames[spoken.first ?? range.lowerBound].lowerBound
            let end = session.labelFrames[spoken.last ?? range.upperBound].upperBound
            sentences.append(TimedSentence(
                text: text,
                start: min(max(Double(start) * secondsPerFrame - Self.labelDelay, sentences.last?.end ?? 0), length),
                end: min(Double(end) * secondsPerFrame, length)))
        }
        return sentences
    }

    /// Whether a sentence ends with the label at `index`. A closing quotation mark or
    /// another end mark after it still belongs to the sentence.
    private func endsSentence(_ labels: [Int], at index: Int) -> Bool {
        guard let last = tokenizer.scalars(of: labels[index]).last, Tokenizer.closing.contains(last) else { return false }
        if index + 1 < labels.count, let next = tokenizer.scalars(of: labels[index + 1]).first,
           Tokenizer.closing.contains(next)
        {
            return false
        }
        // Back over closing marks to the end mark, if there is one.
        for label in labels[...index].reversed() {
            for scalar in tokenizer.scalars(of: label).reversed() {
                if Tokenizer.endMarks.contains(scalar) { return true }
                if !Tokenizer.closing.contains(scalar) { return false }
            }
        }
        return false
    }
}

extension Tokenizer {
    static let endMarks: Set<Unicode.Scalar> = ["。", "？", "！", "?", "!"]
    static let closing: Set<Unicode.Scalar> = endMarks.union(["」", "』", "）", ")", "”"])

    func scalars(of label: Int) -> [Unicode.Scalar] {
        guard label < pieces.count, case .text(let scalars) = pieces[label] else { return [] }
        return scalars
    }

    /// Whether a label stands for sound: a letter, a digit or part of a character.
    func isSpoken(_ label: Int) -> Bool {
        guard label < pieces.count else { return false }
        switch pieces[label] {
        case .byte: return true
        case .control: return false
        case .text(let scalars):
            return scalars.contains { $0.properties.isAlphabetic || $0.properties.numericType != nil }
        }
    }
}
