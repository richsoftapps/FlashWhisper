//
//  VocabularyView.swift
//  FlashWhisper
//

import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The dictionary lists the spelling the user wants in their transcripts.
/// Older plain words without a replacement remain inactive.
struct VocabularyView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(filter: #Predicate<VocabularyWord> { $0.replacement != "" }, sort: \VocabularyWord.createdAt, order: .reverse)
    private var words: [VocabularyWord]

    @State private var search = ""
    @State private var draft: DictionaryDraft?
    @State private var showsImporter = false
    @State private var importError: String?
    /// An entry waiting for the user to agree to delete it.
    @State private var deleting: VocabularyWord?

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Dictionary") {
                Text(words.count == 1 ? "1 entry" : "\(words.count) entries")
            } actions: {
                BarGroup {
                    Button { showsImporter = true } label: {
                        Image(systemName: "square.and.arrow.down")
                    }
                    .barTip("Import from a text file", detail: "One “heard as -> correct spelling” per line.")
                }
                SearchField(prompt: "Search dictionary", text: $search)
                Button { draft = DictionaryDraft() } label: {
                    Label("Add word", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .fixedSize()
                .keyboardShortcut("n", modifiers: .command)
                .help("Add a word or phrase (⌘N)")
            }

            if let importError {
                Text(verbatim: importError)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 8)
            }

            let entries = VocabularyWord.entries(in: words, matching: search)
            if words.isEmpty {
                ContentUnavailableView {
                    Label("Your dictionary is empty", systemImage: "book.closed")
                } description: {
                    Text("Add names and phrases to keep their spelling consistent in every transcript.")
                        .frame(maxWidth: 320)
                }
                .frame(maxHeight: .infinity)
                .padding(.bottom, WindowBar.height)
            } else if entries.isEmpty {
                ContentUnavailableView.search(text: search)
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        HStack(spacing: 16) {
                            Text("Word or phrase").frame(maxWidth: .infinity, alignment: .leading)
                            Text("Heard as").frame(maxWidth: .infinity, alignment: .leading)
                            Color.clear.frame(width: 24, height: 1)
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                        .accessibilityAddTraits(.isHeader)
                        Divider()
                        ForEach(entries) { word in
                            DictionaryRow(word: word) {
                                draft = DictionaryDraft(word)
                            } onDelete: {
                                deleting = word
                            }
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 20)
                    .frame(maxWidth: 720)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .sheet(item: $draft) { draft in
            DictionaryEditor(draft: draft, words: words) { rule in
                save(term: rule.term, replacement: rule.replacement, existing: draft.word).matchesInsideWords = rule.matchesInsideWords
                importError = nil
                search = ""
            }
        }
        .confirmationDialog(
            deleting.map { Text("Delete “\($0.replacement)”?") } ?? Text(verbatim: ""),
            isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } },
            presenting: deleting
        ) { word in
            Button("Delete", role: .destructive) { modelContext.delete(word) }
        } message: { _ in
            Text("New transcripts will no longer be corrected with it. This can't be undone.")
        }
        .fileImporter(isPresented: $showsImporter, allowedContentTypes: [.plainText, .commaSeparatedText]) { result in
            importWords(from: result)
        }
    }

    @discardableResult
    private func save(term: String, replacement: String, existing: VocabularyWord?) -> VocabularyWord {
        if let existing {
            existing.term = term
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
            guard !rules.isEmpty else {
                importError = String(localized: "No entries found. Write one “heard as -> correct spelling” per line.")
                return
            }
            search = ""
            // Match the first (newest) entry, including ones added earlier in this file.
            var entries = Dictionary(
                words.lazy.map { (VocabularyReplacer.key(for: $0.term), $0) },
                uniquingKeysWith: { first, _ in first }
            )
            for rule in rules {
                let key = VocabularyReplacer.key(for: rule.term)
                entries[key] = save(term: rule.term, replacement: rule.replacement, existing: entries[key])
            }
        } catch let error as CocoaError where error.code == .userCancelled {
            return
        } catch {
            importError = error.localizedDescription
        }
    }
}

