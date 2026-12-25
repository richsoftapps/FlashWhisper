//
//  TranscriptExporter.swift
//  FlashWhisper
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What a recording can be saved as, and how each is written.
enum TranscriptExport: CaseIterable, Identifiable {
    /// The transcript, one line per segment.
    case text
    /// The transcript in speaker turns, each under the speaker's name and times.
    case textWithSpeakers
    /// The title, date and transcript, for a notes app such as Obsidian.
    case markdown
    case pdf
    case word
    /// SubRip subtitles, one cue per segment.
    case subtitles
    case webVTT
    /// A copy of the kept audio, in the format it was imported in.
    case audio

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .text: "Text (.txt)"
        case .textWithSpeakers: "Text with Speakers (.txt)"
        case .markdown: "Markdown (.md)"
        case .pdf: "PDF (.pdf)"
        case .word: "Word (.docx)"
        case .subtitles: "Subtitles (.srt)"
        case .webVTT: "WebVTT (.vtt)"
        case .audio: "Audio"
        }
    }

    var symbolName: String {
        switch self {
        case .text: "doc.text"
        case .textWithSpeakers: "person.2"
        case .markdown: "text.document"
        case .pdf, .word: "doc.richtext"
        case .subtitles, .webVTT: "captions.bubble"
        case .audio: "waveform"
        }
    }

    /// Whether the file has what this format is made from.
    func isAvailable(for file: any SavedTranscript) -> Bool {
        switch self {
        case .text, .markdown, .pdf, .word: !file.transcript.isEmpty
        case .textWithSpeakers: file.segments.contains { $0.speaker != nil }
        case .subtitles, .webVTT: file.segments.contains(where: Self.isValidCue)
        case .audio: file.existingAudioURL != nil
        }
    }

    /// Asks where to save, then writes the file there.
    /// - Returns: A message if writing failed, `nil` on success or cancel.
    func save(_ file: any SavedTranscript) async -> String? {
        let audioURL = file.existingAudioURL
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        if self == .subtitles || self == .webVTT {
            panel.message = Self.omissionMessage(file.document.omittedSentences) ?? ""
        }
        let fileExtension = switch self {
        case .text, .textWithSpeakers: "txt"
        case .markdown: "md"
        case .pdf: "pdf"
        case .word: "docx"
        case .subtitles: "srt"
        case .webVTT: "vtt"
        case .audio: audioURL?.pathExtension ?? ""
        }
        panel.nameFieldStringValue = TranscriptExport.fileName(for: file.title)
            + (fileExtension.isEmpty ? "" : "." + fileExtension)
        if let type = UTType(filenameExtension: fileExtension) {
            panel.allowedContentTypes = [type]
        }

        let response: NSApplication.ModalResponse = if let window = NSApp.keyWindow {
            await panel.beginSheetModal(for: window)
        } else {
            await panel.begin()
        }
        guard response == .OK, let destination = panel.url else { return nil }

        do {
            switch self {
            case .text:
                try TranscriptExport.plainText(of: file).write(to: destination, atomically: true, encoding: .utf8)
            case .textWithSpeakers:
                try file.document.render(timed: { Self.speakerText(from: $0, names: file.speakerNames) })
                    .write(to: destination, atomically: true, encoding: .utf8)
            case .markdown:
                try TranscriptExport.markdown(of: file).write(to: destination, atomically: true, encoding: .utf8)
            case .pdf:
                try TranscriptPages.pdf(of: file).write(to: destination, options: .atomic)
            case .word:
                try TranscriptPages.word(of: file).write(to: destination, options: .atomic)
            case .subtitles, .webVTT:
                try TranscriptExport.subtitles(from: file.segments, webVTT: self == .webVTT)
                    .write(to: destination, atomically: true, encoding: .utf8)
            case .audio:
                guard let audioURL,
                      destination.resolvingSymlinksInPath() != audioURL.resolvingSymlinksInPath() else { return nil }
                // The panel has already asked before replacing a file.
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.copyItem(at: audioURL, to: destination)
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: Formats

    /// One line per segment, or the whole text for a file without segments.
    static func plainText(of file: any SavedTranscript) -> String {
        guard !file.segments.isEmpty else { return file.transcript }
        return file.document.render(separator: "\n", timed: { $0.map(\.text).joined(separator: "\n") })
    }

    static func omissionMessage(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        if count == 1 { return String(localized: "Subtitles omit one sentence without timing.") }
        return String(localized: "Subtitles omit \(count) sentences without timing.")
    }

    /// Turns under a "[Name] 0:05 ~ 0:12" line each, with a blank line between.
    nonisolated static func speakerText(from segments: [Transcript.Segment], names: [Int: String]) -> String {
        let showsHours = showsHours(for: segments)
        return turns(in: segments).map { turn in
            let name = SpeakerStyle.name(for: turn.speaker, in: names)
            let times = "\(time(turn.start, showsHours: showsHours)) ~ \(time(turn.end, showsHours: showsHours))"
            return "[\(name)] \(times)\n" + turn.lines.joined(separator: "\n")
        }
        .joined(separator: "\n\n")
    }

    /// The title as a heading, when it was and how long it took, then the
    /// text: in speaker turns if the speakers are known.
    static func markdown(of file: any SavedTranscript) -> String {
        let segments = file.segments
        let body = segments.contains { $0.speaker != nil }
            ? file.document.render(timed: { markdownTurns(from: $0, names: file.speakerNames) },
                                   untimed: { markdownText($0.components(separatedBy: .newlines)) })
            : markdownText(plainText(of: file).components(separatedBy: .newlines))
        let title = heading(of: file)
        let details = details(of: file)
        let marks = bookmarkLines(of: file).map { "- " + $0 }
        let bookmarks = marks.isEmpty ? "" : "## \(String(localized: "Bookmarks"))\n\n" + marks.joined(separator: "\n") + "\n\n"
        return "# \(title)\n\n\(details.joined(separator: " · "))\n\n\(bookmarks)\(body)\n"
    }

    static func heading(of file: any SavedTranscript) -> String {
        file.title.split(whereSeparator: \.isNewline).joined(separator: " ")
    }

    /// When it was, and how long it took.
    static func details(of file: any SavedTranscript) -> [String] {
        var details = [file.recordedAt.formatted(date: .long, time: .shortened)]
        if file.duration >= 1 {
            details.append(time(file.duration, showsHours: file.duration >= 3600))
        }
        return details
    }

    static func bookmarkLines(of file: any SavedTranscript) -> [String] {
        let segments = file.segments
        return file.bookmarks.map { mark in
            let excerpt = mark.index(in: segments).map { segments[$0].text } ?? ""
            let label = mark.note.isEmpty ? excerpt : mark.note
            return "\(time(mark.time, showsHours: file.duration >= 3600)) · \(mark.kind.title) · \(label)"
        }
    }

    /// The text line by line, with the name and time over each speaker's turn.
    static func lines(of file: any SavedTranscript) -> [(text: String, isSpeaker: Bool)] {
        // Marks the lines that were not said. It cannot be in a transcript.
        let mark = "\u{1}"
        let segments = file.segments
        let text = segments.contains { $0.speaker != nil }
            ? file.document.render(separator: "\n", timed: { run in
                let showsHours = showsHours(for: run)
                return turns(in: run).map { turn in
                    mark + SpeakerStyle.name(for: turn.speaker, in: file.speakerNames)
                        + "  \(time(turn.start, showsHours: showsHours))\n" + turn.lines.joined(separator: "\n")
                }
                .joined(separator: "\n")
            })
            : plainText(of: file)
        return text.split(whereSeparator: \.isNewline).map { line in
            line.hasPrefix(mark) ? (String(line.dropFirst()), true) : (String(line), false)
        }
    }

    /// Turns under a "**Name** 0:05" line each, with a blank line between.
    nonisolated static func markdownTurns(from segments: [Transcript.Segment], names: [Int: String]) -> String {
        let showsHours = showsHours(for: segments)
        return turns(in: segments).map { turn in
            let name = SpeakerStyle.name(for: turn.speaker, in: names)
            return "**\(name)** \(time(turn.start, showsHours: showsHours))\n\n" + markdownText(turn.lines)
        }
        .joined(separator: "\n\n")
    }

    /// Each line as a paragraph, since Markdown joins lines that follow each other.
    nonisolated static func markdownText(_ lines: [String]) -> String {
        lines.map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            // Speech that starts like a heading, a quote or a list is not one.
            .map { $0.replacing(/^([#>+\-*]|\d+(?=[.)]\s))/) { match in
                match.output.1.first?.isNumber == true ? "\(match.output.1)\\" : "\\\(match.output.1)"
            } }
            .joined(separator: "\n\n")
    }

    private nonisolated struct Turn {
        let speaker: Int
        let start: TimeInterval
        var end: TimeInterval
        var lines: [String] = []
    }

    nonisolated private static func showsHours(for segments: [Transcript.Segment]) -> Bool {
        (segments.map(\.end).max() ?? 0) >= 3600
    }

    /// Segments one after the other by the same speaker, those without text left out.
    nonisolated private static func turns(in segments: [Transcript.Segment]) -> [Turn] {
        var turns: [Turn] = []
        var turn: Turn?

        func flush() {
            guard let turn, !turn.lines.isEmpty else { return }
            turns.append(turn)
        }
        for segment in segments {
            // A segment nobody was matched to stays with the turn it is in.
            let speaker = segment.speaker ?? turn?.speaker ?? 0
            if speaker != turn?.speaker {
                flush()
                turn = Turn(speaker: speaker, start: segment.start, end: segment.end)
            }
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let previousEnd = turn?.end {
                turn?.end = max(previousEnd, segment.end)
                if !text.isEmpty { turn?.lines.append(text) }
            }
        }
        flush()
        return turns
    }

    /// SubRip cues, numbered from 1. Segments without text or a length are
    /// left out, as players reject them.
    nonisolated static func subtitles(from segments: [Transcript.Segment], webVTT: Bool = false) -> String {
        func stamp(_ value: TimeInterval) -> String {
            let stamp = cueTime(value)
            return webVTT ? stamp.replacingOccurrences(of: ",", with: ".") : stamp
        }
        let header = webVTT ? "WEBVTT\n\n" : ""
        return header + segments
            .filter(isValidCue)
            .enumerated()
            .map { index, segment in
                // A blank line would end the cue early.
                let text = segment.text
                    .split(whereSeparator: \.isNewline)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                    .joined(separator: "\n")
                let payload = webVTT ? text.replacingOccurrences(of: "&", with: "&amp;")
                    .replacingOccurrences(of: "<", with: "&lt;")
                    .replacingOccurrences(of: ">", with: "&gt;") : text
                return "\(index + 1)\n\(stamp(segment.start)) --> \(stamp(segment.end))\n\(payload)\n\n"
            }
            .joined()
    }

    // MARK: Pieces

    nonisolated static func isValidCue(_ segment: Transcript.Segment) -> Bool {
        segment.start.isFinite && segment.end.isFinite && segment.start >= 0 && segment.end > segment.start
            && !segment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// A file name from a title: without the extension of the imported file,
    /// and without characters a file name cannot hold.
    nonisolated static func fileName(for title: String) -> String {
        var name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let fileExtension = (name as NSString).pathExtension
        if let type = UTType(filenameExtension: fileExtension), type.conforms(to: .audiovisualContent) {
            name = (name as NSString).deletingPathExtension
        }
        name = name.components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.newlines)).joined(separator: "-")
        return name.isEmpty ? String(localized: "Transcript") : String(name.prefix(100))
    }

    /// "1:05", or "1:02:05" for audio of an hour or more.
    nonisolated private static func time(_ seconds: TimeInterval, showsHours: Bool) -> String {
        Duration.seconds(seconds.rounded(.down))
            .formatted(.time(pattern: showsHours ? .hourMinuteSecond : .minuteSecond))
    }

    /// "00:01:05,250"
    nonisolated private static func cueTime(_ seconds: TimeInterval) -> String {
        let milliseconds = Int((seconds * 1000).rounded())
        return String(
            format: "%02d:%02d:%02d,%03d",
            milliseconds / 3_600_000, milliseconds / 60_000 % 60, milliseconds / 1000 % 60, milliseconds % 1000
        )
    }
}
