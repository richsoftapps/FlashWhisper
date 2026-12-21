//
//  PermissionsView.swift
//  FlashWhisper
//

import SwiftUI

struct PermissionsView: View {
    var onContinue: () -> Void

    @Environment(PermissionsModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            Text("FlashWhisper needs your permission to hear your voice and type into your apps.")
                .font(.callout.weight(.medium))
                .foregroundStyle(.white.opacity(0.9))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
                .padding(.bottom, 20)

            VStack(spacing: 0) {
                ForEach(AppPermission.allCases) { permission in
                    if permission != AppPermission.allCases.first {
                        Rectangle()
                            .fill(.white.opacity(0.08))
                            .frame(height: 1)
                            .padding(.leading, 46)
                    }
                    PermissionRow(permission: permission)
                }
            }
            .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))

            Spacer()

            Button("Continue", action: onContinue)
                .buttonStyle(OnboardingButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(!model.requiredPermissionsGranted)
                .padding(.bottom, 36)
        }
        .padding(.horizontal, 28)
        .task {
            // Changes made in System Settings are not announced, so poll while visible.
            await model.watch()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // Back from System Settings, perhaps without what was asked for.
            model.appDidBecomeActive()
        }
    }
}

private struct PermissionRow: View {
    let permission: AppPermission

    @Environment(PermissionsModel.self) private var model

    var body: some View {
        let status = model.status(of: permission)
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: permission.symbolName)
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: 20)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(permission.title)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.white.opacity(0.95))
                    if permission.isOptional {
                        Text("Optional")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.45))
                    }
                }
                Text(permission.detail)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.55))
                if model.stuck.contains(permission) {
                    Text(permission.stuckNotice)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                }
            }

            Spacer(minLength: 8)

            switch status {
            case .granted:
                Text("Allowed")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .transition(.opacity)
            case .restricted:
                Text("Restricted")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .help("Restricted on this Mac, by a profile or by Screen Time.")
            case .notDetermined, .denied:
                PermissionActionButton(permission: permission)
                    .buttonStyle(OnboardingButtonStyle(isCompact: true))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .animation(.snappy(duration: 0.25), value: status)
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
