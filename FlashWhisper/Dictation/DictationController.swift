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
    /// Why the last dictation produced no text, until the next one starts.
    private(set) var lastError: String?
    /// Set when the last text could not be typed and was left on the clipboard.
    private(set) var lastTextIsOnClipboard = false

    static let levelCount = 72
    /// Shorter recordings are treated as an accidental tap of the shortcut.
    private static let minimumDuration: TimeInterval = 0.3

    @ObservationIgnored private let speechModels: SpeechModelManager
    @ObservationIgnored private let speakers: SpeakerAnalysisController
    @ObservationIgnored private let modelContainer: ModelContainer
    @ObservationIgnored private let keyMonitor = ShortcutMonitor()
    @ObservationIgnored private let recorder = MicrophoneRecorder()
    @ObservationIgnored private let overlay = RecordingOverlay()
    @ObservationIgnored private let soundControl = RecordingSoundControl()
    /// The app that was in front when the current recording started.
    @ObservationIgnored private var targetApp: NSRunningApplication?
    /// A recording that has started but is not shown or heard yet: the
    /// shortcut key may still turn out to be a tap. `phase` stays `idle`.
    @ObservationIgnored private var hiddenRecording: HiddenRecording?

    private struct HiddenRecording {
        /// The device being recorded from, or `nil` if recording could not start.
        var microphone: AudioDeviceID?
        /// Why recording could not start, to say once it is revealed.
        var failure: String?
        /// Recording could not start for want of the microphone, to ask for
        /// once it is revealed.
        var needsMicrophone = false
    }

    init(speechModels: SpeechModelManager, speakers: SpeakerAnalysisController, modelContainer: ModelContainer) {
        self.speechModels = speechModels
        self.speakers = speakers
        self.modelContainer = modelContainer
        keyMonitor.isRecording = { [weak self] in self?.phase == .recording }
        keyMonitor.onStart = { [weak self] in self?.startRecording() }
        keyMonitor.onStartQuietly = { [weak self] in self?.startRecording(hidden: true) }
        keyMonitor.onReveal = { [weak self] in self?.revealRecording() }
        keyMonitor.onDiscard = { [weak self] in self?.discardHiddenRecording() }
        keyMonitor.onFinish = { [weak self] send in self?.finishRecording(send: send) }
        keyMonitor.onCancel = { [weak self] in self?.cancelRecording() }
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

    /// Starts a dictation, or finishes the one that is recording: what the
    /// Dictate button in the window does, for when no shortcut is at hand.
    func toggleRecording() {
        switch phase {
        case .idle: startRecording()
        case .recording: finishRecording()
        case .transcribing: break
        }
    }

    /// - Parameter hidden: Record without showing or sounding it, until
    ///   `revealRecording`. Nothing the user can notice happens before then,
    ///   so that a tap of the shortcut key leaves no trace.
    private func startRecording(hidden: Bool = false) {
        guard phase == .idle, hiddenRecording == nil else { return }
        if hidden {
            hiddenRecording = HiddenRecording()
        } else {
            lastError = nil
            lastTextIsOnClipboard = false
        }
        func fail(_ message: String) {
            if hidden { hiddenRecording?.failure = message } else { lastError = message }
        }

        guard speechModels.selectedModel != nil else {
            fail(TranscriptionError.noModelSelected.localizedDescription)
            return
        }
        guard MicrophoneAccess.isGranted else {
            // The shortcut is mostly pressed in another app, where the
            // notice in the main window is out of sight: ask there and then.
            if hidden { hiddenRecording?.needsMicrophone = true } else { MicrophoneAccess.recover() }
            return
        }

        // The microphone chosen in Settings, or the system's if that one is
        // not connected. Named every time, so going back to the system's
        // microphone takes effect too.
        let chosen = UserDefaults.standard.string(forKey: SettingsKey.microphoneUID) ?? ""
        let microphone = AudioDevices.device(withUID: chosen) ?? AudioDevices.defaultDevice(.input)
        // Before the start sound, which would count as something playing.
        if !hidden { soundControl.begin(microphone: microphone) }
        do {
            try recorder.start(device: microphone) { [weak self] level in
                Task { @MainActor [weak self] in self?.append(level: level) }
            }
        } catch {
            if !hidden { soundControl.end() }
            ErrorLog.record(error, in: "Dictation")
            fail(error.localizedDescription)
            return
        }
        targetApp = NSWorkspace.shared.frontmostApplication
        levels = Array(repeating: 0, count: Self.levelCount)
        if hidden {
            hiddenRecording?.microphone = microphone
        } else {
            SoundEffects.shared.play(.start)
            setPhase(.recording)
        }
    }

    /// The shortcut key was held long enough: the hidden recording becomes
    /// an ordinary one, with everything it has heard so far.
    private func revealRecording() {
        guard let hidden = hiddenRecording else { return }
        hiddenRecording = nil
        lastError = hidden.failure
        lastTextIsOnClipboard = false
        if hidden.needsMicrophone { MicrophoneAccess.recover() }
        guard hidden.failure == nil, !hidden.needsMicrophone else { return }
        soundControl.begin(microphone: hidden.microphone)
        SoundEffects.shared.play(.start)
        setPhase(.recording)
    }

    /// The shortcut key was only tapped: drops the hidden recording.
    private func discardHiddenRecording() {
        guard let hidden = hiddenRecording else { return }
        hiddenRecording = nil
        if hidden.failure == nil { _ = recorder.stop() }
    }

    private func cancelRecording() {
        guard phase == .recording else { return }
        _ = recorder.stop()
        endSound()
        setPhase(.idle)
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
        guard recording.duration >= Self.minimumDuration else {
            setPhase(.idle)
            return
        }

        setPhase(.transcribing)
        Task {
            do {
                let vocabulary = modelContainer.mainContext.vocabulary()
                let options = TranscriptionOptions(language: Self.language(for: speechModels.selectedModel), vocabulary: vocabulary.hints)
                var modelName: String?
                let transcript = try await speechModels.transcribe(
                    .samples(recording.samples, sampleRate: recording.sampleRate), options: options,
                    onModel: { modelName = $0.name }
                )
                let preceding = Self.autocapitalizes ? Autocapitalization.textBeforeCursor() : nil
                let replaced = vocabulary.replacer.apply(to: transcript.text)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let text = Autocapitalization.apply(to: replaced, after: preceding)
                if !text.isEmpty {
                    let isInserted = TextInserter.insert(text)
                    lastTextIsOnClipboard = !isInserted
                    if send, isInserted {
                        // Once the app in front has taken the pasted text.
                        try? await Task.sleep(for: .milliseconds(200))
                        TextInserter.pressReturn()
                    }
                }
                // After the text is in place, so keeping the recording does
                // not hold it up. A dictation is saved even when empty, so
                // the history shows that nothing was heard, and even if its
                // recording could not be written.
                let audioFileName = try? await DictationAudioStore.store(
                    recording.samples, sampleRate: recording.sampleRate
                )
                var segments = vocabulary.replacer.timedSegments(of: transcript)
                if !segments.isEmpty {
                    segments[0].text = Autocapitalization.apply(to: segments[0].text, after: preceding)
                }
                try save(
                    text, segments: segments, modelName: modelName, duration: recording.duration,
                    audioFileName: audioFileName ?? "",
                    waveform: audioFileName == nil ? nil : DictationAudioStore.waveform(of: recording.samples)
                )
            } catch {
                ErrorLog.record(error, in: "Dictation")
                lastError = error.localizedDescription
            }
            setPhase(.idle)
        }
    }

    /// The language chosen in Settings, or `nil` to detect it: when none is
    /// chosen, or the model does not know the one that is.
    private static func language(for model: SpeechModel?) -> String? {
        let stored = UserDefaults.standard.string(forKey: SettingsKey.dictationLanguage) ?? ""
        return model?.selectableLanguages.contains(stored) == true ? stored : nil
    }

    private static var autocapitalizes: Bool {
        UserDefaults.standard.object(forKey: SettingsKey.autocapitalizeInsert) as? Bool
            ?? SettingsDefault.autocapitalizeInsert
    }

    private func append(level: Float) {
        guard phase == .recording else { return }
        // Speech RMS is small; the square root spreads it over the bar height.
        levels.removeFirst()
        levels.append(min(1, level.squareRoot() * 1.8))
    }

    private func setPhase(_ newPhase: Phase) {
        phase = newPhase
        overlay.update(for: self)
    }

    // MARK: Storage

    private func save(
        _ text: String, segments: [Transcript.Segment], modelName: String?,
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
