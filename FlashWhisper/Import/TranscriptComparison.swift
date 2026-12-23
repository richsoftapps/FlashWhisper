import SwiftUI

/// The candidate lives with its queue entry. Quitting or cancelling keeps the saved version.
nonisolated struct TranscriptCandidate: Equatable {
    var text: String
    var segments: [Transcript.Segment]
    let models: [String]
    let seconds: TimeInterval
    let pausedAt: TimeInterval?

    /// Map the prior speaker labels by time rather than assuming cue numbers agree.
    mutating func inheritSpeakers(from original: [Transcript.Segment]) {
        var start = 0
        for index in segments.indices {
            let cue = segments[index]
            while start < original.count, original[start].end <= cue.start { start += 1 }
            var overlap: [Int: TimeInterval] = [:]
            for old in original[start...] {
                if old.start >= cue.end { break }
                guard let speaker = old.speaker else { continue }
                let duration = min(cue.end, old.end) - max(cue.start, old.start)
                if duration > 0 { overlap[speaker, default: 0] += duration }
            }
            let ranked = overlap.sorted { $0.value > $1.value }
            if let first = ranked.first, ranked.dropFirst().first?.value != first.value {
                segments[index].speaker = first.key
            }
        }
    }
}

/// Shows a new transcript of a recording next to the saved one, with what
/// differs marked, for the user to choose one of them.
struct TranscriptComparison: View {
    let original: any SavedTranscript
    let candidate: TranscriptCandidate
    let keep: () -> Void
    let adopt: () throws -> Void

    @State private var diff: TranscriptDiff?
    /// The passage last gone to, as an index into `diff.changed`.
    @State private var position: Int?
    @State private var player = ImportedAudioPlayer()
    @State private var playing: TranscriptDiff.Passage.ID?
    @State private var error: String?

    /// The widths of the page and of what scrolls in it. They differ where
    /// scroll bars always show, and the headings have to stay above the text.
    @State private var pageWidth: CGFloat = 0
    @State private var contentWidth: CGFloat = 0

    private static let spacing: CGFloat = 16
    private var timeWidth: CGFloat { original.duration >= 3600 ? 60 : 44 }

