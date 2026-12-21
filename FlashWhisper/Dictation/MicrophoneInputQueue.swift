//
//  MicrophoneInputQueue.swift
//  FlashWhisper
//

import AudioToolbox
import Foundation

/// A second path to the same microphone when an engine has started but its
/// tap is silent. Request the recording's existing rate, even if the device
/// has changed rates in the meantime.
nonisolated final class MicrophoneInputQueue {
    private let queue: AudioQueueRef

    init(uid: String, sampleRate: Double, receive: @escaping @Sendable (UnsafeBufferPointer<Float>) -> Bool) throws {
        let stride = UInt32(MemoryLayout<Float>.stride)
        var format = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagsNativeFloatPacked,
            mBytesPerPacket: stride, mFramesPerPacket: 1, mBytesPerFrame: stride,
            mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0
        )
        let callbacks = DispatchQueue(label: "MicrophoneInputQueue", qos: .userInitiated)
        var input: AudioQueueRef?
        try Self.check(AudioQueueNewInputWithDispatchQueue(&input, &format, 0, callbacks) { queue, buffer, _, _, _ in
            let audio = buffer.pointee
            let frames = UnsafeBufferPointer(
                start: audio.mAudioData.assumingMemoryBound(to: Float.self),
                count: Int(audio.mAudioDataByteSize / stride)
            )
            if receive(frames) {
                AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
            }
        })
        guard let input else { throw MicrophoneRecorder.RecorderError.noInputDevice }
        do {
            try withUnsafePointer(to: uid as CFString) {
                try Self.check(AudioQueueSetProperty(
                    input, kAudioQueueProperty_CurrentDevice, $0, UInt32(MemoryLayout<CFString>.size)
                ))
            }
            // Three 20 ms buffers let the queue keep filling while one is read.
            let size = UInt32(sampleRate * 0.020) * stride
            for _ in 0..<3 {
                var buffer: AudioQueueBufferRef?
                try Self.check(AudioQueueAllocateBuffer(input, size, &buffer))
                guard let buffer else { throw MicrophoneRecorder.RecorderError.noInputDevice }
                try Self.check(AudioQueueEnqueueBuffer(input, buffer, 0, nil))
            }
            try Self.check(AudioQueueStart(input, nil))
        } catch {
            AudioQueueDispose(input, true)
            throw error
        }
        queue = input
    }

    deinit {
        AudioQueueDispose(queue, true)
    }

    private static func check(_ status: OSStatus) throws {
        if status != noErr { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
