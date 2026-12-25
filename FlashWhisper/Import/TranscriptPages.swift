//
//  TranscriptPages.swift
//  FlashWhisper
//

import AppKit
import CoreText

/// A transcript laid out for paper: black text, the title and the speakers in bold.
enum TranscriptPages {
    static func word(of file: any SavedTranscript) throws -> Data {
        let text = text(of: file)
        return try text.data(
            from: NSRange(location: 0, length: text.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML, .title: TranscriptExport.heading(of: file)]
        )
    }

    static func pdf(of file: any SavedTranscript) throws -> Data {
        let data = NSMutableData()
        // Letter where it is used, A4 elsewhere.
        var page = Locale.current.measurementSystem == .us
            ? CGRect(x: 0, y: 0, width: 612, height: 792) : CGRect(x: 0, y: 0, width: 595, height: 842)
        let info = [kCGPDFContextTitle: TranscriptExport.heading(of: file)] as CFDictionary
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &page, info)
        else { throw CocoaError(.fileWriteUnknown) }
        let text = text(of: file)
        let setter = CTFramesetterCreateWithAttributedString(text)
        let area = CGPath(rect: page.insetBy(dx: 64, dy: 64), transform: nil)
        var start = 0
        while start < text.length {
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: start, length: 0), area, nil)
            let length = CTFrameGetVisibleStringRange(frame).length
            guard length > 0 else { throw CocoaError(.fileWriteUnknown) }
            context.beginPDFPage(nil)
            CTFrameDraw(frame, context)
            context.endPDFPage()
            start += length
        }
        context.closePDF()
        return data as Data
    }

    private static func text(of file: any SavedTranscript) -> NSAttributedString {
        let result = NSMutableAttributedString()
        func add(_ line: String, size: CGFloat = 11, isBold: Bool = false, before: CGFloat = 0, after: CGFloat = 4) {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 2
            style.paragraphSpacingBefore = before
            style.paragraphSpacing = after
            result.append(NSAttributedString(string: line + "\n", attributes: [
                .font: isBold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size),
                // Not the colour of text on screen, which is white in dark mode.
                .foregroundColor: NSColor.black, .paragraphStyle: style,
            ]))
        }
        add(TranscriptExport.heading(of: file), size: 18, isBold: true)
        add(TranscriptExport.details(of: file).joined(separator: " · "), after: 14)
        let bookmarks = TranscriptExport.bookmarkLines(of: file)
        if !bookmarks.isEmpty {
            add(String(localized: "Bookmarks"), size: 13, isBold: true)
            for line in bookmarks { add(line) }
        }
        for line in TranscriptExport.lines(of: file) {
            add(line.text, isBold: line.isSpeaker, before: line.isSpeaker ? 10 : 0)
        }
        return result
    }
}
