//
//  VocabularyView.swift
//  FlashWhisper
//

import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The Vocabulary page: words the model should know, and text replacements.
struct VocabularyView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(SpeechModelManager.self) private var speechModels
    @Query(sort: \VocabularyWord.createdAt, order: .reverse) private var words: [VocabularyWord]

    @State private var input = ""
    /// Set while the field is asking what to replace this term with.
    @State private var termToReplace: String?
    @State private var showsInfo = false
    @State private var showsImporter = false
    @State private var importError: String?
    @FocusState private var isInputFocused: Bool

    private var trimmedInput: String {
        input.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            inputField
                .padding(.horizontal, 24)
                .padding(.top, 18)
            if let model = speechModels.selectedModel, !model.usesVocabulary {
                Text("\(model.name) can’t listen for your words. It still applies replacements, and writes words like “FlashWhisper” without extra spaces.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 40)
                    .padding(.top, 8)
            }
            if let importError {
                Text(verbatim: importError)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 40)
                    .padding(.top, 8)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(words) { word in
                        VocabularyRow(word: word) { modelContext.delete(word) }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { isInputFocused = true }
        .fileImporter(isPresented: $showsImporter, allowedContentTypes: [.plainText, .commaSeparatedText]) { result in
            importWords(from: result)
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("Vocabulary")
                .font(.title3.weight(.semibold))
            Button {
                showsInfo.toggle()
            } label: {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("About vocabulary")
            .appPopover(isPresented: $showsInfo) {
                Text("Words help every model except Whisper recognize names and terms you use. A word that sounds very different from how it is spelled may still need a replacement. Replacements swap one piece of text for another after transcription.")
                    .font(.callout)
                    .frame(width: 280, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(14)
            }
            Spacer()
            Button {
                showsImporter = true
            } label: {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 28, height: 28)
                    .background(.primary.opacity(0.08), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Import from a text file: one word per line, or “from -> to”")
            .accessibilityLabel("Import")
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
    }

    private var inputField: some View {
        HStack(spacing: 14) {
            if let termToReplace {
                Text(verbatim: termToReplace)
                    .lineLimit(1)
                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            TextField(termToReplace == nil ? "New word or replacement" : "Replace with…", text: $input)
                .textFieldStyle(.plain)
                .focused($isInputFocused)
                .onSubmit(submit)
                .onExitCommand(perform: cancelReplacement)

            if termToReplace == nil {
                ShortcutButton(title: "Add word", keys: ["return"], action: submit)
                    .disabled(trimmedInput.isEmpty)
                ShortcutButton(title: "Replace with…", keys: ["command", "return"], action: beginReplacement)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(trimmedInput.isEmpty)
            } else {
                ShortcutButton(title: "Add replacement", keys: ["return"], action: submit)
                    .disabled(trimmedInput.isEmpty)
                ShortcutButton(title: "Cancel", keys: ["escape"], action: cancelReplacement)
            }
        }
        .font(.system(size: 14))
        .padding(.horizontal, 16)
        .frame(height: 38)
        .background(.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.14))
        }
    }

    // MARK: Actions

    private func submit() {
        guard !trimmedInput.isEmpty else { return }
        if let termToReplace {
            add(term: termToReplace, replacement: trimmedInput)
            self.termToReplace = nil
        } else {
            add(term: trimmedInput, replacement: "")
        }
        input = ""
        isInputFocused = true
    }

    private func beginReplacement() {
        guard !trimmedInput.isEmpty else { return }
        termToReplace = trimmedInput
        input = ""
        isInputFocused = true
    }

    private func cancelReplacement() {
        guard let termToReplace else { return }
        input = termToReplace
        self.termToReplace = nil
    }

    /// A plain word and a replacement rule may share a term.
    private struct EntryKey: Hashable {
        let term: String
        let isRule: Bool

        init(_ term: String, _ replacement: String) {
            self.term = VocabularyReplacer.key(for: term)
            isRule = !replacement.isEmpty
        }
    }

    private func add(term: String, replacement: String) {
        let key = EntryKey(term, replacement)
        let existing = words.first { EntryKey($0.term, $0.replacement) == key }
        save(term: term, replacement: replacement, existing: existing)
    }

    @discardableResult
    private func save(term: String, replacement: String, existing: VocabularyWord?) -> VocabularyWord {
        if let existing {
            existing.replacement = replacement
            return existing
        }
        let word = VocabularyWord(term: term, replacement: replacement)
        modelContext.insert(word)
        return word
    }

    private func importWords(from result: Result<URL, Error>) {
        importError = nil
        do {
            let url = try result.get()
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            let rules = VocabularyReplacer.parse(try String(contentsOf: url, encoding: .utf8))
            guard !rules.isEmpty else { return }
            // Match the first (newest) entry, including words added earlier in this file.
            var entries = Dictionary(
                words.lazy.map { (EntryKey($0.term, $0.replacement), $0) },
                uniquingKeysWith: { first, _ in first }
            )
            for rule in rules {
                let key = EntryKey(rule.term, rule.replacement)
                entries[key] = save(term: rule.term, replacement: rule.replacement, existing: entries[key])
            }
        } catch {
            importError = error.localizedDescription
        }
    }
}

/// A text button followed by the keys that trigger it.
private struct ShortcutButton: View {
    let title: LocalizedStringKey
    /// SF Symbol names of the keys.
    let keys: [String]
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 12))
                HStack(spacing: 2) {
                    ForEach(keys, id: \.self) { key in
                        Image(systemName: key)
                            .font(.system(size: 9, weight: .semibold))
                            .frame(width: 18, height: 18)
                            .background(.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct VocabularyRow: View {
    let word: VocabularyWord
    var onDelete: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: word.term)
                .lineLimit(1)
                .frame(width: 150, alignment: .leading)
            if !word.replacement.isEmpty {
                Image(systemName: "arrow.right")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 18, height: 18)
                    .background(.primary.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                    .accessibilityLabel("is replaced with")
                Text(verbatim: word.replacement)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button(action: onDelete) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isHovered ? 1 : 0)
            .help("Delete")
            .accessibilityLabel("Delete")
        }
        .font(.system(size: 14))
        .padding(.horizontal, 16)
        .frame(height: 34)
        .background(.primary.opacity(isHovered ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 8))
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Delete", role: .destructive, action: onDelete)
        }
    }
}
