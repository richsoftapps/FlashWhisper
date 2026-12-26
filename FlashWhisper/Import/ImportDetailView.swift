//
//  ImportDetailView.swift
//  FlashWhisper
//

import SwiftData
import SwiftUI

/// Live transcription and saved results for dictations, imported files and meetings.
struct TranscriptDetailView: View {
    /// The import while it is waiting, running or failed.
    let job: FileImportController.Job?
    /// A saved recording stays available while a new transcript is being made.
    let recording: (any SavedTranscript)?
    /// Says which page Back leads to.
    var backTip: LocalizedStringKey = "Back to Home"
    var onBack: () -> Void

    private static let liveTextID = "live-text"
    private static let resumeMarkerID = "resume-marker"

    @Environment(FileImportController.self) private var importer
    @Environment(SpeakerAnalysisController.self) private var speakers
    @State private var find = TranscriptFind()
    @State private var player = ImportedAudioPlayer()
    /// The audio's loudness, one byte per bar, once it has been read.
    @State private var waveform: [UInt8] = []
    @State private var exportError: String?
    @State private var isRetranscribing = false
    /// Waits for the user to confirm: a deleted recording cannot be brought back.
    @State private var confirmsDeletion = false
    @State private var copies = 0
    @State private var isCopied = false
    @AppStorage(SettingsKey.showsMeetingPanel) private var showsMeetingPanel = false
    @AppStorage(SettingsKey.showsTranscriptPanel) private var showsTranscriptPanel = false
    @AppStorage(SettingsKey.importTranscriptLayout) private var layout: TranscriptLayout = .segments

    /// Whether the panel is open on this page, once that is known apart from
    /// what is remembered: what the user wrote is there to be seen.
    @State private var showsPanelHere: Bool?

