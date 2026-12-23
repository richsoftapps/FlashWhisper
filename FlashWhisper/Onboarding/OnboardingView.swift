//
//  OnboardingView.swift
//  FlashWhisper
//

import SwiftUI

/// First-run setup asks only for access needed by the chosen workflow.
struct OnboardingView: View {
    /// Called when the user finishes the last step.
    var onFinish: () -> Void

    @State private var step: Step = .welcome
    @State private var goal: StartGoal = .dictation
    @Environment(AppNavigation.self) private var navigation

    private func finish(openPicker: Bool = true) {
        UserDefaults.standard.set(goal.rawValue, forKey: SettingsKey.startGoal)
        navigation.selection = goal == .meetings ? .meetings : .home
        onFinish()
        if goal == .files && openPicker { navigation.importFiles() }
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if DEBUG
    @Environment(PermissionsModel.self) private var permissions
    #endif

    private enum Step: Int, CaseIterable {
        case welcome
        case model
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
                    WelcomeView(goal: $goal) { go(to: .model) }
                case .model:
                    FirstModelView {
                        if goal == .files { finish() } else { go(to: .permissions) }
                    }
                case .permissions:
                    PermissionsView(forMeeting: goal == .meetings) {
                        if goal == .meetings { finish() } else { go(to: .microphone) }
                    }
                case .microphone:
                    MicrophoneTestView { go(to: .shortcut) }
                case .shortcut:
                    ShortcutTestView { finish() }
                }
            }
            .transition(reduceMotion ? .opacity : .onboardingStep)
        }
        .overlay(alignment: .top) {
            if step != .welcome {
                StepDots(count: goal == .dictation ? 4 : (goal == .files ? 1 : 2), current: step.rawValue - 1)
                    .padding(.top, 20)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .topLeading) {
            if step != .welcome {
                Button { go(to: .welcome) } label: { Label("Back", systemImage: "chevron.left") }
                    .buttonStyle(.plain)
                    .padding(18)
            }
        }
        .overlay(alignment: .bottom) {
            if step == .model {
                Button("Set Up Later") { finish(openPicker: false) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 28)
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

enum StartGoal: String, CaseIterable {
    case dictation, files, meetings

    var title: LocalizedStringKey {
        switch self {
        case .dictation: "Dictate in any app"
        case .files: "Transcribe audio or video"
        case .meetings: "Record a meeting"
        }
    }

    var symbol: String {
        switch self {
        case .dictation: "mic"
        case .files: "doc.badge.plus"
        case .meetings: "person.2"
        }
    }
}

private struct WelcomeView: View {
    @Binding var goal: StartGoal
    var onGetStarted: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Spacer()

            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 76, height: 76)
            Text(verbatim: "FlashWhisper")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
            Text("What would you like to do first?")
                .font(.callout)
                .foregroundStyle(.white.opacity(0.7))

            VStack(spacing: 10) {
                ForEach(StartGoal.allCases, id: \.self) { choice in
                    Button {
                        goal = choice
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: choice.symbol).frame(width: 24)
                            Text(choice.title).fontWeight(.medium)
                            Spacer()
                            Image(systemName: goal == choice ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(goal == choice ? OnboardingStyle.accent : Color.gray)
                        }
                        .padding(18)
                        .background(.white.opacity(goal == choice ? 0.13 : 0.05), in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 28)
            .frame(width: 380)
            Text(goal == .files ? "No microphone or Accessibility access needed." : "Your audio is processed on this Mac.")
                .font(.callout).foregroundStyle(.secondary).padding(.top, 10)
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
        .environment(AppNavigation())
        .environment(SpeechModelManager(engines: [PreviewTranscriptionEngine()]))
}
