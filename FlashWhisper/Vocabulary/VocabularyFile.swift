//
//  VocabularyFile.swift
//  FlashWhisper
//

import SwiftUI
import UniformTypeIdentifiers

/// What a file would change in the dictionary, worked out before anything is.
nonisolated struct VocabularyImport: Identifiable, Sendable {
    /// An entry for text that the dictionary already writes in another way.
    struct Conflict: Identifiable, Sendable, Equatable {
        let current: VocabularyReplacer.Rule
        let new: VocabularyReplacer.Rule
        var id: String { VocabularyReplacer.key(for: new.term) }
    }

    let id = UUID()
    private(set) var added: [VocabularyReplacer.Rule] = []
    private(set) var conflicts: [Conflict] = []
    /// Entries the dictionary has already, or that the file has twice.
    private(set) var duplicates = 0
    /// Lines that are not an entry.
    private(set) var unreadable = 0

    var isEmpty: Bool { added.isEmpty && conflicts.isEmpty }

    init(contents: String, existing: [VocabularyReplacer.Rule]) {
        // The newest comes first and is the one in use.
        let current = Dictionary(
            existing.map { (VocabularyReplacer.key(for: $0.term), $0) }, uniquingKeysWith: { first, _ in first }
        )
        var seen = Set<String>()
        for line in contents.trimmingPrefix("\u{FEFF}").split(whereSeparator: \.isNewline) {
            if line.allSatisfy(\.isWhitespace) { continue }
            guard let rule = VocabularyFile.rule(from: String(line)) else {
                unreadable += 1
                continue
            }
            let key = VocabularyReplacer.key(for: rule.term)
            guard seen.insert(key).inserted else {
                duplicates += 1
                continue
            }
            if let current = current[key] {
                if current.replacement == rule.replacement {
                    duplicates += 1
                } else {
                    conflicts.append(Conflict(current: current, new: rule))
                }
            } else {
                added.append(rule)
            }
        }
    }
}

/// The dictionary as text: an entry a line, what was heard before how it is
/// spelled, or only the spelling.
nonisolated enum VocabularyFile {
    /// Marks an entry that also replaces inside other words, in a third column.
    private static let insideWords = "inside words"

    /// Reads `heard as -> spelling` (also `→` or a tab), `heard as,spelling`
    /// as in a CSV file, or a word by itself.
    static func rule(from line: String) -> VocabularyReplacer.Rule? {
        var fields: [String]
        if line.trimmingCharacters(in: .whitespaces).hasPrefix("\"") {
            guard let quoted = csvFields(of: line) else { return nil }
            fields = quoted
        } else if let separator = ["->", "→", "\t"].first(where: line.contains) {
            fields = line.components(separatedBy: separator)
            guard fields.count == 2 else { return nil }
        } else {
            guard let plain = csvFields(of: line) else { return nil }
            fields = plain
        }
        fields = fields.map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        var isInside = false
        if fields.count == 3, fields[2].lowercased() == insideWords {
            isInside = true
            fields.removeLast()
        }
        guard (1...2).contains(fields.count), fields.allSatisfy({ !$0.isEmpty }) else { return nil }
        return .init(term: fields[0], replacement: fields[fields.count - 1], matchesInsideWords: isInside)
    }

    static func csv(_ rules: [VocabularyReplacer.Rule]) -> String {
        rules.map { rule in
            ([rule.term, rule.replacement] + (rule.matchesInsideWords ? [insideWords] : []))
                .map { "\"" + $0.replacing("\"", with: "\"\"") + "\"" }
                .joined(separator: ",") + "\n"
        }.joined()
    }

    /// - Returns: `nil` if a quotation mark is not closed.
    private static func csvFields(of line: String) -> [String]? {
        var fields = [""]
        var isQuoted = false
        var rest = line[...]
        while let character = rest.popFirst() {
            if isQuoted {
                if character != "\"" {
                    fields[fields.count - 1].append(character)
                } else if rest.first == "\"" {
                    rest.removeFirst()
                    fields[fields.count - 1].append(character)
                } else {
                    isQuoted = false
                }
            } else if character == "," {
                fields.append("")
            } else if character == "\"", fields[fields.count - 1].allSatisfy(\.isWhitespace) {
                fields[fields.count - 1] = ""
                isQuoted = true
            } else {
                fields[fields.count - 1].append(character)
            }
        }
        return isQuoted ? nil : fields
    }
}

/// The dictionary on its way to a file the user names.
nonisolated struct VocabularyDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.commaSeparatedText]
    let text: String

    init(rules: [VocabularyReplacer.Rule]) { text = VocabularyFile.csv(rules) }

    init(configuration: ReadConfiguration) throws {
        text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

/// Shows what an import would do, and does it only then.
struct VocabularyImportSheet: View {
    let file: VocabularyImport
    /// Given whether the spelling in the file takes the place of the one in use.
    var onImport: (_ replacesConflicts: Bool) -> Void

    @State private var replacesConflicts = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let count = file.added.count + (replacesConflicts ? file.conflicts.count : 0)
        VStack(alignment: .leading, spacing: 16) {
            Text("Import Words").font(.title2.weight(.semibold))
            if file.isEmpty {
                Text(file.duplicates > 0
                    ? "Everything in this file is already in your dictionary."
                    : "No words found. Write one per line, or “heard as, correct spelling”.")
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if !file.added.isEmpty {
                            heading("New (\(file.added.count))")
                            ForEach(Array(file.added.enumerated()), id: \.offset) { _, rule in
                                row(rule.replacement, note: rule.term == rule.replacement ? nil : Text(verbatim: rule.term))
                            }
                        }
                        if !file.conflicts.isEmpty {
                            heading("Spelled differently in your dictionary (\(file.conflicts.count))")
                            ForEach(file.conflicts) { conflict in
                                row(conflict.new.replacement, note: Text("now \(conflict.current.replacement)"))
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                }
                .frame(height: 240)
                .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                if !file.conflicts.isEmpty {
                    Picker("Spelled differently", selection: $replacesConflicts) {
                        Text("Keep Mine").tag(false)
                        Text("Use the File’s").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
            }
            if !notes.isEmpty {
                Text(verbatim: notes).font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button(file.isEmpty ? "Done" : "Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if !file.isEmpty {
                    Button(count == 1 ? "Import 1 Word" : "Import \(count) Words") {
                        onImport(replacesConflicts)
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(count == 0)
                }
            }
        }
        .controlSize(.large)
        .padding(24)
        .frame(width: 440)
    }

    private var notes: String {
        var notes: [String] = []
        if file.duplicates > 0, !file.isEmpty {
            notes.append(file.duplicates == 1
                ? String(localized: "1 duplicate is skipped.") : String(localized: "\(file.duplicates) duplicates are skipped."))
        }
        if file.unreadable > 0 {
            notes.append(file.unreadable == 1
                ? String(localized: "1 line could not be read.") : String(localized: "\(file.unreadable) lines could not be read."))
        }
        return notes.joined(separator: " ")
    }

    private func heading(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.top, 12)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ spelling: String, note: Text?) -> some View {
        HStack(spacing: 12) {
            Text(verbatim: spelling).frame(maxWidth: .infinity, alignment: .leading)
            (note ?? Text(verbatim: "")).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
        .lineLimit(1)
        .padding(.vertical, 5)
    }
}
