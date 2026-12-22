//
//  OnboardingView.swift
//  FlashWhisper
//

import SwiftUI

/// First-run flow: welcome screen, the permissions checklist, then a try of
/// the microphone and of the shortcut, which only work once those are given.
struct OnboardingView: View {
    /// Called when the user finishes the last step.
    var onFinish: () -> Void

    @State private var step: Step = .welcome
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if DEBUG
    @Environment(PermissionsModel.self) private var permissions
    #endif

    private enum Step: Int, CaseIterable {
        case welcome
        case permissions
        case microphone
        case shortcut
    }

    var body: some View {
        ZStack {
            OnboardingBackground()

            Group {
                switch step {
                case .welcome:
                    WelcomeView { go(to: .permissions) }
                case .permissions:
                    PermissionsView { go(to: .microphone) }
                case .microphone:
                    MicrophoneTestView { go(to: .shortcut) }
                case .shortcut:
                    ShortcutTestView(onContinue: onFinish)
                }
            }
            .transition(reduceMotion ? .opacity : .onboardingStep)
        }
        .overlay(alignment: .top) {
            if step != .welcome {
                StepDots(count: Step.allCases.count - 1, current: step.rawValue - 1)
                    .padding(.top, 20)
                    .transition(.opacity)
            }
        }
        .frame(width: 520, height: 660)
        .preferredColorScheme(.dark)
        #if DEBUG
        // Leave either test before its microphone or shortcut access changes.
        .onChange(of: permissions.isResettingForTesting, initial: true) {
            if permissions.isResettingForTesting { step = .permissions }
        }
        .disabled(permissions.isResettingForTesting)
        #endif
    }

    private func go(to next: Step) {
        withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : .smooth(duration: 0.45)) { step = next }
    }
}

private extension AnyTransition {
    /// The next step comes in from the right as the last one leaves to the left.
    static var onboardingStep: AnyTransition {
        .asymmetric(
            insertion: .offset(x: 60).combined(with: .opacity),
            removal: .offset(x: -60).combined(with: .opacity)
        )
    }
}

/// How far along the steps are. The current one is drawn wider.
private struct StepDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { index in
                Capsule()
                    .fill(.white.opacity(index == current ? 0.8 : 0.2))
                    .frame(width: index == current ? 18 : 6, height: 6)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(current + 1) of \(count)")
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
                .buttonStyle(OnboardingButtonStyle(isPrimary: true, isLarge: true))
                .keyboardShortcut(.defaultAction)
                .padding(.bottom, 64)
        }
        .padding(.horizontal, 24)
    }
}

enum OnboardingStyle {
    /// Marks what has worked, and the key to press.
    static let accent = Color(red: 0.58, green: 0.46, blue: 0.84)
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
    OnboardingView(onFinish: {})
        .environment(PermissionsModel())
}
