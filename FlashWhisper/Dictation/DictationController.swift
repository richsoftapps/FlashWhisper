//
//  DictationController.swift
//  FlashWhisper
//

import AppKit
import CoreAudio
import Foundation
import Observation
import SwiftData

/// Dictation from any app: a shortcut starts a recording, another (or letting
/// go of the first) ends it, and the text is inserted into the app in front.
@Observable
final class DictationController {
    enum Phase: Equatable {
        case idle
        case recording
        case transcribing
    }

    private(set) var phase: Phase = .idle
    /// Recent microphone levels from 0 to 1, oldest first, for the waveform.
    private(set) var levels: [Float] = Array(repeating: 0, count: DictationController.levelCount)
    private(set) var noMicrophoneSignal = false
    /// Why the last dictation produced no text, until the next one starts.
    private(set) var lastError: String?
    /// Set when the last text could not be typed and was left on the clipboard.
    private(set) var lastTextIsOnClipboard = false
    /// Set for a moment after a dictation in which nothing was heard.
    private(set) var unheard: UnheardDictation?
    /// Set for a moment after a dictation whose text was not inserted, because
    /// another app had come to the front by the time it was ready.
    private(set) var isTextWaiting = false
    /// The microphone that sent no sound in the last dictation, until the next one starts.
    private(set) var silentMicrophone: String?

    static let levelCount = 72

    @ObservationIgnored private let speechModels: SpeechModelManager
    @ObservationIgnored private let speakers: SpeakerAnalysisController
    @ObservationIgnored private let modelContainer: ModelContainer
    @ObservationIgnored private let keyMonitor = ShortcutMonitor()
    @ObservationIgnored private let recorder = MicrophoneRecorder()
    @ObservationIgnored private var meterTask: Task<Void, Never>?
    @ObservationIgnored private var unheardTask: Task<Void, Never>?
    @ObservationIgnored private var waitingTask: Task<Void, Never>?
    /// Only transcription and insertion wait in line. The next press can
    /// record as soon as the previous one has released the microphone.
    @ObservationIgnored private var transcription: (id: UUID, task: Task<Void, Never>)?
    @ObservationIgnored private let overlay = RecordingOverlay()
    @ObservationIgnored private let soundControl = RecordingSoundControl()
    /// The app that was in front when the current recording started.
    @ObservationIgnored private var targetApp: NSRunningApplication?
    /// The microphone of the current recording, and when it started.
    @ObservationIgnored private var microphoneName = ""
    @ObservationIgnored private var startTime = ContinuousClock.now

    /// - Parameter onToggleRecording: What the Record shortcut does. The
    ///   shortcuts are all watched in one place, here.
    init(
        speechModels: SpeechModelManager, speakers: SpeakerAnalysisController, modelContainer: ModelContainer,
        onToggleRecording: @escaping () -> Void
    ) {
        self.speechModels = speechModels
        self.speakers = speakers
        self.modelContainer = modelContainer
        keyMonitor.isRecording = { [weak self] in self?.phase == .recording }
        keyMonitor.onStart = { [weak self] in self?.startRecording() }
        keyMonitor.onFinish = { [weak self] send in self?.finishRecording(send: send) }
        keyMonitor.onCancel = { [weak self] in self?.cancelRecording() }
        keyMonitor.onToggleRecording = onToggleRecording
        // Not from within the event tap, which has to answer at once.
        keyMonitor.onPasteLast = { [weak self] in Task { self?.pasteLast() } }
    }

    /// Starts listening for the shortcuts. Call again once Accessibility access changes.
    func startMonitoring() {
        keyMonitor.start()
    }

    /// Stops listening for the shortcuts, once Accessibility access is gone:
    /// a tap left behind would never deliver another event.
    func stopMonitoring() {
        keyMonitor.stop()
    }

    // MARK: Recording

    /// Finishes the dictation that is recording, if any, as its shortcut does.
    func finish() {
        finishRecording()
    }

    private func startRecording() {
        guard phase != .recording else { return }
        lastError = nil
        lastTextIsOnClipboard = false
        silentMicrophone = nil
        hideUnheard()
        hideTextWaiting()

        guard speechModels.selectedModel != nil else {
            lastError = TranscriptionError.noModelSelected.localizedDescription
            return
        }
        guard MicrophoneAccess.isGranted else {
            // The shortcut is mostly pressed in another app, where the
            // notice in the main window is out of sight: ask there and then.
            MicrophoneAccess.recover()
            return
        }

        // The microphone chosen in Settings, or the system's if that one is
        // not connected. Named every time, so going back to the system's
        // microphone takes effect too.
        let chosen = UserDefaults.standard.string(forKey: SettingsKey.microphoneUID) ?? ""
        let microphone = AudioDevices.device(withUID: chosen) ?? AudioDevices.defaultDevice(.input)
        // Before the start sound, which would count as something playing.
        soundControl.begin(microphone: microphone)
        do {
            try recorder.start(device: microphone)
        } catch {
            soundControl.end()
            ErrorLog.record(error, in: "Dictation")
            lastError = error.localizedDescription
            return
        }
        targetApp = NSWorkspace.shared.frontmostApplication
        microphoneName = microphone.flatMap(AudioDevices.name(of:)) ?? String(localized: "the microphone")
        startTime = .now
        levels = Array(repeating: 0, count: Self.levelCount)
        SoundEffects.shared.play(.start)
        setPhase(.recording)
        startMeter()
        // It may have left memory while unused: load it while the user talks.
        speechModels.preloadSelectedModel()
    }

