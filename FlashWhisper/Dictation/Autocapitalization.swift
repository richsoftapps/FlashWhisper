//
//  Autocapitalization.swift
//  FlashWhisper
//

import ApplicationServices
import Foundation

/// Fits the first letter of a dictation to the text it is inserted after.
nonisolated enum Autocapitalization {
    private static let sentenceEnds: Set<Character> = [".", "!", "?", "…", "。", "！", "？"]

    /// - Parameter preceding: The text just before the cursor, or `nil` when
    ///   it could not be read. The text is then left as it is.
    static func apply(to text: String, after preceding: String?) -> String {
        guard let preceding, let first = text.first, first.isLetter else { return text }

        let before = preceding.trimmingCharacters(in: .whitespaces)
        let startsSentence = before.last.map { $0.isNewline || sentenceEnds.contains($0) } ?? true
        if startsSentence {
            return first.uppercased() + text.dropFirst()
        }

        // Mid-sentence. "I" and words with a capital inside (NASA, iOS) stay as they are.
        let word = text.prefix { $0.isLetter || $0 == "'" || $0 == "’" }
        let isPronounI = word == "I" || word.hasPrefix("I'") || word.hasPrefix("I’")
        let isAcronym = word.dropFirst().first?.isUppercase == true
        guard !isPronounI, !isAcronym else { return text }
        return first.lowercased() + text.dropFirst()
    }

    /// The text just before the cursor in whichever field has keyboard focus.
    /// - Returns: `nil` when the app in front does not tell, or the app lacks
    ///   Accessibility access. Empty at the very start of a field.
    static func textBeforeCursor(limit: Int = 40) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let system = AXUIElementCreateSystemWide()
        // An app that is busy must not hold up the insert.
        AXUIElementSetMessagingTimeout(system, 0.25)

        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return nil }
        let element = focused as! AXUIElement

        var selection: CFTypeRef?
        var range = CFRange()
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &selection) == .success,
              let selection, CFGetTypeID(selection) == AXValueGetTypeID(),
              AXValueGetValue(selection as! AXValue, .cfRange, &range), range.location >= 0
        else { return nil }
        guard range.location > 0 else { return "" }

        let start = max(0, range.location - limit)
        var before = CFRange(location: start, length: range.location - start)
        var text: CFTypeRef?
        if let parameter = AXValueCreate(.cfRange, &before),
           AXUIElementCopyParameterizedAttributeValue(
               element, kAXStringForRangeParameterizedAttribute as CFString, parameter, &text
           ) == .success, let text = text as? String {
            return text
        }
        // Fields without ranged access: read all of it and cut.
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success,
              let value = value as? NSString, range.location <= value.length
        else { return nil }
        return value.substring(with: NSRange(location: before.location, length: before.length))
    }
}
