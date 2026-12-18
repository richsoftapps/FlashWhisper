//
//  DictationController.swift
//  FlashWhisper
//

import AppKit
import AVFoundation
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
    @ObservationIgnored private let modelContainer: ModelContainer
    @ObservationIgnored private let keyMonitor = ShortcutMonitor()
    @ObservationIgnored private let recorder = MicrophoneRecorder()
    @ObservationIgnored private let overlay = RecordingOverlay()
    @ObservationIgnored private let soundControl = RecordingSoundControl()
    /// The app that was in front when the current recording started.
    @ObservationIgnored private var targetApp: NSRunningApplication?

    init(speechModels: SpeechModelManager, modelContainer: ModelContainer) {
        self.speechModels = speechModels
        self.modelContainer = modelContainer
        keyMonitor.isRecording = { [weak self] in self?.phase == .recording }
        keyMonitor.onStart = { [weak self] in self?.startRecording() }
        keyMonitor.onFinish = { [weak self] send in self?.finishRecording(send: send) }
        keyMonitor.onCancel = { [weak self] in self?.cancelRecording() }
    }

    /// Starts listening for the shortcuts. Call again once Accessibility access changes.
    func startMonitoring() {
        keyMonitor.start()
    }

    // MARK: Recording

    private func startRecording() {
        guard phase == .idle else { return }
        lastError = nil
        lastTextIsOnClipboard = false

        guard speechModels.selectedModel != nil else {
            lastError = TranscriptionError.noModelSelected.localizedDescription
            return
        }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            lastError = String(localized: "FlashWhisper does not have access to the microphone.")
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
            try recorder.start(device: microphone) { [weak self] level in
                Task { @MainActor [weak self] in self?.append(level: level) }
            }
        } catch {
            soundControl.end()
            lastError = error.localizedDescription
            return
        }
        SoundEffects.shared.play(.start)
        targetApp = NSWorkspace.shared.frontmostApplication
        levels = Array(repeating: 0, count: Self.levelCount)
        setPhase(.recording)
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
                let transcript = try await speechModels.transcribe(
                    .samples(recording.samples, sampleRate: recording.sampleRate), options: options
                )
                var text = vocabulary.replacer.apply(to: transcript.text)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if Self.autocapitalizes {
                    text = Autocapitalization.apply(to: text, after: Autocapitalization.textBeforeCursor())
                }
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
                save(
                    text, duration: recording.duration, audioFileName: audioFileName ?? "",
                    waveform: audioFileName == nil ? nil : DictationAudioStore.waveform(of: recording.samples)
                )
            } catch {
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

    private func save(_ text: String, duration: TimeInterval, audioFileName: String, waveform: Data?) {
        let context = modelContainer.mainContext
        context.insert(Dictation(
            text: text,
            duration: duration,
            appName: targetApp?.localizedName ?? "",
            appBundleID: targetApp?.bundleIdentifier ?? "",
            audioFileName: audioFileName,
            waveformData: waveform
        ))
        try? context.save()
    }
}