    private func cancelRecording() {
        guard phase == .recording else { return }
        _ = recorder.stop()
        endSound()
        setPhase(transcription == nil ? .idle : .transcribing)
    }

    /// Puts the Mac's sound back as it was, then plays the stop sound, so it
    /// is heard at the usual volume.
    private func endSound() {
        soundControl.end()
        SoundEffects.shared.play(.stop)
    }

    /// - Parameter send: Press Return after the text, to send it as a message.
    private func finishRecording(send: Bool = false) {
        guard phase == .recording else { return }
        let recording = recorder.stop()
        endSound()
        let heldTime = ContinuousClock.now - startTime
        guard !recording.samples.isEmpty, recording.sampleRate > 0 else {
            setPhase(transcription == nil ? .idle : .transcribing)
            if transcription == nil {
                showUnheard(UnheardDictation(samples: [], heldTime: heldTime, microphone: microphoneName))
            }
            return
        }

        setPhase(.transcribing)
        let previous = transcription?.task
        let id = UUID()
        let task = Task { [targetApp, microphoneName] in
            await previous?.value
            var unheard: UnheardDictation?
            var isLeftOut = false
            do {
                let replacer = modelContainer.mainContext.vocabularyReplacer()
                let options = TranscriptionOptions(
                    language: UserDefaults.standard.spokenLanguage, detectsUnsupportedLanguage: true
                )
                var modelName: String?
                let transcript = try await speechModels.transcribe(
                    .samples(recording.samples, sampleRate: recording.sampleRate), options: options,
                    onModel: { modelName = $0.name }
                )
                // A subsequent press may already belong to a different app.
                // Keep this result in history without typing into that app.
                let inTarget = targetApp == NSWorkspace.shared.frontmostApplication
                let preceding = inTarget && Self.autocapitalizes ? Autocapitalization.textBeforeCursor() : nil
                let replaced = replacer.apply(to: transcript.text)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let text = Autocapitalization.apply(to: replaced, after: preceding)
                if text.isEmpty {
                    unheard = UnheardDictation(
                        samples: recording.samples, heldTime: heldTime, microphone: microphoneName
                    )
                }
                isLeftOut = !inTarget && !text.isEmpty
                if inTarget, !text.isEmpty {
                    let isInserted = TextInserter.insert(text)
                    if transcription?.id == id, phase != .recording {
                        lastTextIsOnClipboard = !isInserted
                    }
                    if send, isInserted {
                        // Once the app in front has taken the pasted text.
                        try? await Task.sleep(for: .milliseconds(200))
                        if targetApp == NSWorkspace.shared.frontmostApplication {
                            TextInserter.pressReturn()
                        }
                    }
                }
                // After the text is in place, so keeping the recording does
                // not hold it up. One in which there was sound but no words
                // is kept for a while too: if the words were missed, this is
                // the only copy. One of silence or a slip of the finger is not.
                let isWorthKeeping = !text.isEmpty || unheard?.reason == .noSpeech
                let audioFileName = isWorthKeeping
                    ? try? await DictationAudioStore.store(recording.samples, sampleRate: recording.sampleRate) : nil
                var segments = replacer.timedSegments(of: transcript)
                if !segments.isEmpty {
                    segments[0].text = Autocapitalization.apply(to: segments[0].text, after: preceding)
                }
                // Text is saved even if its recording could not be written.
                if !text.isEmpty || audioFileName != nil {
                    try save(
                        text, segments: segments, modelName: modelName, targetApp: targetApp,
                        duration: recording.duration, audioFileName: audioFileName ?? "",
                        waveform: audioFileName == nil ? nil : DictationAudioStore.waveform(of: recording.samples)
                    )
                }
            } catch {
                ErrorLog.record(error, in: "Dictation")
                if transcription?.id == id, phase != .recording {
                    lastError = error.localizedDescription
                }
            }
            guard transcription?.id == id else { return }
            transcription = nil
            if phase == .transcribing {
                setPhase(.idle)
                showUnheard(unheard)
                if isLeftOut { showTextWaiting() }
            }
        }
        transcription = (id, task)
    }

    // MARK: Last dictation

