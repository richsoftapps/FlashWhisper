//
//  SpeakerViews.swift
//  FlashWhisper
//

import SwiftUI

/// How a speaker is shown: a color and a name.
enum SpeakerStyle {
    private static let colors: [Color] = [.blue, .orange, .green, .purple, .pink, .teal, .yellow, .red]

    static func color(for speaker: Int) -> Color {
        colors[((speaker % colors.count) + colors.count) % colors.count]
    }

    /// The name the user gave the speaker, or "Speaker 1", "Speaker 2"…
    nonisolated static func name(for speaker: Int, in names: [Int: String]) -> String {
        if let name = names[speaker]?.trimmingCharacters(in: .whitespaces), !name.isEmpty {
            return name
        }
        return String(localized: "Speaker \(speaker + 1)")
    }

    /// The transcript with a line naming the speaker before each of their turns.
    static func labeledTranscript(of segments: [Transcript.Segment], names: [Int: String]) -> String {
        var blocks: [String] = []
        var previous: Int?
        for segment in segments {
            if let speaker = segment.speaker, speaker != previous || blocks.isEmpty {
                blocks.append(name(for: speaker, in: names) + ":\n" + segment.text)
            } else if blocks.isEmpty {
                blocks.append(segment.text)
            } else {
                blocks[blocks.count - 1] += " " + segment.text
            }
            previous = segment.speaker
        }
        return blocks.joined(separator: "\n\n")
    }
}

/// Offers speaker analysis, shows it running, then the result.
struct SpeakerStatusCard: View {
    let recording: any SpeakerRecording
    /// Number of speakers found, or 0 before the file has been analyzed.
    let speakerCount: Int
    /// Renaming, hearing and merging the speakers found.
    let editing: SpeakerActions
    var showsSegments = false

    @Environment(SpeakerAnalysisController.self) private var speakers
    @AppStorage(SettingsKey.identifySpeakersOnImport) private var automaticallyIdentifiesSpeakers = false
    @State private var showsNames = false
    @State private var confirmsAnalysis = false

    private var phase: SpeakerAnalysisController.Phase? { speakers.phase(for: recording) }

    var body: some View {
        if phase == nil, speakerCount > 0 {
            identified
        } else {
            card
        }
    }

