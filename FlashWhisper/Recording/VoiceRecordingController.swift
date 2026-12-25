//
//  VoiceRecordingController.swift
//  FlashWhisper
//

import AppKit
import AVFoundation
import Observation
import SwiftUI

/// Records the microphone, for as long as the user likes, and hands the
/// recording to the importer, which transcribes it and lists it on Home.
///
/// Unlike a dictation nothing is typed into another app, and unlike a meeting
/// the Mac's own sound is not part of it.
@Observable
final class VoiceRecordingController {
    enum Phase: Equatable {
        case idle
        /// Asking for access and opening the microphone.
        case starting
        case recording
        /// Putting the recording together after it ended.
        case saving
    }

    private(set) var phase: Phase = .idle
    private(set) var isPaused = false
    /// The last few seconds of the microphone, oldest first, from 0 to 1.
    private(set) var levels: [Float] = []
    /// Why the last recording could not be started or saved.
    private(set) var errorMessage: String?
    /// The folder of the recording that is being made or saved. Not one that
    /// was left behind.
    @ObservationIgnored private(set) var folder: URL?

    /// How many levels `levels` keeps.
    static let levelCount = 60

    @ObservationIgnored private var recorder: MeetingRecorder?
    @ObservationIgnored private let panel = VoiceRecordingPanel()
    @ObservationIgnored private let peaks = Peaks()
    @ObservationIgnored private var meterTask: Task<Void, Never>?
    @ObservationIgnored private var messageTask: Task<Void, Never>?
    @ObservationIgnored private var startedAt = Date.now
    /// Time spent paused, and when the pause under way began.
    @ObservationIgnored private var pausedSeconds: TimeInterval = 0
    @ObservationIgnored private var pausedSince: Date?
    @ObservationIgnored private let importer: FileImportController

    /// Called once the microphone is being recorded.
    @ObservationIgnored var onStart: () -> Void = {}

    init(importer: FileImportController) {
        self.importer = importer
    }

    var isRecording: Bool { phase == .recording }
    /// Between one state and the next, when it can be neither started nor stopped.
    var isBusy: Bool { phase == .starting || phase == .saving }

    /// Takes the message about the last recording away.
    func dismissError() {
        errorMessage = nil
        messageTask?.cancel()
        if phase == .idle { panel.hide() }
    }

    /// Says what went wrong over the other apps, where a recording is mostly
    /// started from. With the main window in front, its notice is enough.
    private func fail(_ error: any Error) {
        errorMessage = error.localizedDescription
        phase = .idle
        guard !NSApp.isActive || NSApp.keyWindow == nil else {
            panel.hide()
            return
        }
        panel.show(for: self)
        AccessibilityNotification.Announcement(error.localizedDescription).post()
        messageTask?.cancel()
        messageTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled, let self, phase == .idle else { return }
            // The notice in the main window stays.
            panel.hide()
        }
    }

    func toggle() async {
        if isRecording {
            await stop()
        } else {
            await start()
        }
    }

    /// How long has been recorded, pauses left out.
    func elapsed(at date: Date = .now) -> TimeInterval {
        guard phase == .recording else { return 0 }
        let paused = pausedSeconds + (pausedSince.map { date.timeIntervalSince($0) } ?? 0)
        return max(date.timeIntervalSince(startedAt) - paused, 0)
    }

    func start() async {
        guard phase == .idle else { return }
        phase = .starting
        errorMessage = nil
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        }
        guard MicrophoneAccess.isGranted else {
            phase = .idle
            MicrophoneAccess.recover()
            return
        }
        let chosen = UserDefaults.standard.string(forKey: SettingsKey.microphoneUID) ?? ""
        let microphone = AudioDevices.device(withUID: chosen) ?? AudioDevices.defaultDevice(.input)
        do {
            let recorder = try MeetingRecorder(isMeeting: false)
            do {
                try recorder.start(microphone: microphone, includesSystemAudio: false) { [peaks] level, isMicrophone in
                    peaks.note(level, isMicrophone: isMicrophone)
                }
            } catch {
                recorder.stop()
                MeetingRecorder.discard(recorder.folder)
                throw error
            }
            self.recorder = recorder
            folder = recorder.folder
            startedAt = .now
            pausedSeconds = 0
            pausedSince = nil
            isPaused = false
            levels = Array(repeating: 0, count: Self.levelCount)
            phase = .recording
            startMeter()
            panel.show(for: self)
            onStart()
        } catch {
            ErrorLog.record(error, in: "Recording")
            fail(error)
        }
    }

    func setPaused(_ paused: Bool) {
        guard phase == .recording, paused != isPaused else { return }
        recorder?.setPaused(paused)
        if paused {
            pausedSince = .now
        } else if let pausedSince {
            pausedSeconds += Date.now.timeIntervalSince(pausedSince)
            self.pausedSince = nil
        }
        isPaused = paused
    }

    private func startMeter() {
        meterTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled, let self, phase == .recording else { return }
                // Taken while paused too, so nothing old shows up on resuming.
                let level = peaks.take().microphone
                guard !isPaused else { continue }
                levels = Array(levels.dropFirst()) + [MeetingController.meterValue(of: level)]
            }
        }
    }

    /// Ends the recording as the app quits. The next launch finishes it.
    func endForQuitting() {
        recorder?.stop()
        recorder = nil
    }

    /// Ends the recording and queues it for transcription.
    func stop() async {
        guard phase == .recording, let recorder else { return }
        phase = .saving
        self.recorder = nil
        meterTask?.cancel()
        meterTask = nil
        recorder.stop()
        do {
            importer.enqueueRecording(try await MeetingRecorder.finish(recorder.folder))
        } catch {
            // Too short to be worth keeping.
            MeetingRecorder.discard(recorder.folder)
            folder = nil
            fail(error)
            return
        }
        folder = nil
        panel.hide()
        phase = .idle
    }
}