    /// Types the last dictation again, where the cursor is now.
    func pasteLast() {
        // One that is under way is about to be the last.
        guard phase == .idle, let last = lastText() else {
            NSSound.beep()
            return
        }
        hideTextWaiting()
        overlay.update(for: self)
        let preceding = Self.autocapitalizes ? Autocapitalization.textBeforeCursor() : nil
        lastTextIsOnClipboard = !TextInserter.insert(Autocapitalization.apply(to: last, after: preceding))
    }

    /// From the history, so it has any corrections made there.
    private func lastText() -> String? {
        var newest = FetchDescriptor<Dictation>(
            predicate: #Predicate { $0.text != "" }, sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        newest.fetchLimit = 1
        return try? modelContainer.mainContext.fetch(newest).first?.text
    }

    /// Says where the text went, which was kept from an app it was not meant for.
    private func showTextWaiting() {
        isTextWaiting = true
        overlay.update(for: self)
        waitingTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled, let self else { return }
            hideTextWaiting()
            overlay.update(for: self)
        }
    }

    private func hideTextWaiting() {
        waitingTask?.cancel()
        waitingTask = nil
        isTextWaiting = false
    }

    // MARK: Nothing heard

    /// Says so where the user is looking, which is mostly another app: without
    /// it the recording window would just go away.
    private func showUnheard(_ unheard: UnheardDictation?) {
        guard let unheard else { return }
        self.unheard = unheard
        silentMicrophone = unheard.reason == .noSound ? unheard.microphone : nil
        overlay.update(for: self)
        hideUnheard(after: unheard.visibleTime)
    }

    /// Keeps the message while the user is choosing another microphone in it.
    func keepUnheard() {
        unheardTask?.cancel()
    }

    func hideUnheard(after delay: Duration) {
        unheardTask?.cancel()
        unheardTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            hideUnheard()
            overlay.update(for: self)
        }
    }

    private func hideUnheard() {
        unheardTask?.cancel()
        unheardTask = nil
        unheard = nil
    }

    private static var autocapitalizes: Bool {
        UserDefaults.standard.object(forKey: SettingsKey.autocapitalizeInsert) as? Bool
            ?? SettingsDefault.autocapitalizeInsert
    }

    private func startMeter() {
        meterTask = Task { [weak self] in
            var lastInput = ContinuousClock.now
            var hasReceivedSignal = false
            var retried = false
            var nextRetry = lastInput
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, let self, phase == .recording else { return }
                let now = ContinuousClock.now
                let incoming = recorder.takeLevels(limit: Self.levelCount)
                if !incoming.isEmpty {
                    // Map -65…-5 dBFS onto the bars, including quiet speech.
                    let bars = incoming.map { rms -> Float in
                        let decibels = 20 * log10(max(rms, 1e-6))
                        return min(1, max(0, (decibels + 65) / 60))
                    }
                    levels = Array(levels.dropFirst(bars.count)) + bars
                    // Once the input is working, silence is a normal pause.
                    if hasReceivedSignal || incoming.contains(where: { $0 > 0 }) {
                        hasReceivedSignal = true
                        lastInput = now
                        if noMicrophoneSignal { noMicrophoneSignal = false }
                    }
                }

                // An engine can start successfully but deliver no buffers, or
                // only digital zeros. Never restart on quiet speech or a pause.
                let stalled = now - lastInput
                if !retried, stalled >= .milliseconds(800), now >= nextRetry {
                    do {
                        // A muted device can become available again.
                        nextRetry = now + .milliseconds(400)
                        retried = try recorder.restartIfStalled()
                        if retried {
                            hasReceivedSignal = false
                            lastInput = .now
                            continue
                        }
                    } catch {
                        ErrorLog.record(error, in: "Dictation")
                        lastError = error.localizedDescription
                        noMicrophoneSignal = true
                        return
                    }
                }
                let timeout: Duration = retried ? .milliseconds(800) : .milliseconds(1600)
                if !noMicrophoneSignal, stalled >= timeout {
                    noMicrophoneSignal = true
                }
            }
        }
    }

    private func setPhase(_ newPhase: Phase) {
        if newPhase != .recording {
            meterTask?.cancel()
            meterTask = nil
            noMicrophoneSignal = false
        }
        phase = newPhase
        overlay.update(for: self)
    }

    // MARK: Storage

    private func save(
        _ text: String, segments: [Transcript.Segment], modelName: String?, targetApp: NSRunningApplication?,
        duration: TimeInterval, audioFileName: String, waveform: Data?
    ) throws {
        let context = modelContainer.mainContext
        let dictation = Dictation(
            text: text,
            transcriptionModelName: modelName,
            duration: duration,
            appName: targetApp?.localizedName ?? "",
            appBundleID: targetApp?.bundleIdentifier ?? "",
            audioFileName: audioFileName,
            waveformData: waveform,
            segments: text.isEmpty ? [] : segments
        )
        context.insert(dictation)
        try context.save()
        speakers.analyzeIfEnabled(dictation)
    }
}