/// Without an alternate form, the same case-insensitive replacement rule
/// restores the spelling of the word itself (for example "openai" → "OpenAI").
private struct DictionaryDraft: Identifiable {
    let id = UUID()
    let word: VocabularyWord?
    var spelling: String
    var heardAs: String
    var matchesInsideWords: Bool

    init(_ word: VocabularyWord? = nil) {
        self.word = word
        matchesInsideWords = word?.matchesInsideWords ?? false
        spelling = word?.replacement ?? ""
        heardAs = word?.alternateSpelling ?? ""
    }

    var rule: VocabularyReplacer.Rule? {
        let spelling = spelling.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spelling.isEmpty else { return nil }
        let term = heardAs.trimmingCharacters(in: .whitespacesAndNewlines)
        return .init(term: term.isEmpty ? spelling : term, replacement: spelling, matchesInsideWords: matchesInsideWords)
    }

    func conflict(in words: [VocabularyWord]) -> VocabularyWord? {
        guard let rule else { return nil }
        let key = VocabularyReplacer.key(for: rule.term)
        return words.first { $0 !== word && VocabularyReplacer.key(for: $0.term) == key }
    }
}

private extension VocabularyWord {
    var alternateSpelling: String? { term == replacement ? nil : term }

    static func entries(in words: [VocabularyWord], matching search: String) -> [VocabularyWord] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return words.filter {
            query.isEmpty || $0.replacement.localizedStandardContains(query) || $0.term.localizedStandardContains(query)
        }.sorted {
            let order = $0.replacement.localizedStandardCompare($1.replacement)
            return order == .orderedSame
                ? $0.term.localizedStandardCompare($1.term) == .orderedAscending
                : order == .orderedAscending
        }
    }
}

private struct DictionaryEditor: View {
    @State var draft: DictionaryDraft
    let words: [VocabularyWord]
    var onSave: (VocabularyReplacer.Rule) -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var spellingFocused: Bool

    var body: some View {
        let conflict = draft.conflict(in: words)
        VStack(alignment: .leading, spacing: 18) {
            Text(draft.word == nil ? "Add word" : "Edit word")
                .font(.title2.weight(.semibold))
            VStack(alignment: .leading, spacing: 6) {
                Text("Word or phrase").font(.headline)
                TextField("FlashWhisper", text: $draft.spelling)
                    .accessibilityLabel("Word or phrase")
                    .focused($spellingFocused)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Heard as (optional)").font(.headline)
                TextField("flash whisper", text: $draft.heardAs)
                    .accessibilityLabel("Heard as")
                if let conflict {
                    Text("“\(conflict.term)” is already used for “\(conflict.replacement)”.")
                        .foregroundStyle(.red)
                        .font(.callout)
                } else {
                    Text("Enter the text to replace, or leave blank to correct capitalization only.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Toggle("Replace inside other words", isOn: $draft.matchesInsideWords)
                .help("By default a word can still be followed by a Korean particle.")
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(draft.word == nil ? "Add" : "Save") {
                    guard let rule = draft.rule, conflict == nil else { return }
                    onSave(rule)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.rule == nil || conflict != nil)
            }
        }
        .controlSize(.large)
        .textFieldStyle(.roundedBorder)
        .padding(24)
        .frame(width: 400)
        .onAppear { spellingFocused = true }
    }
}

private struct DictionaryRow: View {
    let word: VocabularyWord
    var onEdit: () -> Void
    var onDelete: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 16) {
            Button(action: onEdit) {
                HStack(spacing: 16) {
                    Text(verbatim: word.replacement)
                        .fontWeight(.medium)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(verbatim: word.alternateSpelling ?? "—")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .multilineTextAlignment(.leading)
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Edit word")
            Menu {
                actions
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Actions for \(word.replacement)")
        }
        .padding(.horizontal, 14)
        .background(.primary.opacity(isHovered ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 10))
        .onHover { isHovered = $0 }
        .contextMenu { actions }
    }

    @ViewBuilder
    private var actions: some View {
        Button("Edit…", action: onEdit)
        Divider()
        Button("Delete…", role: .destructive, action: onDelete)
    }
}
