//
//  MeetingCallDetector.swift
//  FlashWhisper
//

import AppKit
import CoreAudio

/// Tells when a call is under way, by which app has the microphone open.
/// Nothing of the call is read for it: only that the app is listening.
nonisolated enum MeetingCallDetector {
    struct Call: Equatable, Sendable {
        /// The app's bundle identifier, as listed in `apps`.
        let appID: String
        /// The app's name, like "Zoom".
        let appName: String
        /// A browser can have the microphone for other things than a call.
        let isBrowser: Bool
    }

    /// The call under way, if any. With several, the first app listed.
    /// - Parameter ignored: Names of apps to leave out.
    static func currentCall(ignoring ignored: Set<String> = []) -> Call? {
        let listening = listeningBundleIDs()
        guard !listening.isEmpty else { return nil }
        for app in apps where !ignored.contains(app.name)
            && listening.contains(where: { $0 == app.id || $0.hasPrefix(app.id + ".") }) {
            return Call(appID: app.id, appName: app.name, isBrowser: app.isBrowser)
        }
        return nil
    }

    /// Bundle identifiers of every other process that is recording right now.
    static func listeningBundleIDs() -> [String] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &processes) == noErr else { return [] }
        let own = Bundle.main.bundleIdentifier
        return processes.compactMap { process in
            guard isRecording(process), let id = bundleID(of: process), id != own else { return nil }
            return id
        }
    }

    private static func isRecording(_ process: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyIsRunningInput,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    private static func bundleID(of process: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyBundleID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        if AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr,
           let id = value?.takeRetainedValue() as String?, !id.isEmpty {
            return id
        }
        // Core Audio does not always know it. The system does, by the process.
        var pid: pid_t = 0
        var pidSize = UInt32(MemoryLayout<pid_t>.size)
        address.mSelector = kAudioProcessPropertyPID
        guard AudioObjectGetPropertyData(process, &address, 0, nil, &pidSize, &pid) == noErr else { return nil }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
    }

    // MARK: Apps

    private struct App {
        let id: String
        let name: String
        var isBrowser = false
    }

    /// Apps that calls are made in. The ones made for calls come first, so
    /// that a browser left on a page with the microphone does not hide them.
    /// A helper process counts as its app: "com.google.Chrome.helper".
    private static let apps: [App] = [
        App(id: "us.zoom.xos", name: "Zoom"),
        App(id: "com.microsoft.teams2", name: "Microsoft Teams"),
        App(id: "com.microsoft.teams", name: "Microsoft Teams"),
        App(id: "com.apple.FaceTime", name: "FaceTime"),
        App(id: "com.apple.avconferenced", name: "FaceTime"),
        App(id: "com.tinyspeck.slackmacgap", name: "Slack"),
        App(id: "com.cisco.webexmeetingsapp", name: "Webex"),
        App(id: "Cisco-Systems.Spark", name: "Webex"),
        App(id: "com.hnc.Discord", name: "Discord"),
        App(id: "net.whatsapp.WhatsApp", name: "WhatsApp"),
        App(id: "com.kakao.KakaoTalkMac", name: "KakaoTalk"),
        App(id: "ru.keepcoder.Telegram", name: "Telegram"),
        App(id: "com.google.Chrome", name: "Google Chrome", isBrowser: true),
        App(id: "com.apple.WebKit.GPU", name: "Safari", isBrowser: true),
        App(id: "com.apple.Safari", name: "Safari", isBrowser: true),
        App(id: "company.thebrowser.Browser", name: "Arc", isBrowser: true),
        App(id: "com.microsoft.edgemac", name: "Microsoft Edge", isBrowser: true),
        App(id: "org.mozilla.firefox", name: "Firefox", isBrowser: true),
        App(id: "com.brave.Browser", name: "Brave", isBrowser: true),
        App(id: "com.naver.Whale", name: "Whale", isBrowser: true),
    ]

    /// The name of every app, each once, in the order they are looked for.
    static let appNames: [String] = apps.reduce(into: []) { names, app in
        if !names.contains(app.name) { names.append(app.name) }
    }

    /// Every bundle identifier an app goes by. Some are of a helper, which
    /// has no icon of its own.
    static func bundleIDs(ofAppNamed name: String) -> [String] {
        apps.filter { $0.name == name }.map(\.id)
    }
}
