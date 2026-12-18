//
//  SystemAudioPermission.swift
//  FlashWhisper
//

import Foundation

/// Status and request for the "System Audio Recording Only" permission
/// (`kTCCServiceAudioCapture`, used by Core Audio process taps).
///
/// macOS has no public API to read or request this permission: the system only
/// prompts the first time a process tap starts. To show its state up front this
/// uses the private TCC functions, looked up at runtime. If they are missing,
/// `status` stays `.notDetermined` and `request()` returns `false`.
nonisolated enum SystemAudioPermission {
    private typealias PreflightFunction = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias RequestFunction = @convention(c) (
        CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void
    ) -> Void

    private static let service = "kTCCServiceAudioCapture" as CFString

    private static let handle = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)

    private static let preflight: PreflightFunction? = {
        guard let handle, let symbol = dlsym(handle, "TCCAccessPreflight") else { return nil }
        return unsafeBitCast(symbol, to: PreflightFunction.self)
    }()

    private static let requestAccess: RequestFunction? = {
        guard let handle, let symbol = dlsym(handle, "TCCAccessRequest") else { return nil }
        return unsafeBitCast(symbol, to: RequestFunction.self)
    }()

    static var isAvailable: Bool { preflight != nil && requestAccess != nil }

    static var status: PermissionStatus {
        guard let preflight else { return .notDetermined }
        // 0 = granted, 1 = denied, anything else = not asked yet.
        switch preflight(service, nil) {
        case 0: return .granted
        case 1: return .denied
        default: return .notDetermined
        }
    }

    /// Shows the system prompt if the user has not been asked yet.
    static func request() async -> Bool {
        guard let requestAccess else { return false }
        return await withCheckedContinuation { continuation in
            requestAccess(service, nil) { granted in
                continuation.resume(returning: granted)
            }
        }
    }
}