    /// Once they are known there is nothing left to do: one quiet line.
    private var identified: some View {
        HStack(spacing: 12) {
            Text(speakerCount == 1 ? "1 speaker" : "\(speakerCount) speakers")
                .foregroundStyle(.secondary)
            Button("Edit…") { showsNames = true }
                .appPopover(isPresented: $showsNames) { nameEditor }
            Button("Identify Again…") { confirmsAnalysis = true }
                .confirmationDialog("Identify the speakers again?", isPresented: $confirmsAnalysis) {
                    Button("Identify Again", role: .destructive) { speakers.analyze(recording) }
                } message: {
                    Text("Speaker names and the changes you made to who says what are lost. This can't be undone.")
                }
        }
        .buttonStyle(.link)
        .font(.callout)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if phase?.isRunning == true {
                    ProgressView().controlSize(.small)
                } else if case .failed = phase {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                } else {
                    Image(systemName: "person.wave.2")
                        .foregroundStyle(Color.accentColor)
                }
                VStack(alignment: .leading, spacing: 1) {
                    title.font(.callout.weight(.medium))
                    subtitle
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                actions
            }
            if case .downloadingModel(let fraction) = phase {
                ProgressView(value: fraction)
            } else if case .analyzing(let fraction) = phase {
                ProgressView(value: fraction)
            }
            if phase == nil {
                Toggle("Automatically identify speakers in dictations and imported files", isOn: $automaticallyIdentifiesSpeakers)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .cardBackground()
    }

    private var title: Text {
        switch phase {
        case .downloadingModel: Text("Downloading speaker model…")
        case .loadingModel: Text("Getting ready…")
        case .analyzing: Text("Identifying speakers…")
        case .failed: Text("Speakers could not be identified")
        case nil: Text("Speakers")
        }
    }

    private var subtitle: Text {
        switch phase {
        case .downloadingModel(let fraction):
            Text(verbatim: fraction.formatted(.percent.precision(.fractionLength(0))) + " · ")
                + Text("about 190 MB, only needed once")
        case .loadingModel: Text("Loading the speaker model")
        case .analyzing(let fraction): Text(verbatim: fraction.formatted(.percent.precision(.fractionLength(0))))
        case .failed(let message): Text(verbatim: message)
        case nil: Text("Find out who said what. Up to 8 speakers, on this Mac.")
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch phase {
        case .downloadingModel, .loadingModel, .analyzing:
            Button("Cancel") { speakers.cancel(recording) }
        case .failed:
            Button("Try Again") { speakers.analyze(recording) }
            Button("Dismiss") { speakers.cancel(recording) }
        case nil:
            Button("Identify Speakers") { speakers.analyze(recording) }
        }
    }

    private var nameEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Speakers")
                .font(.headline)
            ForEach(0..<speakerCount, id: \.self) { speaker in
                SpeakerEditorRow(speaker: speaker, speakerCount: speakerCount, names: recording.speakerNames, actions: editing)
            }
            if speakerCount > 1, showsSegments {
                Text("Point at a line and press 1–\(min(speakerCount, 8)) to change who says it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
    }
}

/// What can be done to a speaker from the screen that shows the transcript.
struct SpeakerActions {
    /// Names a speaker. An empty name goes back to "Speaker 1".
    var rename: (Int, String) -> Void
    /// Plays a few seconds of a speaker, or `nil` without audio to play.
    var playSample: ((Int) -> Void)?
    /// Gives everything the first speaker says to the second.
    var merge: (Int, Int) -> Void

    init(recording: some SpeakerRecording, player: ImportedAudioPlayer, merge: @escaping (Int, Int) -> Void) {
        self.merge = merge
        rename = { recording.renameSpeaker($0, to: $1) }
        playSample = player.isLoaded
            ? { speaker in
                guard let sample = SpeakerEditing.sample(of: speaker, in: recording.segments) else { return }
                player.play(from: sample.start, until: sample.end)
            }
            : nil
    }
}

/// One speaker in an editor: their number and color, a field for their name,
/// a button to hear them and a menu to merge them into someone else.
struct SpeakerEditorRow: View {
    let speaker: Int
    let speakerCount: Int
    let names: [Int: String]
    let actions: SpeakerActions
    /// Called before a merge, which renumbers the speakers under the editor.
    var onWillMerge: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            // The key that gives a line to this speaker.
            Text(verbatim: "\(speaker + 1)")
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 12)
            Circle()
                .fill(SpeakerStyle.color(for: speaker))
                .frame(width: 9, height: 9)
            TextField(
                String(localized: "Speaker \(speaker + 1)"),
                text: Binding { names[speaker] ?? "" } set: { actions.rename(speaker, $0) }
            )
            .textFieldStyle(.roundedBorder)
            .frame(width: 200)
            if let playSample = actions.playSample {
                Button {
                    playSample(speaker)
                } label: {
                    Label("Listen", systemImage: "play.circle")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Hear a few seconds of this speaker")
            }
            if speakerCount > 1 {
                Menu {
                    Section("Merge Into") {
                        ForEach(0..<speakerCount, id: \.self) { other in
                            if other != speaker {
                                Button {
                                    onWillMerge()
                                    actions.merge(speaker, other)
                                } label: {
                                    Text(verbatim: SpeakerStyle.name(for: other, in: names))
                                }
                            }
                        }
                    }
                } label: {
                    Label("Merge", systemImage: "arrow.triangle.merge")
                }
                .labelStyle(.iconOnly)
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Merge into another speaker, when both are the same person")
            }
        }
    }
}

/// The colored dot and name that opens a speaker's turn in the transcript.
/// Only the dot carries the color, so a page of turns stays calm.
///
/// Clicking it opens that speaker's editor, right where the name is read.
struct SpeakerLabel: View {
    let speaker: Int
    let speakerCount: Int
    let names: [Int: String]
    let actions: SpeakerActions

    @State private var isEditing = false
    @State private var isHovered = false

    var body: some View {
        Button {
            isEditing = true
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(SpeakerStyle.color(for: speaker))
                    .frame(width: 8, height: 8)
                Text(verbatim: SpeakerStyle.name(for: speaker, in: names))
                    .font(.callout.weight(.semibold))
                Image(systemName: "pencil")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .opacity(isHovered ? 1 : 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Rename, hear or merge this speaker")
        .appPopover(isPresented: $isEditing) {
            SpeakerEditorRow(speaker: speaker, speakerCount: speakerCount, names: names, actions: actions) {
                isEditing = false
            }
            .padding(12)
        }
    }
}
