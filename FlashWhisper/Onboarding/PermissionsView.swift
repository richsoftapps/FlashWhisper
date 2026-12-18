//
//  PermissionsView.swift
//  FlashWhisper
//

import SwiftUI

struct PermissionsView: View {
    var onContinue: () -> Void

    @State private var model = PermissionsModel()

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            Text("FlashWhisper needs your permission to hear your voice and type into your apps.")
                .font(.callout.weight(.medium))
                .foregroundStyle(.white.opacity(0.9))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
                .padding(.bottom, 20)

            VStack(spacing: 10) {
                ForEach(AppPermission.allCases) { permission in
                    PermissionRow(permission: permission, status: model.status(of: permission)) {
                        Task { await model.request(permission) }
                    }
                }
            }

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
            while !Task.isCancelled {
                model.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

private struct PermissionRow: View {
    let permission: AppPermission
    let status: PermissionStatus
    var onRequest: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: permission.symbolName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(permission.tint.gradient, in: RoundedRectangle(cornerRadius: 7))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(permission.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.95))
                    if permission.isOptional {
                        Text("Optional")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.white.opacity(0.6))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 4))
                    }
                }
                Text(permission.detail)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.55))
            }

            Spacer(minLength: 8)

            switch status {
            case .granted:
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(Color(red: 0.62, green: 0.52, blue: 0.95))
                    .padding(.trailing, 4)
                    .accessibilityLabel("Allowed")
                    .transition(.scale.combined(with: .opacity))
            case .notDetermined:
                Button("Allow", action: onRequest)
                    .buttonStyle(OnboardingButtonStyle(isCompact: true))
            case .denied:
                Button("Open Settings", action: onRequest)
                    .buttonStyle(OnboardingButtonStyle(isCompact: true))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.07))
        }
        .animation(.snappy(duration: 0.25), value: status)
    }
}

#Preview {
    ZStack {
        OnboardingBackground()
        PermissionsView(onContinue: {})
    }
    .frame(width: 520, height: 660)
    .preferredColorScheme(.dark)
}
