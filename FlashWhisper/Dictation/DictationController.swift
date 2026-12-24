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
    /// The shortcut that started the current recording, which decides how it ends.
    private(set) var startedBy = ShortcutAction.pushToTalk
    /// Why the last dictation produced no text, until the next one starts.
    private(set) var lastError: String?
    /// The last dictation, kept to try again, if it could not be transcribed.
    private(set) var failedDictation: Dictation?
    /// Set when the last text could not be typed and was left on the clipboard.
    private(set) var lastTextIsOnClipboard = false
    /// Set for a moment after a dictation in which nothing was heard.
    private(set) var unheard: UnheardDictation?
    /// Set for a moment after a dictation that failed.
    private(set) var failure: DictationFailure?
    /// Set for a moment after a dictation was cancelled.
    private(set) var cancelled: CancelledDictation?
    /// Set for a moment after a dictation whose text was not inserted.
    private(set) var waitingText: WaitingText?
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
    @ObservationIgnored private var messageTask: Task<Void, Never>?
    /// What `failure` is about, while it can be tried again.
    @ObservationIgnored private var failedAttempt: DictationAttempt?
    /// Only transcription and insertion wait in line. The next press can
    /// record as soon as the previous one has released the microphone.
    @ObservationIgnored private var transcription: (id: UUID, task: Task<Void, Never>)?
    @ObservationIgnored private let overlay: RecordingOverlay?
    @ObservationIgnored private let output: DictationOutput
    @ObservationIgnored private let onChooseModel: () -> Void
    @ObservationIgnored private let soundControl = RecordingSoundControl()
    @ObservationIgnored private var storage = DictationStorage.audioAndText
    /// The app that was in front when the current recording started.
    @ObservationIgnored private var targetApp: NSRunningApplication?
    /// The microphone of the current recording, and when it started.
    @ObservationIgnored private var microphoneName = ""
    @ObservationIgnored private var startTime = ContinuousClock.now

    /// - Parameters:
    ///   - onToggleRecording: What the Record shortcut does. The shortcuts are
    ///     all watched in one place, here.
    ///   - onChooseModel: Shows the models, which the main window may have to open for.
    ///   - overlay: `nil` for no window over the other apps.
    init(
        speechModels: SpeechModelManager, speakers: SpeakerAnalysisController, modelContainer: ModelContainer,
        onToggleRecording: @escaping () -> Void, onChooseModel: @escaping () -> Void = {},
        output: DictationOutput = .live, overlay: RecordingOverlay? = RecordingOverlay()
    ) {
        self.onChooseModel = onChooseModel
        self.output = output
        self.overlay = overlay
        self.speechModels = speechModels
        self.speakers = speakers
        self.modelContainer = modelContainer
        keyMonitor.isRecording = { [weak self] in self?.phase == .recording }
        keyMonitor.onStart = { [weak self] in self?.startRecording(by: $0) }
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

    private func startRecording(by action: ShortcutAction) {
        guard phase != .recording else { return }
        startedBy = action
        lastTextIsOnClipboard = false
        silentMicrophone = nil
        hideUnheard()
        waitingText = nil
        cancelled = nil
        // Last, as it also takes the window with these messages away.
        dismissError()

        guard speechModels.selectedModel != nil else {
            lastError = TranscriptionError.noModelSelected.localizedDescription
            failure = .noModel
            showMessages()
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
            failure = .notRecorded(error)
            showMessages()
            return
        }
        targetApp = NSWorkspace.shared.frontmostApplication
        storage = .current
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
        let recording = recorder.stop()
        endSound()
        setPhase(transcription == nil ? .idle : .transcribing)
        keepCancelled(DictationAttempt(
            recording: recording, heldTime: ContinuousClock.now - startTime, microphone: microphoneName,
            storage: storage, targetApp: targetApp
        ))
    }

    /// Offers to undo cancelling, if there is anything to bring back.
    func keepCancelled(_ attempt: DictationAttempt) {
        cancelled = CancelledDictation(attempt)
        // Also those of a dictation before this one.
        showMessages()
    }

    /// Goes on with the cancelled dictation as if it had been finished, for
    /// the app that is in front now.
    func undoCancel() {
        guard phase == .idle, var attempt = cancelled?.attempt else { return }
        cancelled = nil
        attempt.targetApp = output.frontApp()
        transcribe(attempt)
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
                showMessages()
            }
            return
        }

        transcribe(DictationAttempt(
            recording: recording, heldTime: heldTime, microphone: microphoneName, storage: storage,
            targetApp: targetApp, send: send
        ))
    }

    /// Transcribes the dictation that failed once more, for the app that is in front now.
    func retry() {
        guard phase == .idle, var attempt = failedAttempt else { return }
        dismissError()
        attempt.targetApp = output.frontApp()
        attempt.send = false
        transcribe(attempt)
    }

    /// Turns a recording into text, once those before it are done, and inserts it.
    func transcribe(_ attempt: DictationAttempt) {
        setPhase(.transcribing)
        let previous = transcription?.task
        let id = UUID()
        let recording = attempt.recording
        let targetApp = attempt.targetApp
        let storage = attempt.storage
        let profile = DictationProfile.current(for: targetApp?.bundleIdentifier)
        let options = profile.options(defaultLanguage: UserDefaults.standard.spokenLanguage)
        let task = Task {
            await previous?.value
            var unheard: UnheardDictation?
            // What was said, and whether it went where it was meant to.
            var text = ""
            var inTarget = false
            do {
                let replacer = modelContainer.mainContext.vocabularyReplacer()
                var modelName: String?
                let transcript = try await speechModels.transcribe(
                    .samples(recording.samples, sampleRate: recording.sampleRate), options: options,
                    onModel: { modelName = $0.name }
                )
                // A subsequent press may already belong to a different app.
                // Keep this result in history without typing into that app.
                inTarget = targetApp == output.frontApp()
                let preceding = inTarget && Self.autocapitalizes && profile.style != .code
                    ? Autocapitalization.textBeforeCursor() : nil
                let corrected = profile.format(replacer.apply(to: transcript), after: preceding)
                text = corrected.text
                if text.isEmpty {
                    unheard = UnheardDictation(
                        samples: recording.samples, heldTime: attempt.heldTime, microphone: attempt.microphone
                    )
                } else if inTarget {
                    let isInserted = output.insert(text)
                    if transcription?.id == id, phase != .recording {
                        lastTextIsOnClipboard = !isInserted
                    }
                    if attempt.send, isInserted {
                        // Once the app in front has taken the pasted text.
                        try? await Task.sleep(for: .milliseconds(200))
                        if targetApp == output.frontApp() {
                            TextInserter.pressReturn()
                        }
                    }
                } else if !storage.keepsText {
                    // Nothing else would have it.
                    output.copy(text)
                    waitingText = .onClipboard
                }
                // After the text is in place, so keeping the recording does
                // not hold it up. One in which there was sound but no words
                // is kept for a while too: if the words were missed, this is
                // the only copy. One of silence or a slip of the finger is not.
                let isWorthKeeping = !text.isEmpty || unheard?.reason == .noSpeech
                let audioFileName = storage.keepsAudio && isWorthKeeping
                    ? try? await DictationAudioStore.store(recording.samples, sampleRate: recording.sampleRate) : nil
                // Text is saved even if its recording could not be written.
                if storage.keepsText, !text.isEmpty || audioFileName != nil {
                    try save(
                        text, segments: corrected.segments, modelName: modelName, targetApp: targetApp,
                        duration: recording.duration, audioFileName: audioFileName ?? "",
                        waveform: audioFileName == nil ? nil : DictationAudioStore.waveform(of: recording.samples)
                    )
                    // This one takes the place of the entry it failed with,
                    // unless that was transcribed from its own page meanwhile.
                    if let failed = attempt.failed, failed.modelContext != nil, !failed.isDeleted,
                       failed.transcriptionFailed {
                        failed.delete()
                    }
                    if !inTarget, !text.isEmpty { waitingText = .inHistory }
                }
            } catch {
                // Said even if another dictation has begun since: once that one is done.
                ErrorLog.record(error, in: "Dictation")
                if text.isEmpty {
                    var attempt = attempt
                    if attempt.failed?.modelContext == nil || attempt.failed?.isDeleted == true {
                        attempt.failed = await keepFailed(recording, targetApp: targetApp, storage: storage)
                    }
                    failedDictation = attempt.failed
                    failedAttempt = attempt
                    failure = .notTranscribed(error, isKept: attempt.failed != nil)
                } else {
                    // Only the history does not have it.
                    if !inTarget {
                        output.copy(text)
                        waitingText = .onClipboard
                    }
                    failure = .notSaved(error)
                }
                lastError = error.localizedDescription
            }
            guard transcription?.id == id else { return }
            transcription = nil
            if phase == .transcribing {
                setPhase(.idle)
                showUnheard(unheard)
                showMessages()
            }
        }
        transcription = (id, task)
    }

    // MARK: Messages

    /// Shows what the user should know about the last dictations, one after
    /// the other, for as long as no other is under way.
    private func showMessages() {
        messageTask?.cancel()
        overlay?.update(for: self)
        guard phase == .idle, let time = failure?.visibleTime ?? cancelled?.visibleTime ?? waitingText.map({ _ in .seconds(6) }) else { return }
        messageTask = Task { [weak self] in
            try? await Task.sleep(for: time)
            guard !Task.isCancelled else { return }
            self?.dismissMessage()
        }
    }

    /// Takes the message in the recording window away. The one in the main
    /// window stays, and so does the recording if the history has it.
    func dismissMessage() {
        if failure != nil {
            failure = nil
            failedAttempt = nil
        } else if cancelled != nil {
            cancelled = nil
        } else {
            waitingText = nil
        }
        showMessages()
    }

    /// Opens the list of models, from the recording window.
    func chooseModel() {
        dismissMessage()
        onChooseModel()
    }

    // MARK: Last dictation

    /// Types the last dictation again, where the cursor is now.
    func pasteLast() {
        // One that is under way is about to be the last.
        guard DictationStorage.current != .off, phase == .idle, let last = lastText() else {
            NSSound.beep()
            return
        }
        waitingText = nil
        showMessages()
        let preceding = Self.autocapitalizes ? Autocapitalization.textBeforeCursor() : nil
        lastTextIsOnClipboard = !output.insert(Autocapitalization.apply(to: last, after: preceding))
    }

    /// From the history, so it has any corrections made there.
    private func lastText() -> String? {
        var newest = FetchDescriptor<Dictation>(
            predicate: #Predicate { $0.text != "" }, sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        newest.fetchLimit = 1
        return try? modelContainer.mainContext.fetch(newest).first?.text
    }

    // MARK: Nothing heard

    /// Says so where the user is looking, which is mostly another app: without
    /// it the recording window would just go away.
    private func showUnheard(_ unheard: UnheardDictation?) {
        guard let unheard else { return }
        self.unheard = unheard
        silentMicrophone = unheard.reason == .noSound ? unheard.microphone : nil
        overlay?.update(for: self)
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
            overlay?.update(for: self)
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
        overlay?.update(for: self)
    }

    func dismissSilentMicrophone() {
        silentMicrophone = nil
    }

    func dismissClipboardNotice() {
        lastTextIsOnClipboard = false
    }

    /// Takes the message about the last dictation away.
    func dismissError() {
        lastError = nil
        failedDictation = nil
        failure = nil
        failedAttempt = nil
        showMessages()
    }

    // MARK: Storage

    /// Keeps what was said when it could not be transcribed, or it would have
    /// to be said again. Only if the user has dictations kept with their audio.
    func keepFailed(
        _ recording: MicrophoneRecorder.Recording, targetApp: NSRunningApplication?, storage: DictationStorage
    ) async -> Dictation? {
        guard storage.keepsAudio else { return nil }
        do {
            let name = try await DictationAudioStore.store(recording.samples, sampleRate: recording.sampleRate)
            do {
                return try save(
                    "", segments: [], modelName: Dictation.noModel, targetApp: targetApp,
                    duration: recording.duration, audioFileName: name,
                    waveform: DictationAudioStore.waveform(of: recording.samples)
                )
            } catch {
                DictationAudioStore.delete(fileNamed: name)
                throw error
            }
        } catch {
            ErrorLog.record(error, in: "Dictation")
            return nil
        }
    }

    @discardableResult
    private func save(
        _ text: String, segments: [Transcript.Segment], modelName: String?, targetApp: NSRunningApplication?,
        duration: TimeInterval, audioFileName: String, waveform: Data?
    ) throws -> Dictation {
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
        do {
            try context.save()
        } catch {
            // Its audio is deleted, so there is nothing left to try again with.
            if dictation.transcriptionFailed { context.delete(dictation) }
            throw error
        }
        if !dictation.transcriptionFailed { speakers.analyzeIfEnabled(dictation) }
        return dictation
    }
}
