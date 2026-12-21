//
//  OnboardingView.swift
//  FlashWhisper
//

import SwiftUI

/// First-run flow: welcome screen, then the permissions checklist.
struct OnboardingView: View {
    /// Called when the user finishes the permissions step.
    var onFinish: () -> Void

    @State private var step: Step = .welcome

    private enum Step {
        case welcome
        case permissions
    }

    var body: some View {
        ZStack {
            OnboardingBackground()

            switch step {
            case .welcome:
                WelcomeView {
                    withAnimation(.easeInOut(duration: 0.25)) { step = .permissions }
                }
                .transition(.opacity)
            case .permissions:
                PermissionsView(onContinue: onFinish)
                    .transition(.opacity)
            }
        }
        .frame(width: 520, height: 660)
        .preferredColorScheme(.dark)
    }
}

private struct WelcomeView: View {
    var onGetStarted: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Spacer()

            Text(verbatim: "FlashWhisper")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
            Text("Talk instead of typing, in any app.")
                .font(.callout)
                .foregroundStyle(.white.opacity(0.7))

            Spacer()

            Button("Get Started", action: onGetStarted)
                .buttonStyle(OnboardingButtonStyle())
                .keyboardShortcut(.defaultAction)
                .padding(.bottom, 64)
        }
        .padding(.horizontal, 24)
    }
}

struct OnboardingBackground: View {
    var body: some View {
        ZStack {
            Color(red: 0.12, green: 0.12, blue: 0.13)
            LinearGradient(
                colors: [Color(red: 0.36, green: 0.30, blue: 0.40).opacity(0.55), .clear],
                startPoint: .top,
                endPoint: .center
            )
        }
        .ignoresSafeArea()
    }
}

struct OnboardingButtonStyle: ButtonStyle {
    var isCompact = false

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(isCompact ? .caption.weight(.medium) : .callout.weight(.medium))
            .foregroundStyle(.white.opacity(isEnabled ? 0.95 : 0.4))
            .padding(.horizontal, isCompact ? 10 : 18)
            .padding(.vertical, isCompact ? 5 : 8)
            .background(
                .white.opacity(configuration.isPressed ? 0.24 : 0.14),
                in: RoundedRectangle(cornerRadius: isCompact ? 7 : 9)
            )
            .overlay {
                RoundedRectangle(cornerRadius: isCompact ? 7 : 9)
                    .strokeBorder(.white.opacity(0.08))
            }
            .contentShape(Rectangle())
    }
}

#Preview {
    OnboardingView(onFinish: {})
        .environment(PermissionsModel())
}
