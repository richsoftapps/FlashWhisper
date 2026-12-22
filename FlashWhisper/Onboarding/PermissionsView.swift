//
//  PermissionsView.swift
//  FlashWhisper
//

import SwiftUI

struct PermissionsView: View {
    var onContinue: () -> Void

    @Environment(PermissionsModel.self) private var model

    /// Highlight one action at a time. System audio is always optional.
    private var nextPermission: AppPermission? {
        AppPermission.allCases.first { !$0.isOptional && model.action(for: $0) != nil }
    }

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
                .padding(.bottom, 12)

            Text("Set up dictation")
                .font(.system(size: 26, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text("Allow microphone and Accessibility access to type with your voice in any app.")
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .frame(maxWidth: 340)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
                .padding(.bottom, 28)

            VStack(spacing: 0) {
                ForEach(AppPermission.allCases) { permission in
                    if permission != AppPermission.allCases.first {
                        Divider().padding(.leading, 54)
                    }
                    PermissionRow(permission: permission, isNext: permission == nextPermission)
                }
            }
            .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 18))
            .overlay {
                RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.09))
            }

            Button(action: onContinue) {
                Text("Continue")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(PermissionButtonStyle(isPrimary: model.requiredPermissionsGranted, isLarge: true))
            .keyboardShortcut(.defaultAction)
            .disabled(!model.requiredPermissionsGranted)
            .padding(.top, 24)
        }
        .foregroundStyle(.white)
        .frame(width: 440)
        .task { await model.watch() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.appDidBecomeActive()
        }
    }
}

private struct PermissionRow: View {
    let permission: AppPermission
    let isNext: Bool

    @Environment(PermissionsModel.self) private var model
    @State private var confirmsReset = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: permission.symbolName)
                .font(.system(size: 18, weight: .medium))
                .frame(width: 24)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(permission.title)
                        .font(.system(size: 14, weight: .semibold))
                    if permission.isOptional {
                        Text("Optional")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.72))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.white.opacity(0.08), in: Capsule())
                    }
                }
                Text(permission.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
                if model.stuck.contains(permission) {
                    recovery
                }
            }

            Spacer(minLength: 0)
            control.fixedSize()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
    }

    @ViewBuilder
    private var control: some View {
        switch model.status(of: permission) {
        case .granted:
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.mint)
                    .accessibilityHidden(true)
                Text("Allowed")
                    .foregroundStyle(.white.opacity(0.78))
            }
            .font(.system(size: 12, weight: .medium))
        case .restricted:
            Text("Restricted")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
                .help("Restricted on this Mac, by a profile or by Screen Time.")
        case .notDetermined, .denied:
            // Returning without enabling access is common. Keep the way
            // back to Settings available even when we offer a reset.
            let action: PermissionAction = model.status(of: permission) == .notDetermined ? .ask : .openSettings
            Button {
                Task { await model.perform(action, for: permission) }
            } label: {
                HStack(spacing: 5) {
                    Text(action.title(for: permission))
                    if action == .openSettings || permission == .accessibility {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                }
            }
            .buttonStyle(PermissionButtonStyle(isPrimary: isNext))
        }
    }

    private var recovery: some View {
        HStack(spacing: 4) {
            Text("Already on?")
                .foregroundStyle(.white.opacity(0.65))
            Button { confirmsReset = true } label: {
                Text("Reset access…").underline()
            }
            .buttonStyle(.plain)
        }
        .font(.system(size: 12))
        .padding(.top, 2)
        .alert("Reset \(Text(permission.title)) access?", isPresented: $confirmsReset) {
            Button("Reset Access", role: .destructive) {
                Task { await model.perform(.reset, for: permission) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Use this if FlashWhisper is already enabled in System Settings. You’ll need to allow access again.")
        }
    }
}

private struct PermissionButtonStyle: ButtonStyle {
    let isPrimary: Bool
    var isLarge = false

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: isLarge ? 14 : 12, weight: .semibold))
            .foregroundStyle(isPrimary ? .black : .white)
            .padding(.horizontal, isLarge ? 20 : 13)
            .frame(minWidth: 68, minHeight: isLarge ? 44 : 30)
            .background(.white.opacity(isPrimary ? 1 : 0.12), in: Capsule())
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}

#Preview {
    ZStack {
        OnboardingBackground()
        PermissionsView(onContinue: {})
    }
    .environment(PermissionsModel())
    .frame(width: 520, height: 660)
    .preferredColorScheme(.dark)
}