    /// Remembered for meetings apart from the rest, which seldom have notes.
    private var showsPanel: Binding<Bool> {
        let remembered = (recording as? ImportedFile)?.isMeeting == true ? $showsMeetingPanel : $showsTranscriptPanel
        return Binding { showsPanelHere ?? remembered.wrappedValue } set: {
            showsPanelHere = $0
            remembered.wrappedValue = $0
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            toolbar
            // A running job takes precedence over the previous transcript.
            if let job, case .review(let candidate) = job.state, let original = job.replacement {
                TranscriptComparison(original: original, candidate: candidate) {
                    importer.remove(job.id)
                } adopt: {
                    try importer.adopt(job)
                }
            } else if let job {
                running(job)
            } else if let recording {
                finished(recording)
            } else {
                // Cancelled or deleted from elsewhere while open.
                Color.clear.onAppear(perform: onBack)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(isPresented: $isRetranscribing) {
            if let recording {
                RetranscribeSheet(title: recording.title) { model, language in
                    importer.retranscribe(recording, language: language, modelID: model)
                }
            }
        }
        .confirmationDialog("Delete this recording?", isPresented: $confirmsDeletion) {
            Button("Delete", role: .destructive) {
                if let recording { delete(recording) }
            }
        } message: {
            Text("Its text and audio are deleted. This can't be undone.")
        }
        .alert(
            "Could Not Export",
            isPresented: Binding { exportError != nil } set: { if !$0 { exportError = nil } }
        ) {
            Button("OK") { exportError = nil }
        } message: {
            Text(verbatim: exportError ?? "")
        }
    }

    private func delete(_ recording: any SavedTranscript) {
        player.unload()
        speakers.cancel(recording)
        recording.delete()
        onBack()
    }

    private var toolbar: some View {
        PageBar {
            BarGroup {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                }
                .keyboardShortcut(job == nil && find.handlesEscape ? nil : KeyboardShortcut.cancelAction)
                .barTip(backTip, keys: "esc")
            }
            Spacer()
            if let job {
                BarGroup { jobActions(job) }
            } else if let recording {
                let hasText = !recording.transcript.isEmpty
                BarGroup {
                    Button {
                        if find.isVisible {
                            find.close()
                            find.speaker = nil
                        } else {
                            find.open()
                        }
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .buttonStyle(BarButtonStyle(isOn: find.isVisible))
                    .disabled(!hasText)
                    .barTip("Find in transcript", detail: "Replace with ⌥⌘F.", keys: "⌘F")
                }
                if hasText, !recording.segments.isEmpty {
                    BarGroup {
                        Button { layout = layout == .fullText ? .segments : .fullText } label: {
                            Image(systemName: "text.alignleft")
                        }
                        .buttonStyle(BarButtonStyle(isOn: layout == .fullText))
                        .barTip("Full text", detail: "Select across lines.")
                    }
                }
                BarGroup { recordingActions(recording) }
                BarGroup {
                    Button { showsPanel.wrappedValue.toggle() } label: {
                        Image(systemName: "sidebar.right")
                    }
                    .buttonStyle(BarButtonStyle(isOn: showsPanel.wrappedValue))
                    .disabled(!hasText && recording.bookmarks.isEmpty)
                    .keyboardShortcut("i", modifiers: [.command, .option])
                    .barTip("Notes and bookmarks", keys: "⌥⌘I")
                }
            }
        }
    }

    @ViewBuilder
    private func jobActions(_ job: FileImportController.Job) -> some View {
        if case .review = job.state {
            Text("Ready to compare").foregroundStyle(.secondary)
        } else if case .failed = job.state {
            Button("Try Again") { importer.retry(job.id) }
            BarDivider()
            Button("Dismiss") {
                importer.cancel(job.id)
                // A file transcribed again is still there to go back to.
                if recording == nil { onBack() }
            }
        } else {
            // Pausing keeps what is transcribed so far; cancelling does not.
            if job.state == .transcribing, job.live != nil {
                Button {
                    importer.pause(job.id)
                } label: {
                    Label("Pause", systemImage: "pause.fill")
                }
                .barTip("Pause", detail: "Keeps what is transcribed so far.")
                BarDivider()
            }
            Button("Cancel") {
                importer.cancel(job.id)
                if recording == nil { onBack() }
            }
            .disabled(job.state == .pausing)
            .barTip("Cancel", detail: job.isNewRecording
                ? "Keeps the recording, without a transcript." : "Discards what is transcribed so far.")
        }
    }

    @ViewBuilder
    private func recordingActions(_ recording: any SavedTranscript) -> some View {
        let audioURL = recording.existingAudioURL
        if audioURL != nil {
            Button {
                isRetranscribing = true
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
            }
            .barTip("Transcribe Again…", detail: "With another model or language.")
            BarDivider()
        }
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(recording.textWithSpeakers, forType: .string)
            copies += 1
        } label: {
            Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                .contentTransition(.symbolEffect(.replace))
        }
        .disabled(recording.transcript.isEmpty)
        .barTip("Copy the text")
        // The icon is all there is to say that it was copied.
        .task(id: copies) {
            guard copies > 0 else { return }
            isCopied = true
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { isCopied = false }
        }
        Menu {
            let formats = TranscriptExport.allCases.filter { $0.isAvailable(for: recording) }
            ForEach(formats) { format in
                // The audio is a different kind of thing from the texts.
                if format == .audio, formats.count > 1 { Divider() }
                Button {
                    Task { exportError = await format.save(recording) }
                } label: {
                    Label(format.title, systemImage: format.symbolName)
                }
            }
        } label: {
            Image(systemName: "square.and.arrow.up")
        }
        .disabled(!TranscriptExport.allCases.contains { $0.isAvailable(for: recording) })
        .barTip("Export", detail: "Save the text or the audio as a file.")
        BarDivider()
        // The rarely used actions stay out of the way.
        Menu {
            if let audioURL {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([audioURL])
                } label: {
                    Label("Show Audio", systemImage: "waveform")
                }
                Divider()
            }
            Button(role: .destructive) {
                confirmsDeletion = true
            } label: {
                Label("Delete…", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .barTip("More")
    }

    private func finished(_ recording: any SavedTranscript) -> some View {
        RecordingTranscript(recording: recording, player: player, waveform: waveform, find: find,
            showsPanel: showsPanel.wrappedValue && !(recording.transcript.isEmpty && recording.bookmarks.isEmpty),
            onRetranscribe: { isRetranscribing = true }
        ) {
            VStack(alignment: .leading, spacing: 6) {
                EditableRecordingTitle(recording: recording)
                TranscriptMeta(recording: recording)
            }
            if recording.pausedAt != nil {
                PausedTranscriptionCard(recording: recording) {
                    importer.resume(recording)
                } onStartOver: {
                    isRetranscribing = true
                }
                .disabled(recording.existingAudioURL == nil)
            }
        }
        .onAppear {
            // Only decided once, or clearing a note would close the panel it is in.
            if showsPanelHere == nil, recording.bookmarks.contains(where: \.hasNote) { showsPanelHere = true }
        }
        .task(id: recording.existingAudioURL) {
            player.unload()
            waveform = []
            guard let url = recording.existingAudioURL else {
                player.unload()
                return
            }
            player.load(url, duration: recording.duration)
            if let dictation = recording as? Dictation {
                waveform = Array(dictation.waveformData ?? Data())
            } else {
                let data = await ImportedAudioStore.waveform(forFileNamed: recording.audioFileName)
                if !Task.isCancelled { waveform = Array(data) }
            }
        }
        .onDisappear {
            player.unload()
        }
    }

    private func running(_ job: FileImportController.Job) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: job.title)
                    .font(.title2.weight(.semibold))
                if let name = job.modelName {
                    Text("Transcribing with \(name)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    if case .failed = job.state {
                        Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                    } else if job.live == nil {
                        ProgressView().controlSize(.small)
                    }
                    ImportJobStatus(job: job)
                        .font(.callout)
                }
                if let live = job.live {
                    ProgressView(value: live.fraction)
                } else if job.state == .transcribing {
                    // Waiting for the model: shows how far its load has got.
                    ModelLoadProgressBar()
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 14)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let live = job.live, let resumedAt = live.resumedAt {
                            // A resumed transcription shows what was there
                            // before, dimmed, then a line marking where it
                            // carries on, then what is new.
                            if !live.textBefore.isEmpty {
                                Text(verbatim: live.textBefore)
                                    .foregroundStyle(.secondary)
                            }
                            ResumeMarker(position: resumedAt)
                                .id(Self.resumeMarkerID)
                            LiveTranscriptText(text: live.textSinceResuming)
                        } else {
                            LiveTranscriptText(text: job.live?.text ?? "")
                        }
                    }
                    .font(.body)
                    .lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.bottom, 28)
                    .frame(maxWidth: 720, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .id(Self.liveTextID)
                }
                .onAppear {
                    // Opens at the point it carries on from, not at the top
                    // of a transcript the user has already seen.
                    if job.live?.resumedAt != nil {
                        proxy.scrollTo(Self.resumeMarkerID, anchor: .center)
                    }
                }
                // Follow the text, so the newest words are always on screen.
                .onChange(of: job.live?.text) { old, _ in
                    // The first text of a resumed job is the old transcript:
                    // stay at the marker until something new arrives.
                    if job.live?.resumedAt != nil, job.live?.textSinceResuming.isEmpty != false {
                        if old == nil { proxy.scrollTo(Self.resumeMarkerID, anchor: .center) }
                    } else {
                        proxy.scrollTo(Self.liveTextID, anchor: .bottom)
                    }
                }
            }
        }
    }
}

/// The line in a resumed transcription between what was transcribed before
/// the pause and what is being transcribed now.
private struct ResumeMarker: View {
    /// Seconds into the audio where it carries on.
    let position: TimeInterval

    var body: some View {
        HStack(spacing: 10) {
            line
            Label("Resumed from \(TranscriptMeta.position(position, in: position))", systemImage: "play.circle.fill")
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
            line
        }
        .accessibilityElement(children: .combine)
    }

    private var line: some View {
        Rectangle()
            .fill(.primary.opacity(0.12))
            .frame(height: 1)
    }
}
