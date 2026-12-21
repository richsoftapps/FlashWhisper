//
//  TranscriptExporter.swift
//  FlashWhisper
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What an imported file can be saved as, and how each is written.
enum TranscriptExport: CaseIterable, Identifiable {
    /// The transcript, one line per segment.
    case text
    /// The transcript in speaker turns, each under the speaker's name and times.
    case textWithSpeakers
    /// SubRip subtitles, one cue per segment.
    case subtitles
    /// A copy of the kept audio, in the format it was imported in.
    case audio

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .text: "Text (.txt)"
        case .textWithSpeakers: "Text with Speakers (.txt)"
        case .subtitles: "Subtitles (.srt)"
        case .audio: "Audio"
        }
    }

    var symbolName: String {
        switch self {
        case .text: "doc.text"
        case .textWithSpeakers: "person.2"
        case .subtitles: "captions.bubble"
        case .audio: "waveform"
        }
    }

    /// Whether the file has what this format is made from.
    func isAvailable(for file: ImportedFile) -> Bool {
        switch self {
        case .text: !file.transcript.isEmpty
        case .textWithSpeakers: file.segments.contains { $0.speaker != nil }
        case .subtitles: file.segments.contains(where: Self.isValidCue)
        case .audio: TranscriptExport.audioURL(of: file) != nil
        }
    }

    /// Asks where to save, then writes the file there.
    /// - Returns: A message if writing failed, `nil` on success or cancel.
    func save(_ file: ImportedFile) async -> String? {
        let audioURL = TranscriptExport.audioURL(of: file)
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        let fileExtension = switch self {
        case .text, .textWithSpeakers: "txt"
        case .subtitles: "srt"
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
                try TranscriptExport.speakerText(from: file.segments, names: file.speakerNames)
                    .write(to: destination, atomically: true, encoding: .utf8)
            case .subtitles:
                try TranscriptExport.subtitles(from: file.segments)
                    .write(to: destination, atomically: true, encoding: .utf8)
            case .audio:
                guard let audioURL else { return nil }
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
    nonisolated static func plainText(of file: ImportedFile) -> String {
        let lines = file.segments
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return lines.isEmpty ? file.transcript : lines.joined(separator: "\n")
    }

    /// Turns under a "[Name] 0:05 ~ 0:12" line each, with a blank line between.
    nonisolated static func speakerText(from segments: [Transcript.Segment], names: [Int: String]) -> String {
        let showsHours = (segments.map(\.end).max() ?? 0) >= 3600
        var blocks: [String] = []
        var turn: (speaker: Int, start: TimeInterval, end: TimeInterval, lines: [String])?

        func flush() {
            guard let turn, !turn.lines.isEmpty else { return }
            let name = SpeakerStyle.name(for: turn.speaker, in: names)
            let times = "\(time(turn.start, showsHours: showsHours)) ~ \(time(turn.end, showsHours: showsHours))"
            blocks.append("[\(name)] \(times)\n" + turn.lines.joined(separator: "\n"))
        }
        for segment in segments {
            // A segment nobody was matched to stays with the turn it is in.
            let speaker = segment.speaker ?? turn?.speaker ?? 0
            if speaker != turn?.speaker {
                flush()
                turn = (speaker, segment.start, segment.end, [])
            }
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let previousEnd = turn?.end {
                turn?.end = max(previousEnd, segment.end)
                if !text.isEmpty { turn?.lines.append(text) }
            }
        }
        flush()
        return blocks.joined(separator: "\n\n")
    }

    /// SubRip cues, numbered from 1. Segments without text or a length are
    /// left out, as players reject them.
    nonisolated static func subtitles(from segments: [Transcript.Segment]) -> String {
        segments
            .filter(isValidCue)
            .enumerated()
            .map { index, segment in
                // A blank line would end the cue early.
                let text = segment.text
                    .split(whereSeparator: \.isNewline)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                    .joined(separator: "\n")
                return "\(index + 1)\n\(cueTime(segment.start)) --> \(cueTime(segment.end))\n\(text)\n\n"
            }
            .joined()
    }

    // MARK: Pieces

    nonisolated private static func isValidCue(_ segment: Transcript.Segment) -> Bool {
        segment.start.isFinite && segment.end.isFinite && segment.start >= 0 && segment.end > segment.start
            && !segment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The kept audio, if the file has any and it is still on disk.
    nonisolated private static func audioURL(of file: ImportedFile) -> URL? {
        guard let url = ImportedAudioStore.url(forFileNamed: file.audioFileName),
              FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
        return url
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
