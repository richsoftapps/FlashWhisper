//
//  SpeakerAnalysisController.swift
//  FlashWhisper
//

import Foundation
import Observation
import SwiftData

/// Works out who said what in imported files, and tracks that work so the
/// screens can show it.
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

    /// Files being analyzed, or whose analysis failed, by `ImportedFile.stableID`.
    private(set) var phases: [UUID: Phase] = [:]

    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]

    /// Whether every new import is analyzed without being asked.
    static var analyzesNewImports: Bool {
        UserDefaults.standard.bool(forKey: SettingsKey.identifySpeakersOnImport)
    }

    /// Labels each segment of `file` with its speaker, using the file's kept
    /// audio. Does nothing if the file is already being analyzed.
    func analyze(_ file: ImportedFile) {
        let id = file.stableID
        guard tasks[id] == nil else { return }
        let segments = file.segments
        guard !segments.isEmpty, let audioURL = ImportedAudioStore.url(forFileNamed: file.audioFileName) else {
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
                // Names belong to the old numbering.
                file.speakerNames = [:]
                file.segments = timeline.assigningSpeakers(to: segments)
                try? file.modelContext?.save()
                self?.phases[id] = nil
            } catch is CancellationError {
                self?.phases[id] = nil
            } catch {
                self?.phases[id] = .failed(error.localizedDescription)
            }
            self?.tasks[id] = nil
        }
    }

    /// Stops an analysis, or clears a failed one.
    func cancel(_ id: UUID) {
        tasks[id]?.cancel()
        if tasks[id] == nil {
            phases[id] = nil
        }
    }

    /// Applies a progress report, which can arrive late or out of order.
    private func advance(_ id: UUID, to phase: Phase) {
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
