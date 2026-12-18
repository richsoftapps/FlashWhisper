//
//  AudioSource+Samples.swift
//  FlashWhisper
//

import FluidAudio
import Foundation

nonisolated extension AudioSource {
    /// Sample rate every bundled engine expects.
    static let modelSampleRate: Double = 16_000

    /// The audio as mono 16 kHz samples, decoding and resampling as needed.
    func modelSamples() throws -> [Float] {
        switch self {
        case .file(let url):
            try AudioConverter().resampleAudioFile(url)
        case .samples(let samples, let sampleRate):
            sampleRate == Self.modelSampleRate ? samples : try AudioConverter().resample(samples, from: sampleRate)
        }
    }
}
