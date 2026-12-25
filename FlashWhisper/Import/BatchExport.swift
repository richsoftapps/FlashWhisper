import SwiftData
import SwiftUI

nonisolated struct ExportDocument: Sendable {
    let name: String
    let suffix: String
    let data: Data
    var contents: String { String(decoding: data, as: UTF8.self) }
    let omittedSentences: Int

    @MainActor init?(_ recording: any SavedTranscript, format: TranscriptExport) {
        guard format.isAvailable(for: recording) else { return nil }
        omittedSentences = format == .webVTT || format == .subtitles ? recording.document.omittedSentences : 0
        name = TranscriptExport.fileName(for: recording.title)
        switch format {
        case .markdown:
            suffix = "md"
            data = Data(TranscriptExport.markdown(of: recording).utf8)
        case .webVTT, .subtitles:
            suffix = format == .webVTT ? "vtt" : "srt"
            data = Data(TranscriptExport.subtitles(from: recording.segments, webVTT: format == .webVTT).utf8)
        case .text:
            suffix = "txt"
            data = Data(TranscriptExport.plainText(of: recording).utf8)
        case .pdf, .word:
            guard let pages = try? format == .pdf ? TranscriptPages.pdf(of: recording) : TranscriptPages.word(of: recording)
            else { return nil }
            suffix = format == .pdf ? "pdf" : "docx"
            data = pages
        case .audio, .textWithSpeakers:
            return nil
        }
    }

    /// Reserve the destination exclusively. This also protects against concurrent watchers.
    @concurrent
    @discardableResult
    func write(in folder: URL) async throws -> URL {
        var stem = name.trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespacesAndNewlines))
        if stem.isEmpty { stem = "Transcript" }
        while stem.utf8.count > 210 { stem.removeLast() }
        for index in 1...10000 {
            try Task.checkCancellation()
            let label = index == 1 ? stem : "\(stem) (\(index))"
            let target = folder.appendingPathComponent(label).appendingPathExtension(suffix)
            do {
                try data.write(to: target, options: .withoutOverwriting)
                return target
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                continue
            }
        }
        throw CocoaError(.fileWriteFileExists)
    }
}

struct BatchExportMenu: View {
    let selection: RecordingSelection
    @State private var result: String?
    @State private var exporting = false

    var body: some View {
        Menu {
            ForEach([TranscriptExport.markdown, .pdf, .word, .webVTT, .subtitles, .text]) { format in
                Button {
                    let files = selection.selected.reversed().map(\.recording)
                    Task { await export(files, format: format) }
                } label: {
                    Label(format.title, systemImage: format.symbolName)
                }
            }
        } label: {
            Image(systemName: exporting ? "hourglass" : "square.and.arrow.up")
        }
        .barTip("Export selected recordings")
        .disabled(exporting)
        .alert("Export Results", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
            Button("OK") { result = nil }
        } message: {
            Text(verbatim: result ?? "")
        }
    }

    private func export(_ files: [any SavedTranscript], format: TranscriptExport) async {
        exporting = true
        defer { exporting = false }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Export")
        guard await panel.begin() == .OK, let folder = panel.url else { return }
        var saved = 0, omitted = 0
        var skipped = 0
        var problems: [String] = []
        for file in files {
            guard !file.isDeleted, let document = ExportDocument(file, format: format) else {
                skipped += 1
                continue
            }
            do {
                try await document.write(in: folder)
                saved += 1
                omitted += document.omittedSentences
            } catch {
                problems.append("\(document.name) — \(error.localizedDescription)")
            }
        }
        let message = String(localized: "\(saved) saved, \(skipped) without matching content, \(problems.count) failed.")
        result = ([message, TranscriptExport.omissionMessage(omitted)].compactMap { $0 } + problems.prefix(3)).joined(separator: "\n")
    }
}
