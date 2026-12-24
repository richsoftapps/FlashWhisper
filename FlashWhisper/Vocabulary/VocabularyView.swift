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

    @Environment(AppNavigation.self) private var navigation
    @State private var draft: VocabularyDraft?
    @State private var showsImporter = false
    @State private var showsExporter = false
    @State private var importError: String?
    /// What the last import did.
    @State private var importResult: String?
    /// A file that was read, waiting for the user to agree to what it does.
    @State private var importing: VocabularyImport?
    /// An entry waiting for the user to agree to delete it.
    @State private var deleting: VocabularyEntry?

    var body: some View {
        @Bindable var navigation = navigation
        let search = navigation.vocabularySearch
        let all = VocabularyEntry.entries(in: words)
        VStack(spacing: 0) {
            PageHeader(title: "Dictionary") {
                Text(all.count == 1 ? "1 entry" : "\(all.count) entries")
            } actions: {
                BarGroup {
                    Button { showsImporter = true } label: {
                        Image(systemName: "square.and.arrow.down")
                    }
                    .barTip("Import words", detail: "A CSV or text file with a word, or “heard as, correct spelling”, per line.")
                    Button { showsExporter = true } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .disabled(words.isEmpty)
                    .barTip("Export your dictionary", detail: "As a CSV file that can be imported again.")
                }
                SearchField(prompt: "Search dictionary", text: $navigation.vocabularySearch)
                Button { draft = VocabularyDraft() } label: {
                    Label("Add Word", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .fixedSize()
                .keyboardShortcut("n", modifiers: .command)
                .help("Add a word or phrase (⌘N)")
            }

            if let importError {
                Notice(text: "\(importError)", symbolName: "xmark.octagon.fill", tint: .red) { self.importError = nil }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 5)
            } else if let importResult {
                Notice(text: "\(importResult)", symbolName: "checkmark.circle.fill", tint: .green) { self.importResult = nil }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 5)
            }

            let entries = VocabularyEntry.entries(in: words, matching: search)
            if words.isEmpty {
                ContentUnavailableView {
                    Label("Your dictionary is empty", systemImage: "book.closed")
                } description: {
                    Text("Add names and phrases to keep their spelling consistent in every transcript.")
                        .frame(maxWidth: 320)
                } actions: {
                    Button("Import…") { showsImporter = true }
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
                        ForEach(entries) { entry in
                            DictionaryRow(entry: entry) {
                                draft = VocabularyDraft(entry)
                            } onDelete: {
                                deleting = entry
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
            DictionaryEditor(draft: draft, words: words) { draft in
                draft.save(in: modelContext)
                navigation.vocabularySearch = ""
            }
        }
        .sheet(item: $importing) { file in
            VocabularyImportSheet(file: file) { add(file, replacesConflicts: $0) }
        }
        .confirmationDialog(
            deleting.map { Text("Delete “\($0.spelling)”?") } ?? Text(verbatim: ""),
            isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } },
            presenting: deleting
        ) { entry in
            Button("Delete", role: .destructive) { entry.words.forEach(modelContext.delete) }
        } message: { _ in
            Text("New transcripts will no longer be corrected with it. This can't be undone.")
        }
        .fileImporter(isPresented: $showsImporter, allowedContentTypes: [.plainText, .commaSeparatedText]) { result in
            readWords(from: result)
        }
        .fileExporter(
            isPresented: $showsExporter, document: VocabularyDocument(rules: all.flatMap(\.words).map(\.rule)),
            contentType: .commaSeparatedText, defaultFilename: "FlashWhisper Dictionary"
        ) { result in
            if case .failure(let error) = result { importError = error.localizedDescription }
        }
    }

    private func readWords(from result: Result<URL, Error>) {
        importError = nil
        importResult = nil
        do {
            let url = try result.get()
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            importing = VocabularyImport(
                contents: try String(contentsOf: url, encoding: .utf8), existing: words.map(\.rule)
            )
        } catch let error as CocoaError where error.code == .userCancelled {
            return
        } catch {
            importError = error.localizedDescription
        }
    }

    private func add(_ file: VocabularyImport, replacesConflicts: Bool) {
        do {
            try modelContext.add(file, replacesConflicts: replacesConflicts, to: words)
            navigation.vocabularySearch = ""
            let added = file.added.count, changed = replacesConflicts ? file.conflicts.count : 0
            var parts: [String] = []
            if added > 0 { parts.append(added == 1 ? String(localized: "1 word added.") : String(localized: "\(added) words added.")) }
            if changed > 0 { parts.append(changed == 1 ? String(localized: "1 word changed.") : String(localized: "\(changed) words changed.")) }
            importResult = parts.joined(separator: " ")
        } catch {
            modelContext.rollback()
            importError = error.localizedDescription
        }
    }
}

private extension VocabularyWord {
    var rule: VocabularyReplacer.Rule {
        .init(term: term, replacement: replacement, matchesInsideWords: matchesInsideWords)
    }
}

private struct DictionaryEditor: View {
    @State var draft: VocabularyDraft
    let words: [VocabularyWord]
    var onSave: (VocabularyDraft) -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var spellingFocused: Bool

    var body: some View {
        let conflict = draft.conflict(in: words)
        VStack(alignment: .leading, spacing: 18) {
            Text(draft.entry == nil ? "Add Word" : "Edit Word")
                .font(.title2.weight(.semibold))
            VStack(alignment: .leading, spacing: 6) {
                Text("Word or phrase").font(.headline)
                TextField("FlashWhisper", text: $draft.spelling)
                    .accessibilityLabel("Word or phrase")
                    .focused($spellingFocused)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Heard as (optional)").font(.headline)
                TextField("flash whisper, flesh whisper", text: $draft.heardAs)
                    .accessibilityLabel("Heard as")
                if let conflict {
                    Text("“\(conflict.term)” is already used for “\(conflict.replacement)”.")
                        .foregroundStyle(.red)
                        .font(.callout)
                } else {
                    Text("Separate several with commas. Leave blank to correct capitalization only.")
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
                Button(draft.entry == nil ? "Add" : "Save") {
                    guard !draft.terms.isEmpty, conflict == nil else { return }
                    onSave(draft)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.terms.isEmpty || conflict != nil)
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
    let entry: VocabularyEntry
    var onEdit: () -> Void
    var onDelete: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 16) {
            Button(action: onEdit) {
                HStack(spacing: 16) {
                    Text(verbatim: entry.spelling)
                        .fontWeight(.medium)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(verbatim: entry.heardAs.isEmpty ? "—" : entry.heardAs.joined(separator: ", "))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .multilineTextAlignment(.leading)
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Edit Word")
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
            .accessibilityLabel("Actions for \(entry.spelling)")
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
