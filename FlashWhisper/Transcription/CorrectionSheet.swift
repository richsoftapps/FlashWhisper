import SwiftData
import SwiftUI

/// Review an immutable, speaker-scoped set of changes. Editing the two fields
/// and stepping between individual hits stays in the transcript.
struct CorrectionSheet: View {
    let recording: any SavedTranscript
    let preview: TranscriptCorrection
    let apply: (Set<Int>) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var excluded: Set<Int> = []

    var body: some View {
        let matches = preview.selected(excluding: [])
        let count = matches.count - excluded.count
        let protected = preview.matches.count - matches.count
        let stale = recording.transcript != preview.document.text || recording.segments != preview.document.segments

        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Review Replacements").font(.title2.bold())
                HStack(spacing: 6) {
                    Text(verbatim: recording.title).lineLimit(1).truncationMode(.middle)
                    if let speaker = preview.speaker {
                        Image(systemName: "chevron.right").font(.caption)
                        Label(SpeakerStyle.name(for: speaker, in: recording.speakerNames), systemImage: "person")
                            .lineLimit(1).layoutPriority(1)
                    } else {
                        Text("· Entire transcript").fixedSize()
                    }
                }.foregroundStyle(.secondary)
            }
            HStack {
                Text("\(count) of \(matches.count) selected").monospacedDigit()
                Spacer()
                if matches.count > 1 {
                    Button(excluded.isEmpty ? "Deselect All" : "Select All") {
                        excluded = excluded.isEmpty ? Set(matches.map(\.id)) : []
                    }.buttonStyle(.link)
                }
            }
            Group {
                if matches.count <= 3 {
                    VStack(alignment: .leading, spacing: 0) { rows(matches) }
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) { rows(matches) }
                    }.frame(height: min(300, CGFloat(matches.count) * 64))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
            if stale {
                Label("The transcript changed. Close and review the matches again.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            } else if protected > 0 {
                Label("Skipping \(protected) matches across speakers, pauses or untimed boundaries.", systemImage: "lock")
                    .foregroundStyle(.secondary).font(.callout)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Replace \(count)") {
                    apply(excluded)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(count == 0 || stale)
            }
        }
        .padding(20).frame(width: 500)
    }

    @ViewBuilder
    private func rows(_ matches: [TranscriptCorrection.Match]) -> some View {
        ForEach(matches) { match in
            if match.id != matches.first?.id { Divider().padding(.leading, 38) }
            Toggle(isOn: Binding {
                !excluded.contains(match.id)
            } set: { included in
                if included { excluded.remove(match.id) } else { excluded.insert(match.id) }
            }) {
                VStack(alignment: .leading, spacing: 4) {
                    if let i = match.cues?.lowerBound {
                        let cue = preview.document.segments[i]
                        let speaker = cue.speaker.map { SpeakerStyle.name(for: $0, in: recording.speakerNames) }
                        Text(verbatim: [MeetingClock.time(cue.start), speaker].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("No timing").font(.caption).foregroundStyle(.secondary)
                    }
                    Text(excerpt(match)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        .opacity(excluded.contains(match.id) ? 0.55 : 1)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.checkbox)
            .padding(.horizontal, 12).padding(.vertical, 10)
        }
    }

    private func excerpt(_ match: TranscriptCorrection.Match) -> AttributedString {
        let body = preview.document.text
        let left = match.cues.flatMap { preview.document.anchors[$0.lowerBound]?.lowerBound } ?? body.startIndex
        let right = match.cues.flatMap { preview.document.anchors[$0.upperBound]?.upperBound } ?? body.endIndex
        var text = AttributedString(body[left..<match.range.lowerBound].suffix(24))
        var old = AttributedString(body[match.range])
        old.strikethroughStyle = .single
        old.foregroundColor = .secondary
        var new = AttributedString(preview.replacement)
        new.inlinePresentationIntent = .stronglyEmphasized
        new.foregroundColor = .accentColor
        text += old
        text += AttributedString(" → ")
        text += new
        text += AttributedString(body[match.range.upperBound..<right].prefix(24))
        return text
    }
}

struct CorrectionBar: View {
    let recording: any SavedTranscript
    @Bindable var history: CorrectionHistory
    @Environment(\.undoManager) private var undoManager
    @Environment(\.modelContext) private var context

    var body: some View {
        if let count = history.lastCount, history.canUndo(recording) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    if let summary = history.lastSummary {
                        Text(verbatim: summary).foregroundStyle(.secondary).lineLimit(1)
                    } else if count == 1 {
                        Text("Changed one passage").foregroundStyle(.secondary)
                    } else {
                        Text("Changed \(count) passages").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Undo") { history.undo(recording, undoManager: undoManager) }
                }
                if let pair = history.suggestion {
                    HStack {
                        Text(verbatim: "\(pair.term) → \(pair.replacement)").lineLimit(2)
                        Spacer()
                        Button("Add to Dictionary") { history.addToVocabulary(pair, in: context) }
                        Button("Dismiss") { history.suggestion = nil }
                    }
                }
            }
            .font(.callout).buttonStyle(.link)
            .padding(.horizontal, 22).padding(.bottom, 8)
            .alert("Could Not Add Term", isPresented: Binding {
                history.error != nil
            } set: { visible in
                if !visible { history.error = nil }
            }) {
                Button("OK", role: .cancel) {}
            } message: { Text(verbatim: history.error ?? "") }
        }
    }
}
