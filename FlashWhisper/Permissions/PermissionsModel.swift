//
//  PermissionsModel.swift
//  FlashWhisper
//

import AppKit
import ApplicationServices
import AVFoundation
import Observation

/// What the app is allowed to do, as the system has it now.
///
/// The system announces no change to any of these, so `watch()` re-reads
/// them for as long as the window is open. A permission can be taken away as
/// well as given while the app runs.
@Observable
final class PermissionsModel {
    private(set) var statuses: [AppPermission: PermissionStatus] = [:]

    /// Permissions that stayed missing after the user went to System
    /// Settings for them and came back.
    ///
    /// The usual reason is that the switch there is already on, but for
    /// another copy of the app: the system ties what it allows to how the
    /// app was signed, so a copy signed differently (a development build, a
    /// build from another team) is refused while the list still shows the
    /// app as allowed. Switching it off and on changes nothing. Only
    /// forgetting the record does, which `reset(_:)` is for.
    private(set) var stuck: Set<AppPermission> = []

    /// Permissions the user has been sent to System Settings for.
    @ObservationIgnored private var sentToSettings: Set<AppPermission> = []
    @ObservationIgnored private var lastRequest = Date.distantPast
    @ObservationIgnored private let accessibilityGuide = AccessibilityGuide()

    init() {
        refresh()
    }

    func status(of permission: AppPermission) -> PermissionStatus {
        statuses[permission] ?? .notDetermined
    }

    /// True once every non-optional permission is granted.
    var requiredPermissionsGranted: Bool {
        AppPermission.allCases
            .filter { !$0.isOptional }
            .allSatisfy { status(of: $0) == .granted }
    }

    /// What to offer for a permission, or `nil` if there is nothing the user
    /// can do: it is granted, or restricted.
    func action(for permission: AppPermission) -> PermissionAction? {
        switch status(of: permission) {
        case .granted, .restricted: nil
        case .notDetermined: .ask
        case .denied: stuck.contains(permission) ? .reset : .openSettings
        }
    }

    // MARK: Reading

    /// Re-reads every permission from the system. Cheap enough to poll, which is
    /// the only way to notice a change made in System Settings.
    func refresh() {
        for permission in AppPermission.allCases {
            let current = Self.currentStatus(of: permission)
            if statuses[permission] != current {
                statuses[permission] = current
            }
            if current == .granted {
                sentToSettings.remove(permission)
                if stuck.contains(permission) { stuck.remove(permission) }
            }
        }
    }

    /// Keeps the statuses current until the calling task is cancelled: every
    /// second while the user is likely to be in System Settings, and now and
    /// then otherwise.
    func watch() async {
        while !Task.isCancelled {
            refresh()
            let isWaiting = !requiredPermissionsGranted || Date.now.timeIntervalSince(lastRequest) < 120
            try? await Task.sleep(for: .seconds(isWaiting ? 1 : 5))
        }
    }

    /// The app is in front again, perhaps back from System Settings.
    func appDidBecomeActive() {
        refresh()
        for permission in sentToSettings where status(of: permission) == .denied {
            stuck.insert(permission)
        }
        sentToSettings.removeAll()
    }

    // MARK: Asking

    func perform(_ action: PermissionAction, for permission: AppPermission) async {
        switch action {
        case .ask: await request(permission)
        case .openSettings: openSettings(for: permission)
        case .reset: await reset(permission)
        }
    }

    /// Asks for a permission the way that can still work: with the system's
    /// own question where it has not been asked yet, and in System Settings
    /// where it has, because the system asks only once.
    func request(_ permission: AppPermission) async {
        lastRequest = .now
        switch permission {
        case .microphone:
            // Read again: the answer may have been given since the last poll.
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
            } else {
                openSettings(for: .microphone)
            }

        case .accessibility:
            // Registers the app in the Accessibility list (and shows the system
            // alert the first time). The switch itself can only be flipped by
            // the user in System Settings.
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            UserDefaults.standard.set(true, forKey: SettingsKey.accessibilityRequested)
            openSettings(for: .accessibility)

        case .systemAudio:
            if SystemAudioPermission.status == .notDetermined, SystemAudioPermission.isAvailable {
                _ = await SystemAudioPermission.request()
            } else {
                openSettings(for: .systemAudio)
            }

        case .calendar:
            if MeetingCalendar.status == .notDetermined {
                await MeetingCalendar.requestAccess()
            } else {
                openSettings(for: .calendar)
            }
        }
        refresh()
    }

    func openSettings(for permission: AppPermission) {
        lastRequest = .now
        guard NSWorkspace.shared.open(permission.settingsURL) else { return }
        sentToSettings.insert(permission)
        if permission == .accessibility { accessibilityGuide.show() }
    }

    /// Makes the system forget what it has on record for this permission,
    /// then asks for it again as if for the first time.
    func reset(_ permission: AppPermission) async {
        guard await clearDecision(for: permission) else {
            openSettings(for: permission)
            return
        }
        refresh()
        await request(permission)
    }

    #if DEBUG
    private(set) var isResettingForTesting = false

    /// Leave the next request to the tester, including when access was granted.
    /// Return only the permissions macOS refused to reset.
    func resetForTesting(_ permissions: [AppPermission]) async -> [AppPermission] {
        guard !isResettingForTesting else { return permissions }
        isResettingForTesting = true
        defer { isResettingForTesting = false }

        var failures: [AppPermission] = []
        for permission in permissions {
            if !(await clearDecision(for: permission)) { failures.append(permission) }
        }
        lastRequest = .now
        refresh()
        return failures
    }
    #endif

    private func clearDecision(for permission: AppPermission) async -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier, !bundleID.isEmpty else { return false }
        let service = permission.serviceName
        let didReset = await Task.detached { Self.runTCCUtil(["reset", service, bundleID]) }.value
        guard didReset else {
            ErrorLog.record("tccutil could not reset \(service)", in: "Permissions")
            return false
        }
        stuck.remove(permission)
        sentToSettings.remove(permission)
        if permission == .accessibility {
            UserDefaults.standard.removeObject(forKey: SettingsKey.accessibilityRequested)
        }
        return true
    }

    private nonisolated static func runTCCUtil(_ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/tccutil")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    private static func currentStatus(of permission: AppPermission) -> PermissionStatus {
        switch permission {
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: .granted
            case .notDetermined: .notDetermined
            case .restricted: .restricted
            default: .denied
            }
        case .accessibility:
            // The system does not tell "never asked" apart from "switched
            // off", so the app remembers having asked.
            if AXIsProcessTrusted() {
                .granted
            } else if UserDefaults.standard.bool(forKey: SettingsKey.accessibilityRequested) {
                .denied
            } else {
                .notDetermined
            }
        case .systemAudio:
            SystemAudioPermission.status
        case .calendar:
            MeetingCalendar.status
        }
    }
}
