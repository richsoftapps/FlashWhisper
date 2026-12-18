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
    static func name(for speaker: Int, in names: [Int: String]) -> String {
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

/// The card on an imported file's detail screen for telling speakers apart:
/// offers the analysis, shows it running, then the result.
struct SpeakerStatusCard: View {
    /// Number of speakers found, or 0 before the file has been analyzed.
    let speakerCount: Int
    let names: [Int: String]
    let phase: SpeakerAnalysisController.Phase?
    var onAnalyze: () -> Void
    var onCancel: () -> Void
    var onRename: (Int, String) -> Void

    @AppStorage(SettingsKey.identifySpeakersOnImport) private var analyzesNewImports = false
    @State private var showsNames = false

    var body: some View {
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
                Toggle("Identify speakers whenever a file is imported", isOn: $analyzesNewImports)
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
        case nil: speakerCount == 0 ? Text("Speakers") : Text("Speakers identified")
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
        case nil:
            speakerCount == 0
                ? Text("Find out who said what. Up to 8 speakers, on this Mac.")
                : Text("\(speakerCount) speakers")
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch phase {
        case .downloadingModel, .loadingModel, .analyzing:
            Button("Cancel", action: onCancel)
        case .failed:
            Button("Try Again", action: onAnalyze)
            Button("Dismiss", action: onCancel)
        case nil:
            if speakerCount == 0 {
                Button("Identify Speakers", action: onAnalyze)
            } else {
                Button("Rename…") { showsNames = true }
                    .popover(isPresented: $showsNames, arrowEdge: .bottom) { nameEditor }
                Button("Redo", action: onAnalyze)
                    .help("Identify the speakers again. Names and manual changes are lost.")
            }
        }
    }

    private var nameEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Speaker Names")
                .font(.headline)
            ForEach(0..<speakerCount, id: \.self) { speaker in
                HStack(spacing: 8) {
                    Circle()
                        .fill(SpeakerStyle.color(for: speaker))
                        .frame(width: 9, height: 9)
                    TextField(
                        String(localized: "Speaker \(speaker + 1)"),
                        text: Binding { names[speaker] ?? "" } set: { onRename(speaker, $0) }
                    )
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
                }
            }
        }
        .padding(14)
    }
}

/// The colored dot and name that opens a speaker's turn in the transcript.
/// Only the dot carries the color, so a page of turns stays calm.
struct SpeakerLabel: View {
    let speaker: Int
    let names: [Int: String]

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(SpeakerStyle.color(for: speaker))
                .frame(width: 8, height: 8)
            Text(verbatim: SpeakerStyle.name(for: speaker, in: names))
                .font(.callout.weight(.semibold))
        }
    }
}
