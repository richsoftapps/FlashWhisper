//
//  AudioDevices.swift
//  FlashWhisper
//

import CoreAudio
import Foundation

/// The Mac's audio devices, as far as recording needs them: which
/// microphones there are, and the volume and mute of an input or output.
nonisolated enum AudioDevices {
    struct Microphone: Identifiable, Hashable, Sendable {
        /// Stays the same across restarts and replugging, unlike the device's id.
        let uid: String
        let name: String
        /// How it is connected, like "Built-in" or "USB". Empty if unknown.
        var type = ""
        /// An SF Symbol of what it looks like.
        var symbolName = "microphone"

        var id: String { uid }
    }

    enum Direction {
        case input
        case output

        fileprivate var scope: AudioObjectPropertyScope {
            self == .input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput
        }
    }

    // MARK: Devices

    /// Every device that can record, in the system's order.
    static func microphones() -> [Microphone] {
        allDevices().compactMap { device in
            guard hasStreams(device, .input), let uid = string(device, kAudioDevicePropertyDeviceUID) else { return nil }
            let name = string(device, kAudioObjectPropertyName) ?? uid
            return Microphone(
                uid: uid, name: name, type: type(of: device), symbolName: symbolName(of: device, named: name)
            )
        }
    }

    private static func symbolName(of device: AudioDeviceID, named name: String) -> String {
        let transport: UInt32? = value(device, kAudioDevicePropertyTransportType, initial: 0)
        return switch transport {
        case kAudioDeviceTransportTypeBuiltIn: name.contains("MacBook") ? "laptopcomputer" : "desktopcomputer"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: "headphones"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: "display"
        case kAudioDeviceTransportTypeContinuityCaptureWired, kAudioDeviceTransportTypeContinuityCaptureWireless: "iphone"
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: "waveform"
        default: "microphone"
        }
    }

    /// How the device is connected, in the words of the system's Sound settings.
    static func type(of device: AudioDeviceID) -> String {
        let transport: UInt32? = value(device, kAudioDevicePropertyTransportType, initial: 0)
        return switch transport {
        case kAudioDeviceTransportTypeBuiltIn: String(localized: "Built-in")
        case kAudioDeviceTransportTypeUSB: "USB"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: "Bluetooth"
        case kAudioDeviceTransportTypeHDMI: "HDMI"
        case kAudioDeviceTransportTypeDisplayPort: "DisplayPort"
        case kAudioDeviceTransportTypeThunderbolt: "Thunderbolt"
        case kAudioDeviceTransportTypeAirPlay: "AirPlay"
        case kAudioDeviceTransportTypeFireWire: "FireWire"
        case kAudioDeviceTransportTypeVirtual: String(localized: "Virtual")
        case kAudioDeviceTransportTypeAggregate: String(localized: "Aggregate")
        case kAudioDeviceTransportTypeContinuityCaptureWired, kAudioDeviceTransportTypeContinuityCaptureWireless:
            String(localized: "iPhone")
        default: ""
        }
    }

    /// The device with the given `Microphone.uid`, if it is connected.
    static func device(withUID uid: String) -> AudioDeviceID? {
        guard !uid.isEmpty else { return nil }
        return allDevices().first { string($0, kAudioDevicePropertyDeviceUID) == uid }
    }

    /// The device's `Microphone.uid`: the same across restarts and replugging.
    static func uid(of device: AudioDeviceID) -> String? {
        string(device, kAudioDevicePropertyDeviceUID)
    }

    static func sampleRate(of device: AudioDeviceID) -> Double? {
        value(device, kAudioDevicePropertyNominalSampleRate, initial: 0)
    }

    /// The device's name, as the system shows it.
    static func name(of device: AudioDeviceID) -> String? {
        string(device, kAudioObjectPropertyName)
    }

    /// The device the system records from or plays to by default.
    static func defaultDevice(_ direction: Direction) -> AudioDeviceID? {
        let selector = direction == .input
            ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice
        let device: AudioDeviceID? = value(AudioObjectID(kAudioObjectSystemObject), selector, initial: 0)
        return device == kAudioObjectUnknown ? nil : device
    }

    /// Calls `onChange` on the main queue whenever a device comes or goes, or
    /// the system records from another one, for as long as the app runs.
    static func observeInputs(_ onChange: @escaping @Sendable () -> Void) {
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice] {
            var address = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { _, _ in
                onChange()
            }
        }
    }

    /// Whether any app is playing or recording through the device right now.
    static func isRunning(_ device: AudioDeviceID) -> Bool {
        let running: UInt32? = value(device, kAudioDevicePropertyDeviceIsRunningSomewhere, initial: 0)
        return running ?? 0 != 0
    }

    // MARK: Volume

    /// The device's volume from 0 to 1, or `nil` if it has none to set, as
    /// with many USB microphones and HDMI outputs.
    static func volume(of device: AudioDeviceID, _ direction: Direction) -> Float? {
        for (selector, element) in volumeAddresses {
            if let volume: Float32 = value(device, selector, scope: direction.scope, element: element, initial: 0) {
                return volume
            }
        }
        return nil
    }

    /// - Returns: `false` if the device's volume cannot be set.
    @discardableResult
    static func setVolume(_ volume: Float, of device: AudioDeviceID, _ direction: Direction) -> Bool {
        let volume = Float32(min(max(volume, 0), 1))
        var done = false
        for (selector, element) in volumeAddresses {
            if set(device, selector, scope: direction.scope, element: element, to: volume) {
                // The first two are the device as a whole. Without them each
                // channel is set on its own.
                if element == kAudioObjectPropertyElementMain { return true }
                done = true
            }
        }
        return done
    }

    static func isMuted(_ device: AudioDeviceID, _ direction: Direction) -> Bool? {
        let muted: UInt32? = value(device, kAudioDevicePropertyMute, scope: direction.scope, initial: 0)
        return muted.map { $0 != 0 }
    }

    /// - Returns: `false` if the device cannot be muted.
    @discardableResult
    static func setMuted(_ muted: Bool, _ device: AudioDeviceID, _ direction: Direction) -> Bool {
        set(device, kAudioDevicePropertyMute, scope: direction.scope, to: UInt32(muted ? 1 : 0))
    }

    /// `kAudioHardwareServiceDeviceProperty_VirtualMainVolume`, which lives in
    /// AudioToolbox: the four-character code 'vmvc'.
    private static let virtualMainVolume: AudioObjectPropertySelector = 0x766D_7663

    /// Where a device's volume can live, best first: the volume the menu bar
    /// slider moves, the device's own main volume, then its first two channels.
    private static let volumeAddresses: [(AudioObjectPropertySelector, AudioObjectPropertyElement)] = [
        (virtualMainVolume, kAudioObjectPropertyElementMain),
        (kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyElementMain),
        (kAudioDevicePropertyVolumeScalar, 1),
        (kAudioDevicePropertyVolumeScalar, 2),
    ]

    // MARK: Core Audio

    private static func allDevices() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &devices) == noErr else { return [] }
        return devices
    }

    private static func hasStreams(_ device: AudioDeviceID, _ direction: Direction) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams, mScope: direction.scope, mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr && size > 0
    }

    private static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        var string: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &string) == noErr else { return nil }
        return string?.takeRetainedValue() as String?
    }

    private static func value<Value>(
        _ object: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain,
        initial: Value
    ) -> Value? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
        guard AudioObjectHasProperty(object, &address) else { return nil }
        var value = initial
        var size = UInt32(MemoryLayout<Value>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0)
        }
        return status == noErr ? value : nil
    }

    private static func set<Value>(
        _ object: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain,
        to value: Value
    ) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(object, &address),
              AudioObjectIsPropertySettable(object, &address, &settable) == noErr, settable.boolValue else { return false }
        var value = value
        let size = UInt32(MemoryLayout<Value>.size)
        return withUnsafePointer(to: &value) {
            AudioObjectSetPropertyData(object, &address, 0, nil, size, $0)
        } == noErr
    }
}
