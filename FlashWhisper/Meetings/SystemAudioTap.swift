//
//  SystemAudioTap.swift
//  FlashWhisper
//

import AVFoundation
import CoreAudio

/// Listens to everything the Mac plays, other than this app's own sounds,
/// through a Core Audio process tap. That needs the "System Audio Recording
/// Only" permission, and not the wider Screen Recording one.
nonisolated final class SystemAudioTap {
    enum TapError: LocalizedError {
        case unavailable(OSStatus)

        var errorDescription: String? {
            String(localized: "The sound from your Mac could not be recorded.")
        }
    }

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "SystemAudioTap", qos: .userInitiated)

    /// Starts listening.
    /// - Parameter onBuffer: Called on the tap's own queue with each piece of
    ///   audio and the host time it was played at. The buffer is only valid
    ///   during the call.
    func start(onBuffer: @escaping @Sendable (AVAudioPCMBuffer, UInt64) -> Void) throws {
        stop()
        do {
            let description = CATapDescription(stereoGlobalTapButExcludeProcesses: Self.ownProcess().map { [$0] } ?? [])
            description.uuid = UUID()
            description.name = "FlashWhisper"
            // Not listed among the Mac's devices, and the sound goes on playing.
            description.isPrivate = true
            description.muteBehavior = .unmuted
            try check(AudioHardwareCreateProcessTap(description, &tapID))

            var format = AudioStreamBasicDescription()
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioTapPropertyFormat,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            try check(AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &format))
            guard let audioFormat = AVAudioFormat(streamDescription: &format) else {
                throw TapError.unavailable(kAudioHardwareUnsupportedOperationError)
            }

            // A tap is read through an aggregate device made for it. The
            // output device comes along to give it a clock.
            var aggregate: [String: Any] = [
                kAudioAggregateDeviceNameKey: "FlashWhisper Meeting",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceTapListKey: [[
                    kAudioSubTapDriftCompensationKey: true,
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                ]],
            ]
            if let output = AudioDevices.defaultDevice(.output).flatMap(AudioDevices.uid(of:)) {
                aggregate[kAudioAggregateDeviceMainSubDeviceKey] = output
                aggregate[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: output]]
            }
            try check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID))

            // The tap's streams come last, after any inputs the output
            // device has of its own, as a headset does.
            let wanted = audioFormat.isInterleaved ? 1 : Int(audioFormat.channelCount)
            try check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { _, input, inputTime, _, _ in
                let all = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
                guard all.count >= wanted else { return }
                let own = AudioBufferList.allocate(maximumBuffers: wanted)
                defer { free(own.unsafeMutablePointer) }
                for index in 0..<wanted {
                    own[index] = all[all.count - wanted + index]
                }
                guard let buffer = AVAudioPCMBuffer(
                    pcmFormat: audioFormat, bufferListNoCopy: own.unsafePointer, deallocator: nil
                ) else { return }
                onBuffer(buffer, inputTime.pointee.mHostTime)
            })
            try check(AudioDeviceStart(aggregateID, procID))
        } catch {
            stop()
            throw error
        }
    }

    /// Stops listening. No call to `onBuffer` is under way once this returns.
    func stop() {
        if aggregateID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
        }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
        // Lets a call that had already started finish.
        queue.sync {}
    }

    deinit {
        stop()
    }

    private func check(_ status: OSStatus) throws {
        if status != noErr {
            throw TapError.unavailable(status)
        }
    }

    /// This app, as Core Audio knows it, to leave its own sounds out.
    private static func ownProcess() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var pid = getpid()
        var process = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &process
        )
        return status == noErr && process != kAudioObjectUnknown ? process : nil
    }
}