    var body: some View {
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 0) {
                header(proxy)
                    .padding(.horizontal, 24)
                    .padding(.top, 20)
                    .padding(.bottom, 12)
                ScrollView {
                    if let diff {
                        passages(diff)
                            .padding(.horizontal, 24)
                            .padding(.bottom, 20)
                            .onGeometryChange(for: CGFloat.self, of: \.size.width) { contentWidth = $0 }
                    } else {
                        ProgressView()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                    }
                }
                .onGeometryChange(for: CGFloat.self, of: \.size.width) { pageWidth = $0 }
                Divider()
                footer
                    .padding(.horizontal, 24)
                    .padding(.vertical, 14)
            }
        }
        .task {
            if let url = original.existingAudioURL { player.load(url, duration: original.duration) }
            diff = await TranscriptDiff.make(
                original: Transcript(text: original.transcript, segments: original.segments),
                new: Transcript(text: candidate.text, segments: candidate.segments)
            )
        }
        .onDisappear { player.unload() }
    }

    // MARK: Header

    private func header(_ proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: original.title)
                        .font(.title2.weight(.semibold))
                        .lineLimit(1)
                    summary
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if let diff, diff.passages.count > 1, !diff.changed.isEmpty {
                    steps(diff, proxy)
                }
            }
            HStack(alignment: .top, spacing: Self.spacing) {
                if showsTimes { Color.clear.frame(width: timeWidth, height: 1) }
                heading("Original", models: original.transcriptionModelNames ?? [])
                heading("New Transcript", models: candidate.models)
            }
            .padding(.horizontal, 16)
            .padding(.trailing, contentWidth > 0 ? max(pageWidth - contentWidth, 0) : 0)
        }
    }

    private var summary: Text {
        guard let diff else { return Text("Comparing…") }
        return switch diff.differs {
        case .same: Text("Both transcripts are the same.")
        case .punctuation: Text("The words are the same. Only punctuation or capital letters differ.")
        case .wording:
            diff.changed.count == 1
                ? Text("1 passage is worded differently.")
                : Text("\(diff.changed.count) passages are worded differently.")
        }
    }

    private func steps(_ diff: TranscriptDiff, _ proxy: ScrollViewProxy) -> some View {
        func go(to index: Int) {
            position = index
            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(diff.changed[index], anchor: .center) }
        }
        let last = diff.changed.count - 1
        return HStack(spacing: 6) {
            if let position {
                Text("\(position + 1) of \(last + 1)")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Button("Previous Difference", systemImage: "chevron.up") { go(to: max((position ?? 0) - 1, 0)) }
                .keyboardShortcut(.upArrow, modifiers: .command)
                .disabled((position ?? 0) == 0)
                .help("Previous Difference (⌘↑)")
            Button("Next Difference", systemImage: "chevron.down") { go(to: position.map { min($0 + 1, last) } ?? 0) }
                .keyboardShortcut(.downArrow, modifiers: .command)
                .disabled(position == last)
                .help("Next Difference (⌘↓)")
        }
        .labelStyle(.iconOnly)
        .fixedSize()
    }

    private func heading(_ title: LocalizedStringKey, models: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: models.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Passages

    private var showsTimes: Bool { player.isLoaded && diff?.passages.contains { $0.start != nil } == true }

    private func passages(_ diff: TranscriptDiff) -> some View {
        let current = position.map { diff.changed[$0] }
        return LazyVStack(spacing: 0) {
            ForEach(diff.passages) { passage in
                if passage.id > 0 { Divider().padding(.horizontal, 16) }
                HStack(alignment: .firstTextBaseline, spacing: Self.spacing) {
                    if showsTimes { playButton(passage) }
                    side(passage.original, of: passage, tint: .red)
                    side(passage.new, of: passage, tint: .green)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.accentColor.opacity(passage.id == current ? 0.08 : 0))
                .id(passage.id)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: MeetingCardMetrics.cornerRadius))
        .meetingCard()
    }

    /// Which of the two is right is best told by ear.
    private func playButton(_ passage: TranscriptDiff.Passage) -> some View {
        let isPlaying = player.isPlaying && playing == passage.id
        return Group {
            if let start = passage.start, let end = passage.end {
                Button {
                    if isPlaying {
                        player.pause()
                    } else {
                        playing = passage.id
                        player.play(from: start, until: end)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 9))
                            .frame(width: 10)
                        Text(verbatim: MeetingClock.time(start))
                            .font(.caption)
                            .monospacedDigit()
                    }
                    .foregroundStyle(isPlaying ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isPlaying ? "Pause" : "Play this passage")
                .accessibilityLabel(isPlaying ? "Pause" : "Play this passage")
            } else {
                Color.clear.frame(height: 1)
            }
        }
        .frame(width: timeWidth, alignment: .leading)
    }

    private func side(_ side: TranscriptDiff.Side, of passage: TranscriptDiff.Passage, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if passage.startsTurn {
                Text(verbatim: side.speaker.map { SpeakerStyle.name(for: $0, in: original.speakerNames) } ?? " ")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(side.speaker.map(SpeakerStyle.color) ?? .secondary)
            }
            if side.pieces.isEmpty {
                Text("Not in this version")
                    .italic()
                    .foregroundStyle(.tertiary)
            } else {
                Text(Self.marked(side.pieces, tint: tint))
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func marked(_ pieces: [TranscriptDiff.Piece], tint: Color) -> AttributedString {
        pieces.reduce(into: AttributedString()) { text, piece in
            var part = AttributedString(piece.text)
            switch piece.mark {
            case .same: break
            // Fainter: it seldom decides which one is better.
            case .punctuation: part.backgroundColor = Color.primary.opacity(0.1)
            case .wording: part.backgroundColor = tint.opacity(0.22)
            }
            text += part
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if candidate.pausedAt != nil {
                Label("The new transcript is not finished. You can resume it after choosing it.", systemImage: "pause.circle")
                    .font(.callout)
            }
            if let error {
                Text(verbatim: error).font(.callout).foregroundStyle(.red)
            }
            HStack(spacing: 12) {
                Text("The new transcript replaces your edits and reviewed notes. Bookmarks and speaker names are kept.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                Button("Keep Original", action: keep)
                    .fixedSize()
                Button("Use New Transcript") {
                    do { try adopt() } catch { self.error = error.localizedDescription }
                }
                .buttonStyle(.borderedProminent)
                .fixedSize()
            }
        }
    }
}
