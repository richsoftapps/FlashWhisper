//
//  LiveTranscriptText.swift
//  FlashWhisper
//

import SwiftUI

/// A text that keeps growing at its end, laid out in blocks.
///
/// One `Text` is laid out from the start each time it changes, which takes
/// 90 ms for an hour of speech, several times a second. In blocks, only the
/// last one changes.
struct LiveTranscriptText: View {
    let text: String

    var body: some View {
        // The line spacing around it, so that a new block looks like a new line.
        VStack(alignment: .leading, spacing: 4) {
            let blocks = LiveTextBlocks.split(text)
            ForEach(blocks.indices, id: \.self) { index in
                Text(verbatim: blocks[index])
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

nonisolated enum LiveTextBlocks {
    /// Sizes in bytes. A block ends at the first sentence end past `minimum`,
    /// or without one at the first space past `longest`, or anywhere past
    /// `limit` in a language written without either.
    private static let minimum = 1_000
    private static let longest = 3_000
    private static let limit = 5_000

    /// Cuts `text` into blocks. Where a block ends depends only on the text
    /// up to there, so blocks stay as they are while the text grows.
    static func split(_ text: String) -> [String] {
        var text = text
        text.makeContiguousUTF8()
        let utf8 = text.utf8
        var blocks: [String] = []
        var start = utf8.startIndex
        while let end = blockEnd(in: text, from: start) {
            blocks.append(text[start..<end].trimmingCharacters(in: .whitespacesAndNewlines))
            start = end
        }
        if start < utf8.endIndex || blocks.isEmpty {
            blocks.append(String(text[start...]))
        }
        return blocks
    }

    private static func blockEnd(in text: String, from start: String.Index) -> String.Index? {
        let utf8 = text.utf8
        guard var index = utf8.index(start, offsetBy: minimum, limitedBy: utf8.endIndex) else { return nil }
        var length = minimum
        // The three bytes before `index`, for "." and "。" alike.
        var last: UInt32 = 0
        while index < utf8.endIndex {
            let byte = utf8[index]
            let isSpace = byte == 0x20 || byte == 0x0A
            if isSpace, length >= longest || isTerminator(UInt8(truncatingIfNeeded: last)) {
                return utf8.index(after: index)
            }
            // "。", "！" and "？" are not followed by a space.
            if [0xE38082, 0xEFBC81, 0xEFBC9F].contains(last & 0xFFFFFF) {
                return index
            }
            // Only between characters, never inside one.
            if length >= limit, let boundary = index.samePosition(in: text) {
                return boundary
            }
            last = last << 8 | UInt32(byte)
            index = utf8.index(after: index)
            length += 1
        }
        return nil
    }

    private static func isTerminator(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: ".") || byte == UInt8(ascii: "?") || byte == UInt8(ascii: "!")
    }
}
