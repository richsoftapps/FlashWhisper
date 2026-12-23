//
//  RecordingSelection.swift
//  FlashWhisper
//

import AppKit
import SwiftData
import SwiftUI

/// The recordings picked in a list, to copy or delete together. ⌘-click and
/// ⇧-click pick as in any Mac list. While picking, a plain click does too,
/// instead of opening the recording.
@Observable
final class RecordingSelection {
    private(set) var isActive = false
    /// What the list shows, in its order. Only these can be picked, so that
    /// nothing out of sight is ever deleted.
    private(set) var entries: [RecordingEntry] = []
    private var ids: Set<PersistentIdentifier> = []
    /// Where a ⇧-click selects from: the last one picked.
    private var anchor: PersistentIdentifier?
    /// Whether the user is being asked to confirm.
    var confirmsDeletion = false

    var selected: [RecordingEntry] { entries.filter { ids.contains($0.id) } }
    var count: Int { ids.count }
    var hasAll: Bool { !entries.isEmpty && ids.count == entries.count }

    func contains(_ id: PersistentIdentifier) -> Bool { ids.contains(id) }

    /// Handles a click on a row.
    /// - Returns: `false` if it is a plain one, which opens the recording.
    func click(_ id: PersistentIdentifier, modifiers: NSEvent.ModifierFlags) -> Bool {
        if modifiers.contains(.shift) {
            extend(to: id)
        } else if modifiers.contains(.command) || isActive {
            toggle(id)
        } else {
            return false
        }
        return true
    }

    func begin(with id: PersistentIdentifier? = nil) {
        isActive = true
        if let id {
            ids.insert(id)
            anchor = id
        }
    }

    func selectAll() {
        isActive = true
        ids = Set(entries.map(\.id))
    }

    func end() {
        isActive = false
        ids = []
        anchor = nil
        confirmsDeletion = false
    }

    /// Takes over what the list shows now, and lets go of what it no longer does.
    func update(_ entries: [RecordingEntry]) {
        self.entries = entries
        let shown = Set(entries.map(\.id))
        ids.formIntersection(shown)
        if let anchor, !shown.contains(anchor) { self.anchor = nil }
        if entries.isEmpty { end() }
    }

    /// The text of what is picked, oldest first, as it was said.
    var text: String {
        selected.reversed().map(\.copyText).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    func copy() {
        let text = text
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func toggle(_ id: PersistentIdentifier) {
        isActive = true
        if ids.remove(id) == nil { ids.insert(id) }
        anchor = id
    }

    private func extend(to id: PersistentIdentifier) {
        guard let anchor,
              let from = entries.firstIndex(where: { $0.id == anchor }),
              let to = entries.firstIndex(where: { $0.id == id })
        else {
            begin(with: id)
            return
        }
        isActive = true
        ids.formUnion(entries[min(from, to)...max(from, to)].map(\.id))
    }
}

/// Takes the place of a page's header while recordings are being picked: how
/// many there are, and what can be done with them.
struct SelectionHeader: View {
    let selection: RecordingSelection

    @State private var isCopied = false

    var body: some View {
        let count = selection.count
        PageHeader(title: count == 0 ? "Select Recordings" : "\(count) Selected") {
            Text("Click to add or remove, ⇧-click for a range")
        } actions: {
            BarGroup {
                Button("Select All") { selection.selectAll() }
                    .keyboardShortcut("a", modifiers: .command)
                    .disabled(selection.hasAll)
                    .barTip("Select everything in the list", keys: "⌘A")
                BarDivider()
                Button {
                    selection.copy()
                    isCopied = true
                } label: {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .contentTransition(.symbolEffect(.replace))
                }
                .keyboardShortcut("c", modifiers: .command)
                .disabled(count == 0)
                .barTip("Copy the text", keys: "⌘C")
                BatchExportMenu(selection: selection)
                    .disabled(count == 0)
                Button { selection.confirmsDeletion = true } label: {
                    Image(systemName: "trash")
                }
                .keyboardShortcut(.delete, modifiers: [])
                .disabled(count == 0)
                .barTip("Delete", keys: "⌫")
            }
            BarGroup {
                Button("Done") { selection.end() }
                    .keyboardShortcut(.cancelAction)
                    .barTip("Stop selecting", keys: "esc")
            }
        }
        .onChange(of: count) { isCopied = false }
    }
}

extension View {
    /// Lets the rows of a list showing `entries` be picked with `selection`.
    /// Needs the player of the list in the environment.
    func selectable(_ entries: [RecordingEntry], with selection: RecordingSelection) -> some View {
        modifier(SelectableRecordings(entries: entries, selection: selection))
    }
}

private struct SelectableRecordings: ViewModifier {
    let entries: [RecordingEntry]
    @Bindable var selection: RecordingSelection

    @Environment(FileImportController.self) private var importer
    @Environment(SpeakerAnalysisController.self) private var speakers
    @Environment(ImportedAudioPlayer.self) private var player

    func body(content: Content) -> some View {
        let count = selection.count
        content
            .environment(selection)
            .onChange(of: entries.map(\.id), initial: true) { selection.update(entries) }
            .confirmationDialog(
                count == 1 ? "Delete this recording?" : "Delete \(count) recordings?",
                isPresented: $selection.confirmsDeletion
            ) {
                Button("Delete", role: .destructive) {
                    let deleted = selection.selected
                    selection.end()
                    for entry in deleted {
                        entry.delete(player: player, speakers: speakers, importer: importer)
                    }
                }
            } message: {
                Text("Text and audio are deleted. This can't be undone.")
            }
    }
}
