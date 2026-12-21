//
//  SpeakerAnalysisController.swift
//  FlashWhisper
//

import Foundation
import Observation
import SwiftData

/// A saved recording with timed text that speakers can be assigned to.
protocol SpeakerRecording: PersistentModel {
    var speakerAudioURL: URL? { get }
    var segments: [Transcript.Segment] { get set }
    var speakerNames: [Int: String] { get set }
}

extension ImportedFile: SpeakerRecording {
    var speakerAudioURL: URL? { ImportedAudioStore.url(forFileNamed: audioFileName) }
}

extension Dictation: SpeakerRecording {
    var speakerAudioURL: URL? { DictationAudioStore.url(forFileNamed: audioFileName) }
}

/// Works out who said what in dictations and imported files.
@Observable
final class SpeakerAnalysisController {
    enum Phase: Equatable {
        /// Fetching the speaker model, which happens once.
        case downloadingModel(Double)
        case loadingModel
        case analyzing(Double)
        case failed(String)

        var isRunning: Bool {
            if case .failed = self { return false }
            return true
        }
    }

    private var phases: [PersistentIdentifier: Phase] = [:]
    @ObservationIgnored private var tasks: [PersistentIdentifier: Task<Void, Never>] = [:]

    func phase(for recording: some SpeakerRecording) -> Phase? {
        phases[recording.persistentModelID]
    }

    /// Called once the complete transcript has been saved.
    func analyzeIfEnabled(_ recording: some SpeakerRecording) {
        guard UserDefaults.standard.bool(forKey: SettingsKey.identifySpeakersOnImport),
              !recording.segments.isEmpty, recording.speakerAudioURL != nil else { return }
        analyze(recording)
    }

    /// Manual analysis and retries work even when automatic analysis is off.
    func analyze(_ recording: some SpeakerRecording) {
        let id = recording.persistentModelID
        guard tasks[id] == nil else { return }
        let segments = recording.segments
        guard !segments.isEmpty, let audioURL = recording.speakerAudioURL else {
            phases[id] = .failed(String(localized: "This file has no audio or no timed transcript to work with."))
            return
        }

        phases[id] = .loadingModel
        tasks[id] = Task { [weak self] in
            do {
                try await SpeakerDiarizer.shared.prepare { [weak self] fraction in
                    Task { @MainActor [weak self] in self?.advance(id, to: .downloadingModel(fraction)) }
                }
                try Task.checkCancellation()
                self?.phases[id] = .loadingModel
                let samples = try await AudioFileDecoder.samples(from: audioURL)
                try Task.checkCancellation()
                self?.phases[id] = .analyzing(0)
                let timeline = try await SpeakerDiarizer.shared.timeline(of: samples) { [weak self] fraction in
                    Task { @MainActor [weak self] in self?.advance(id, to: .analyzing(fraction)) }
                }
                try Task.checkCancellation()
                guard let context = recording.modelContext, !recording.isDeleted else { throw CancellationError() }
                // Names belong to the old numbering.
                recording.speakerNames = [:]
                recording.segments = timeline.assigningSpeakers(to: segments)
                // In a recorded meeting it is known which voice came in
                // through the microphone.
                if let file = recording as? ImportedFile,
                   let speaking = ImportedAudioStore.speaking(forFileNamed: file.audioFileName),
                   let user = MeetingSpeaking.user(in: recording.segments, speaking: speaking) {
                    recording.speakerNames[user] = String(localized: "Me")
                }
                try context.save()
                self?.phases[id] = nil
            } catch is CancellationError {
                self?.phases[id] = nil
            } catch {
                ErrorLog.record(error, in: "Speaker identification")
                self?.phases[id] = .failed(error.localizedDescription)
            }
            self?.tasks[id] = nil
        }
    }

    /// Stops an analysis, or clears a failed one.
    func cancel(_ recording: some SpeakerRecording) {
        let id = recording.persistentModelID
        tasks[id]?.cancel()
        if tasks[id] == nil {
            phases[id] = nil
        }
    }

    /// Applies a progress report, which can arrive late or out of order.
    private func advance(_ id: PersistentIdentifier, to phase: Phase) {
        guard tasks[id] != nil, let current = phases[id] else { return }
        switch (current, phase) {
        case (.loadingModel, .downloadingModel):
            phases[id] = phase
        case (.downloadingModel(let old), .downloadingModel(let new)) where new > old:
            phases[id] = phase
        case (.analyzing(let old), .analyzing(let new)) where new > old:
            phases[id] = phase
        default:
            break
        }
    }
}
