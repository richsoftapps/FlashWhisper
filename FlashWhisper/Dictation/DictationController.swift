//
//  DictationController.swift
//  FlashWhisper
//

import AppKit
import AVFoundation
import Foundation
import Observation
import SwiftData

/// Push-to-talk dictation: hold fn to record, release to transcribe and insert
/// the text into the app in front.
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
    /// Shorter recordings are treated as an accidental tap of fn.
    private static let minimumDuration: TimeInterval = 0.3

    @ObservationIgnored private let speechModels: SpeechModelManager
    @ObservationIgnored private let modelContainer: ModelContainer
    @ObservationIgnored private let keyMonitor = FnKeyMonitor()
    @ObservationIgnored private let recorder = MicrophoneRecorder()
    @ObservationIgnored private let overlay = RecordingOverlay()
    /// The app that was in front when the current recording started.
    @ObservationIgnored private var targetApp: NSRunningApplication?

    init(speechModels: SpeechModelManager, modelContainer: ModelContainer) {
        self.speechModels = speechModels
        self.modelContainer = modelContainer
        keyMonitor.onPress = { [weak self] in self?.startRecording() }
        keyMonitor.onRelease = { [weak self] in self?.finishRecording() }
        keyMonitor.onInterrupt = { [weak self] in self?.cancelRecording() }
    }

    /// Starts listening for fn. Call again once Accessibility access changes.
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

        do {
            try recorder.start { [weak self] level in
                Task { @MainActor [weak self] in self?.append(level: level) }
            }
        } catch {
            lastError = error.localizedDescription
            return
        }
        targetApp = NSWorkspace.shared.frontmostApplication
        levels = Array(repeating: 0, count: Self.levelCount)
        setPhase(.recording)
    }

    private func cancelRecording() {
        guard phase == .recording else { return }
        _ = recorder.stop()
        setPhase(.idle)
    }

    private func finishRecording() {
        guard phase == .recording else { return }
        let recording = recorder.stop()
        guard recording.duration >= Self.minimumDuration else {
            setPhase(.idle)
            return
        }

        setPhase(.transcribing)
        Task {
            do {
                let vocabulary = modelContainer.mainContext.vocabulary()
                let options = TranscriptionOptions(vocabulary: vocabulary.hints)
                let transcript = try await speechModels.transcribe(
                    .samples(recording.samples, sampleRate: recording.sampleRate), options: options
                )
                let text = vocabulary.replacer.apply(to: transcript.text)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    lastTextIsOnClipboard = !TextInserter.insert(text)
                }
                // Saved even when empty, so the history shows that nothing was heard.
                save(text, duration: recording.duration)
            } catch {
                lastError = error.localizedDescription
            }
            setPhase(.idle)
        }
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

    private func save(_ text: String, duration: TimeInterval) {
        let context = modelContainer.mainContext
        context.insert(Dictation(
            text: text,
            duration: duration,
            appName: targetApp?.localizedName ?? "",
            appBundleID: targetApp?.bundleIdentifier ?? ""
        ))
        try? context.save()
    }
}
